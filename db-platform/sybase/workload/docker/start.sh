#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" arm sybase docker || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/sybase.env"
source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

CONTAINER_NAME="${SYBASE_CONTAINER:-sybase-assessment}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
# ASE sa login: from the environment when set, otherwise the password the image was
# built with (db-platform/sybase/common/ase_image_password.sh). No password is written here.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_image_password.sh"
SYBASE_SA_PASSWORD="${SYBASE_SA_PASSWORD:-${SYBASE_PASSWORD:-$(dbplat_ase_image_password || true)}}"
if [[ -z "${SYBASE_SA_PASSWORD}" ]]
then
    echo "[FAIL] No ASE password: set it in the environment, or check SY_CFG_ASE_PASSWORD in" >&2
    echo "       db-platform/sybase/image/response-file.txt." >&2
    exit 1
fi
# exported so the background loop below can read it from its environment (never from its text)
export SYBASE_SA_PASSWORD
ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"

PID_FILE="/tmp/sybase_workload.pid"
LOG_FILE="${ROOT_DIR}/runtime/logs/platform/workload_platform_sybase_docker.log"

WORKLOAD_TABLE="workload_platform_sybase"

mkdir -p "$(dirname "${LOG_FILE}")"

echo
echo "=================================================="
echo " SYBASE WORKLOAD"
echo "=================================================="
echo
echo "Platform        : SAP ASE"
echo "Scope           : docker"
echo "Workload Engine : ASE isql"
echo "Database        : ${ASSESSMENT_DATABASE}"
echo "Log             : ${LOG_FILE}"
echo

###############################################################################
# Validate Docker
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker unavailable"
    exit 1
}

###############################################################################
# Validate Sybase container
###############################################################################

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"; then
    echo "[ERROR] Target container is not running: ${CONTAINER_NAME}"
    exit 1
fi

echo "[OK] Sybase container running"

###############################################################################
# Existing workload
#
# An active workload is never destroyed by a repeated start request.
# This protects the active run and its evidence.
###############################################################################

if [[ -f "${PID_FILE}" ]]; then
    EXISTING_PID="$(cat "${PID_FILE}" 2>/dev/null || true)"

    if [[ "${EXISTING_PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${EXISTING_PID}" 2>/dev/null
    then
        echo "STATUS: RUNNING"
        echo "[OK] Sybase workload already running: PID ${EXISTING_PID}"
        exit 0
    fi

    echo "[INFO] Removing stale workload PID: ${EXISTING_PID}"
    rm -f "${PID_FILE}"
fi

###############################################################################
# Reset workload execution state
#
# A new run always starts with:
#
#   PID       = absent
#   LOG       = empty
#   OPERATIONS = 0
#   FAILURES   = 0
#
# The previous run is no longer active because the PID check above passed.
###############################################################################

echo "[STEP] Resetting workload execution state..."

: > "${LOG_FILE}"
rm -f "${PID_FILE}"

echo "[OK] Workload log reset"
echo "[OK] Workload PID state reset"

###############################################################################
# ASE connectivity
###############################################################################

echo "[STEP] Validating ASE connectivity..."

# dbplat-ase-stdin-login: the password goes to the container on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${CONTAINER_NAME}" bash -lc "
    IFS= read -r ase_pw
    source /opt/sap/SYBASE.sh >/dev/null 2>&1

    isql \
        -b \
        -w180 \
        -Usa \
        -P\"\${ase_pw}\" \
        -S\"${SYBASE_SERVER}\" <<'SQL'
select @@servername
go
SQL
" >/dev/null

echo "[OK] ASE connectivity confirmed"

###############################################################################
# Workload table
#
# IMPORTANT:
#
# The workload table is execution state.
#
# Every NEW workload run must therefore:
#
#   1. DROP the existing table if present
#   2. CREATE a fresh table
#   3. Verify that it contains ZERO rows
#
# This intentionally does NOT reuse an existing workload table.
###############################################################################

echo "[STEP] Recreating workload table..."

TABLE_OUTPUT="$(
# dbplat-ase-stdin-login: the password goes to the container on stdin.
printf '%s\n' "${SYBASE_SA_PASSWORD}" |
docker exec -i "${CONTAINER_NAME}" bash -lc "
    IFS= read -r ase_pw
    source /opt/sap/SYBASE.sh >/dev/null 2>&1

    isql \
        -b \
        -w180 \
        -Usa \
        -P\"\${ase_pw}\" \
        -S\"${SYBASE_SERVER}\" \
        -D\"${ASSESSMENT_DATABASE}\" <<'SQL'
set nocount on

if object_id('workload_platform_sybase') is not null
begin
    drop table workload_platform_sybase
end
go

create table workload_platform_sybase
(
    workload_id numeric(18,0) identity not null,
    workload_ts datetime not null,
    workload_value int not null
)
go

select count(*) as workload_rows
from workload_platform_sybase
go
SQL
" 2>&1
)"

printf '%s\n' "${TABLE_OUTPUT}"

###############################################################################
# Verify table recreation and zero starting state
###############################################################################

if ! grep -Eq '[[:space:]]+0[[:space:]]*$' <<< "${TABLE_OUTPUT}"; then
    echo "[ERROR] Workload table was not confirmed at zero rows"
    exit 1
fi

echo "[OK] Workload table recreated"
echo "[OK] Workload table contains zero rows"

###############################################################################
# Fresh execution log header
###############################################################################

{
    echo "=================================================="
    echo " SYBASE WORKLOAD START"
    echo "=================================================="
    echo "timestamp=$(date '+%Y-%m-%dT%H:%M:%S%z')"
    echo "container=${CONTAINER_NAME}"
    echo "server=${SYBASE_SERVER}"
    echo "database=${ASSESSMENT_DATABASE}"
    echo "table=${WORKLOAD_TABLE}"
    echo "starting_operations=0"
    echo "starting_failures=0"
    echo "starting_rows=0"
    echo "=================================================="
} >> "${LOG_FILE}"

###############################################################################
# Background workload
###############################################################################

nohup bash -c '
    echo "$$" > "'"${PID_FILE}"'"

    START_EPOCH="$(date +%s)"
    TOTAL_OPERATIONS=0
    TOTAL_FAILURES=0

    while true
    do
        BATCH_START="$(date +%s)"

        # dbplat-ase-stdin-login: the password goes to the container on stdin, read from this
        # loop environment (SYBASE_SA_PASSWORD, exported above) -- never written into the loop text.
        if printf "%s\n" "${SYBASE_SA_PASSWORD}" | docker exec -i "'"${CONTAINER_NAME}"'" bash -lc "
            IFS= read -r ase_pw
            source /opt/sap/SYBASE.sh >/dev/null 2>&1

            isql \
                -b \
                -w180 \
                -Usa \
                -P\"\${ase_pw}\" \
                -S\"'"${SYBASE_SERVER}"'\" \
                -D\"'"${ASSESSMENT_DATABASE}"'\" <<'\''SQL'\''
set nocount on
go

declare @i int
select @i = 1

while @i <= 100
begin
    insert into '"${WORKLOAD_TABLE}"'
    (
        workload_ts,
        workload_value
    )
    values
    (
        getdate(),
        @i
    )

    select @i = @i + 1
end
go
SQL
        "
        then
            BATCH_FAILURES=0
            BATCH_OPERATIONS=100
        else
            BATCH_FAILURES=1
            BATCH_OPERATIONS=0
        fi

        TOTAL_OPERATIONS=$((TOTAL_OPERATIONS + BATCH_OPERATIONS))
        TOTAL_FAILURES=$((TOTAL_FAILURES + BATCH_FAILURES))

        NOW="$(date +%s)"
        ELAPSED=$((NOW - START_EPOCH))

        if (( ELAPSED > 0 )); then
            OPS_SEC="$(
                awk \
                    -v o="${TOTAL_OPERATIONS}" \
                    -v e="${ELAPSED}" \
                    '\''BEGIN { printf "%.2f", o / e }'\''
            )"
        else
            OPS_SEC="0.00"
        fi

        printf \
            "%s SYBASE_PROGRESS elapsed=%s operations=%s ops_sec=%s failed=%s\n" \
            "$(date '+%Y-%m-%dT%H:%M:%S%z')" \
            "${ELAPSED}" \
            "${TOTAL_OPERATIONS}" \
            "${OPS_SEC}" \
            "${TOTAL_FAILURES}" \
            >> "'"${LOG_FILE}"'"

        BATCH_END="$(date +%s)"
        BATCH_DURATION=$((BATCH_END - BATCH_START))

        if (( BATCH_DURATION < 1 )); then
            sleep 1
        fi
    done
' </dev/null >> "${LOG_FILE}" 2>&1 &

WORKLOAD_PID=$!

echo "${WORKLOAD_PID}" > "${PID_FILE}"

###############################################################################
# Validate background process
###############################################################################

sleep 1

if ! kill -0 "${WORKLOAD_PID}" 2>/dev/null; then
    echo "[ERROR] Sybase workload failed to start"
    tail -50 "${LOG_FILE}" || true
    rm -f "${PID_FILE}"
    exit 1
fi

###############################################################################
# Final status
###############################################################################

echo
echo "[OK] Sybase workload active: PID ${WORKLOAD_PID}"
echo "[INFO] Log: ${LOG_FILE}"

echo
echo "STATUS: RUNNING"
echo
echo "=================================================="
echo " SYBASE WORKLOAD STARTED"
echo "=================================================="
