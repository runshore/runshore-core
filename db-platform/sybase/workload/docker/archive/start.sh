#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

cd "${ROOT_DIR}"

SYBASE_ENV="${ROOT_DIR}/db-platform/sybase/shared/env/sybase.env"

[[ -f "${SYBASE_ENV}" ]] && source "${SYBASE_ENV}"

CONTAINER_NAME="${SYBASE_CONTAINER:-sybase-assessment}"
SYBASE_USER="${SYBASE_USER:-sa}"
SYBASE_PASSWORD="${SYBASE_PASSWORD:-Sybase123}"
SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_DATABASE="${SYBASE_DATABASE:-assessmentdb}"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime/workload"
PID_FILE="${RUNTIME_DIR}/workload.pid"
LOG_FILE="${RUNTIME_DIR}/workload.log"

mkdir -p "${RUNTIME_DIR}"

echo
echo "=================================================="
echo " START SYBASE WORKLOAD"
echo "=================================================="

echo
echo "[STEP 1] Validate Docker"

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker unavailable"
    exit 1
}

echo "[OK] Docker available"

echo
echo "[STEP 2] Validate Sybase container"

if ! docker ps --format '{{.Names}}' |
     grep -qx "${CONTAINER_NAME}"
then
    echo "[ERROR] Target container not running: ${CONTAINER_NAME}"
    exit 1
fi

echo "[OK] Sybase container running"

echo
echo "[STEP 3] Validate existing workload"

if [[ -f "${PID_FILE}" ]]
then
    PID="$(cat "${PID_FILE}" 2>/dev/null || true)"

    if [[ -n "${PID}" ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        echo "[OK] Sybase workload already active: PID ${PID}"
        exit 0
    fi

    rm -f "${PID_FILE}"
fi

echo "[OK] No active workload process"

echo
echo "[STEP 4] Start workload"

(
    while true
    do
        docker exec -i "${CONTAINER_NAME}" \
            sh -c "
                . /opt/sap/SYBASE.sh

                isql \
                    -U '${SYBASE_USER}' \
                    -P '${SYBASE_PASSWORD}' \
                    -S '${SYBASE_SERVER}' \
                    -D '${SYBASE_DATABASE}' <<'SQL'
set nocount on
go

if object_id('test_workload') is null
begin
    create table test_workload
    (
        workload_id numeric(18,0) identity,
        run_date datetime not null,
        value_data int not null
    )
end
go

declare @i int
select @i = 1

while @i <= 100
begin
    insert into test_workload
    (
        run_date,
        value_data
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
            " >> "${LOG_FILE}" 2>&1 || true

        sleep 2
    done
) &

WORKLOAD_PID=$!

echo "${WORKLOAD_PID}" > "${PID_FILE}"

sleep 1

if ! kill -0 "${WORKLOAD_PID}" 2>/dev/null
then
    echo "[ERROR] Sybase workload failed to start"
    tail -50 "${LOG_FILE}" || true
    rm -f "${PID_FILE}"
    exit 1
fi

echo "[OK] Sybase workload active: PID ${WORKLOAD_PID}"
echo "[INFO] Log: ${LOG_FILE}"

echo
echo "=================================================="
echo " SYBASE WORKLOAD STARTED"
echo "=================================================="
