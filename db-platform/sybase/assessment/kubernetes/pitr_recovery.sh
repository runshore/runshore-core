#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Sybase ASE Kubernetes PITR Recovery
#
# Purpose:
#   Recover the Kubernetes-hosted Sybase assessment database to the captured
#   PITR recovery boundary.
#
# Recovery chain:
#
#   FULL
#     |
#     +--> TLOG1
#            |
#            +--> TLOG2       <-- recovery boundary
#
#   TLOG3 is deliberately NOT loaded.
#
# Expected recovered state:
#
#   Baseline:
#       5001  PRESENT
#       5002  PRESENT
#       5003  PRESENT
#
#   PITR marker:
#       9999  PRESENT
#
#   Post-PITR:
#       10000 ABSENT
#       10001 ABSENT
#
# Properties:
#   - Kubernetes-native
#   - Deterministic
#   - Validation-gated
#   - Uses the existing Backup Server
#   - Does not recreate physical devices
#   - Does not recreate the assessment database before LOAD DATABASE
#
# IMPORTANT:
#   This script intentionally stops recovery at TLOG2.
#   TLOG3 must NOT be loaded.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"

DATABASE="${SYBASE_ASSESSMENT_DATABASE:-assessmentdb}"

SYBASE_SERVER="${SYBASE_SERVER:-SYBASE}"
SYBASE_USER="${SYBASE_USER:-sa}"
# ASE login: from the environment when set, otherwise from Secret
# platform-sybase-credentials (db-platform/sybase/common/ase_login.sh).
# No password is written here.
SYBASE_PASSWORD="${SYBASE_PASSWORD:-}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../common" && pwd)/ase_login.sh"
dbplat_ase_login || exit 1

SYBASE_PROFILE="${SYBASE_PROFILE:-/opt/sap/SYBASE.sh}"
ISQL="${SYBASE_ISQL:-/opt/sap/OCS-16_1/bin/isql}"

BACKUP_DIR="${SYBASE_BACKUP_DIR:-/opt/sap/platform-backup}"

FULL_BACKUP="${BACKUP_DIR}/${DATABASE}_full.dmp"
TLOG1_BACKUP="${BACKUP_DIR}/${DATABASE}_tlog1.dmp"
TLOG2_BACKUP="${BACKUP_DIR}/${DATABASE}_tlog2.dmp"
TLOG3_BACKUP="${BACKUP_DIR}/${DATABASE}_tlog3.dmp"

RECOVERY_MARKER="${SYBASE_PITR_MARKER:-9999}"

POST_PITR_ORDER_1="${SYBASE_POST_PITR_ORDER_1:-10000}"
POST_PITR_ORDER_2="${SYBASE_POST_PITR_ORDER_2:-10001}"

RUNTIME_DIR="$(
    printf '%s\n' \
        "${SYBASE_ASSESSMENT_RUNTIME_DIR:-${ROOT_DIR}/db-platform/sybase/runtime/assessment}"
)"

EVIDENCE_DIR="${RUNTIME_DIR}/evidence"
LOG_DIR="${ROOT_DIR}/db-platform/sybase/runtime/logs"

mkdir -p "${EVIDENCE_DIR}"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"

LOG_FILE="${LOG_DIR}/pitr_recovery_kubernetes_${TIMESTAMP}.log"
EVIDENCE_FILE="${EVIDENCE_DIR}/pitr_recovery.txt"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# STATE
###############################################################################

POD=""

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " SYBASE PITR RECOVERY FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Log       : ${LOG_FILE}"
    echo

    if [[ -n "${POD}" ]]
    then
        echo "[INFO] ASE Pod:"
        kubectl get pod \
            "${POD}" \
            -n "${NAMESPACE}" \
            2>/dev/null || true

        echo
        echo "[INFO] Backup Server process:"
        kubectl exec \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            bash -c \
            'ps -ef | grep "[b]ackupserver" || true' \
            2>/dev/null || true
    fi

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# HELPERS
###############################################################################

section()
{
    echo
    echo "=================================================="
    echo " $*"
    echo "=================================================="
    echo
}

###############################################################################
# run_master_sql
#
# Execute SQL through isql against master.
#
# SQL errors are detected explicitly because ASE/isql output must not be
# treated as successful merely because the shell command completed.
###############################################################################

run_master_sql()
{
    local sql="$1"
    local output

    output="$(
        printf '%s\n' "${SYBASE_PASSWORD}" |
        kubectl exec -i \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            bash -c "
IFS= read -r ase_pw
cat >/tmp/platform_pitr_recovery.sql <<'SQL'
${sql}
SQL

chown sybase:sybase /tmp/platform_pitr_recovery.sql
chmod 600 /tmp/platform_pitr_recovery.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export LANG=C
export LC_ALL=C
export INCLUDE=\"\${INCLUDE:-}\"
export LIB=\"\${LIB:-}\"
export LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"

source ${SYBASE_PROFILE} >/dev/null 2>&1

${ISQL} \
    -b \
    -w200 \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -Dmaster \
    -i /tmp/platform_pitr_recovery.sql
'
"
    )"

    echo "${output}"

    if grep -Eq \
        'Msg [0-9]+, Level (1[1-9]|[2-9][0-9])|Backup Server:.*(error|Error|ERROR)|CT-LIBRARY error' \
        <<< "${output}"
    then
        echo
        echo "[FAIL] ASE reported an error."
        return 1
    fi
}

###############################################################################
# capture_master_sql
###############################################################################

capture_master_sql()
{
    local sql="$1"

    printf '%s\n' "${SYBASE_PASSWORD}" |
    kubectl exec -i \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        bash -c "
IFS= read -r ase_pw
cat >/tmp/platform_pitr_capture.sql <<'SQL'
${sql}
SQL

chown sybase:sybase /tmp/platform_pitr_capture.sql
chmod 600 /tmp/platform_pitr_capture.sql

printf '%s\n' \"\${ase_pw}\" | su - sybase -c '
IFS= read -r ase_pw
export LANG=C
export LC_ALL=C
export INCLUDE=\"\${INCLUDE:-}\"
export LIB=\"\${LIB:-}\"
export LD_LIBRARY_PATH=\"\${LD_LIBRARY_PATH:-}\"

source ${SYBASE_PROFILE} >/dev/null 2>&1

${ISQL} \
    -b \
    -w200 \
    -U${SYBASE_USER} \
    -P\"\${ase_pw}\" \
    -S${SYBASE_SERVER} \
    -Dmaster \
    -i /tmp/platform_pitr_capture.sql
'
"
}

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SYBASE KUBERNETES PITR RECOVERY"
echo "=================================================="
echo
echo "Database          : ${DATABASE}"
echo "Recovery marker   : ${RECOVERY_MARKER}"
echo "Recovery boundary : TLOG2"
echo "Excluded log      : TLOG3"
echo

###############################################################################
# 1. VALIDATE KUBERNETES AND BACKUP CHAIN
###############################################################################

section "1/7 VALIDATING PITR BACKUP CHAIN"

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl is not installed."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API is unavailable."
    exit 1
}

POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l app.kubernetes.io/instance=platform-sybase \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${POD}" ]] || {
    echo "[FAIL] No running Sybase pod discovered."
    exit 1
}

kubectl wait \
    --for=condition=Ready \
    pod/"${POD}" \
    -n "${NAMESPACE}" \
    --timeout=120s \
    >/dev/null

echo "[PASS] ASE Pod Ready: ${POD}"

for backup in \
    "${FULL_BACKUP}" \
    "${TLOG1_BACKUP}" \
    "${TLOG2_BACKUP}"
do
    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -c sybase \
        -- \
        test -s "${backup}" || {
            echo "[FAIL] Required PITR backup missing or empty:"
            echo "       ${backup}"
            exit 1
        }

    size="$(
        kubectl exec \
            -n "${NAMESPACE}" \
            "${POD}" \
            -c sybase \
            -- \
            stat -c '%s' "${backup}"
    )"

    echo "[PASS] ${backup}"
    echo "       ${size} bytes"
done

if kubectl exec \
    -n "${NAMESPACE}" \
    "${POD}" \
    -- \
    test -s "${TLOG3_BACKUP}" \
    >/dev/null 2>&1
then
    echo
    echo "[INFO] TLOG3 exists:"
    echo "       ${TLOG3_BACKUP}"
    echo "[INFO] TLOG3 will deliberately NOT be loaded."
fi

echo
echo "[PASS] PITR recovery chain available."

###############################################################################
# 2. PREPARE DATABASE FOR RECOVERY
###############################################################################

section "2/7 PREPARING DATABASE FOR RECOVERY"

run_master_sql "
use master
go

if exists
(
    select 1
    from master..sysdatabases
    where name = '${DATABASE}'
)
begin
    print 'Preparing ${DATABASE} for LOAD DATABASE'
end
else
begin
    print '${DATABASE} is not currently present; LOAD DATABASE will recover it'
end
go
"

echo "[PASS] Recovery preparation complete."

###############################################################################
# 3. LOAD FULL DATABASE BACKUP
###############################################################################

section "3/7 LOADING FULL DATABASE BACKUP"

run_master_sql "
use master
go

load database ${DATABASE}
from '${FULL_BACKUP}'
go
"

echo
echo "[PASS] Full database backup loaded."

###############################################################################
# 4. LOAD TLOG1
###############################################################################

section "4/7 LOADING TRANSACTION LOG TLOG1"

run_master_sql "
use master
go

load transaction ${DATABASE}
from '${TLOG1_BACKUP}'
go
"

echo
echo "[PASS] TLOG1 loaded."

###############################################################################
# 5. LOAD TLOG2
###############################################################################

section "5/7 LOADING TRANSACTION LOG TLOG2"

run_master_sql "
use master
go

load transaction ${DATABASE}
from '${TLOG2_BACKUP}'
go
"

echo
echo "[PASS] TLOG2 loaded."
echo "[PASS] PITR recovery boundary reached."
echo "[INFO] TLOG3 deliberately excluded."

###############################################################################
# 6. ONLINE DATABASE
###############################################################################

section "6/7 BRINGING RECOVERED DATABASE ONLINE"

run_master_sql "
use master
go

online database ${DATABASE}
go
"

echo
echo "[PASS] ${DATABASE} online."

###############################################################################
# 7. VALIDATE PITR RECOVERY CONTRACT
###############################################################################

section "7/7 VALIDATING PITR RECOVERY CONTRACT"

VALIDATION_OUTPUT="$(
    capture_master_sql "
use ${DATABASE}
go

print '=================================================='
print ' PITR RECOVERY VALIDATION'
print '=================================================='
go

declare @failures int
select @failures = 0

if exists
(
    select 1
    from customer_orders
    where order_id = 5001
)
    print 'PASS: baseline order 5001 recovered'
else
begin
    print 'FAIL: baseline order 5001 missing'
    select @failures = @failures + 1
end

if exists
(
    select 1
    from customer_orders
    where order_id = 5002
)
    print 'PASS: baseline order 5002 recovered'
else
begin
    print 'FAIL: baseline order 5002 missing'
    select @failures = @failures + 1
end

if exists
(
    select 1
    from customer_orders
    where order_id = 5003
)
    print 'PASS: baseline order 5003 recovered'
else
begin
    print 'FAIL: baseline order 5003 missing'
    select @failures = @failures + 1
end

if exists
(
    select 1
    from customer_orders
    where order_id = ${RECOVERY_MARKER}
)
    print 'PASS: PITR marker ${RECOVERY_MARKER} recovered'
else
begin
    print 'FAIL: PITR marker ${RECOVERY_MARKER} missing'
    select @failures = @failures + 1
end

if not exists
(
    select 1
    from customer_orders
    where order_id = ${POST_PITR_ORDER_1}
)
    print 'PASS: post-PITR order ${POST_PITR_ORDER_1} correctly absent'
else
begin
    print 'FAIL: post-PITR order ${POST_PITR_ORDER_1} incorrectly recovered'
    select @failures = @failures + 1
end

if not exists
(
    select 1
    from customer_orders
    where order_id = ${POST_PITR_ORDER_2}
)
    print 'PASS: post-PITR order ${POST_PITR_ORDER_2} correctly absent'
else
begin
    print 'FAIL: post-PITR order ${POST_PITR_ORDER_2} incorrectly recovered'
    select @failures = @failures + 1
end

if @failures > 0
begin
    raiserror 20000 'PITR recovery contract failed'
end
else
begin
    print 'PASS: PITR recovery contract satisfied'
end
go

select
    order_id,
    customer_id,
    order_total,
    created_at
from customer_orders
order by order_id
go
"
)"

echo "${VALIDATION_OUTPUT}"

{
    echo "=================================================="
    echo "SYBASE KUBERNETES PITR RECOVERY EVIDENCE"
    echo "=================================================="
    echo
    echo "Database          : ${DATABASE}"
    echo "Recovery boundary : TLOG2"
    echo "Recovery marker   : ${RECOVERY_MARKER}"
    echo "TLOG3 loaded      : NO"
    echo
    echo "${VALIDATION_OUTPUT}"
} > "${EVIDENCE_FILE}"

if grep -Eq \
    'Msg [0-9]+, Level (1[1-9]|[2-9][0-9])|FAIL:|PITR recovery contract failed' \
    <<< "${VALIDATION_OUTPUT}"
then
    echo
    echo "[FAIL] PITR recovery validation failed."
    echo "[FAIL] Evidence: ${EVIDENCE_FILE}"
    exit 1
fi

echo
echo "Evidence Written:"
echo "${EVIDENCE_FILE}"
echo

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " SYBASE PITR RECOVERY PASS"
echo "=================================================="
echo
echo "Recovered:"
echo "  5001"
echo "  5002"
echo "  5003"
echo "  ${RECOVERY_MARKER}"
echo
echo "Correctly excluded:"
echo "  ${POST_PITR_ORDER_1}"
echo "  ${POST_PITR_ORDER_2}"
echo
echo "Recovery chain:"
echo "  FULL -> TLOG1 -> TLOG2 -> ONLINE"
echo
echo "Excluded:"
echo "  TLOG3"
echo
echo "Evidence:"
echo "  ${EVIDENCE_FILE}"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "[PASS] Sybase Kubernetes PITR recovery contract satisfied."
echo
