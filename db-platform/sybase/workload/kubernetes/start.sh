#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" arm sybase kubernetes || true

###############################################################################
# SAP ASE workload -- Kubernetes scope
#
# Same workload as Docker scope: batches of 100 inserts into
# assessmentdb..workload_platform_sybase through isql, with SYBASE_PROGRESS lines
# (operations, ops/sec, failures). Runs inside the main "sybase" container of the
# platform-sybase pod (where isql, the login and a correct interfaces file are).
#
# dbplat-sybase-k8s-workload: rewritten because the previous loop
#   - never sourced /opt/sap/SYBASE.sh, so every isql call failed to start and no
#     row was ever inserted (failures counted, nothing written)
#   - used the Docker-scope sa password from shared/env instead of the pod's own
#     login (SYBASE_USER / SYBASE_PASSWORD on the container)
#   - treated isql's exit status as success (isql exits 0 even when it fails)
# Repeated START never disturbs a running workload. STOP/STATUS are unchanged
# (same PID file inside the container).
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

[[ -f "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env" ]] &&
    source "${ROOT_DIR}/db-platform/sybase/assessment/assessment.env"

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
CONTAINER_NAME="${SYBASE_KUBERNETES_CONTAINER:-sybase}"
ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"
WORKLOAD_TABLE="workload_platform_sybase"

PID_FILE="/tmp/sybase_workload.pid"
REMOTE_LOG="/tmp/sybase_workload_runtime.log"
REMOTE_RUNNER="/tmp/sybase_workload_runner.sh"

LOG_DIR="${ROOT_DIR}/runtime/logs/platform"
LOG_FILE="${LOG_DIR}/workload_platform_sybase_kubernetes.log"
mkdir -p "${LOG_DIR}"

echo
echo "=================================================="
echo " SYBASE WORKLOAD"
echo "=================================================="
echo
echo "Platform        : SAP ASE"
echo "Scope           : kubernetes"
echo "Namespace       : ${NAMESPACE}"
echo "Workload Engine : ASE isql"
echo "Database        : ${ASSESSMENT_DATABASE}"
echo "Table           : ${WORKLOAD_TABLE}"
echo "Log             : ${LOG_FILE}"
echo

command -v kubectl >/dev/null 2>&1 || { echo "STATUS: ERROR"; echo "[ERROR] kubectl unavailable"; exit 1; }

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || {
    echo "STATUS: ERROR"
    echo "[ERROR] Sybase is not deployed on Kubernetes (namespace ${NAMESPACE} not found). Press DEPLOY first."
    exit 1
}

POD_NAME="$(
    kubectl get pods -n "${NAMESPACE}" --field-selector=status.phase=Running \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null |
    grep "^${DEPLOYMENT}-" | head -1 || true
)"
[[ -n "${POD_NAME}" ]] || { echo "STATUS: ERROR"; echo "[ERROR] No running Sybase pod found in ${NAMESPACE}."; exit 1; }
echo "[INFO] Sybase pod: ${POD_NAME}"

kubectl wait --for=condition=Ready "pod/${POD_NAME}" -n "${NAMESPACE}" --timeout=120s >/dev/null
echo "[OK] Sybase pod Ready"

# run a shell snippet in the sybase container with the Sybase environment loaded
in_ase() {
    kubectl exec -i -n "${NAMESPACE}" -c "${CONTAINER_NAME}" "${POD_NAME}" -- \
        env WL_DB="${ASSESSMENT_DATABASE}" WL_TABLE="${WORKLOAD_TABLE}" \
            WL_PID="${PID_FILE}" WL_LOG="${REMOTE_LOG}" WL_RUNNER="${REMOTE_RUNNER}" \
        bash -c '. /opt/sap/SYBASE.sh >/dev/null 2>&1; '"$1"
}
ISQL='/opt/sap/OCS-16_1/bin/isql -w300 -U"${SYBASE_USER:-sa}" -P"${SYBASE_PASSWORD}" -S"${SYBASE_SERVER:-SYBASE}"'
isql_failed() { grep -Eq 'CT-LIBRARY error|ct_connect|context allocation|Login failed|^Msg [0-9]+, Level (1[1-9]|2[0-9])' <<< "$1"; }

###############################################################################
# Existing workload: never disturbed by a repeated START
###############################################################################

if in_ase 'p=$(cat "${WL_PID}" 2>/dev/null || true); [[ "$p" =~ ^[0-9]+$ ]] && kill -0 "$p" 2>/dev/null' 2>/dev/null </dev/null; then
    echo "[OK] Sybase workload already running."
    # dbplat-workload-degraded: a repeated START reports the real state (status.sh), never a blind RUNNING
    _dbplat_st="$(bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/status.sh" 2>/dev/null || true)"
    grep -E '^(STATUS|PID|\[WARN\])' <<< "${_dbplat_st}" || echo "STATUS: RUNNING"
    exit 0
fi

###############################################################################
# Connectivity (with the pod's own login)
###############################################################################

echo "[STEP] Validating ASE connectivity..."
OUT="$(printf 'select @@servername\ngo\n' | in_ase "${ISQL}" 2>&1 || true)"
if isql_failed "${OUT}" || ! grep -q '(1 row affected)' <<< "${OUT}"; then
    echo "STATUS: ERROR"
    echo "[ERROR] ASE login failed:"
    printf '%s\n' "${OUT}" | grep -v '^[[:space:]]*$' | head -8 | sed 's/^/        /'
    exit 1
fi
echo "[OK] ASE connectivity confirmed"

###############################################################################
# dbplat-sybase-ensure-db: the workload writes into the assessment database.
# A fresh DEPLOY does not create it (ASSESSMENT does), so START creates it when
# -- and only when -- it is missing. An existing database is never dropped or
# changed, so repeated STARTs are idempotent.
###############################################################################

echo "[STEP] Checking database ${ASSESSMENT_DATABASE}..."
OUT="$(printf "select db_present = case when db_id('%s') is null then 0 else 1 end\ngo\n" "${ASSESSMENT_DATABASE}" | in_ase "${ISQL}" 2>&1 || true)"
if isql_failed "${OUT}" || ! grep -Eq '^[[:space:]]+[01][[:space:]]*$' <<< "${OUT}"; then
    echo "STATUS: ERROR"
    echo "[ERROR] Could not check whether ${ASSESSMENT_DATABASE} exists:"
    printf '%s\n' "${OUT}" | grep -v '^[[:space:]]*$' | head -8 | sed 's/^/        /'
    exit 1
fi
if grep -Eq '^[[:space:]]+0[[:space:]]*$' <<< "${OUT}"; then
    PREPARE_DB="${ROOT_DIR}/db-platform/sybase/deploy/kubernetes/prepare_databases.sh"
    PREPARE_LOG="${LOG_DIR}/workload_prepare_database_sybase_kubernetes.log"
    echo "[INFO] ${ASSESSMENT_DATABASE} does not exist yet (fresh DEPLOY). Creating it..."
    [[ -x "${PREPARE_DB}" ]] || { echo "STATUS: ERROR"; echo "[ERROR] Missing ${PREPARE_DB}"; exit 1; }
    if ! SYBASE_NAMESPACE="${NAMESPACE}" SYBASE_DEPLOYMENT="${DEPLOYMENT}" \
         SYBASE_ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE}" \
         "${PREPARE_DB}" </dev/null > "${PREPARE_LOG}" 2>&1; then
        echo "STATUS: ERROR"
        echo "[ERROR] Creating ${ASSESSMENT_DATABASE} failed. Last lines of ${PREPARE_LOG}:"
        tail -15 "${PREPARE_LOG}" | sed 's/^/        /'
        exit 1
    fi
    echo "[OK] ${ASSESSMENT_DATABASE} created (details: ${PREPARE_LOG})"
else
    echo "[OK] ${ASSESSMENT_DATABASE} exists -- left as it is"
fi

###############################################################################
# Fresh workload table (execution state: dropped and recreated every new run)
###############################################################################

echo "[STEP] Recreating workload table..."
OUT="$(
cat <<SQL | in_ase "${ISQL} -D\"\${WL_DB}\"" 2>&1 || true
set nocount on
go
if object_id('${WORKLOAD_TABLE}') is not null
    drop table ${WORKLOAD_TABLE}
go
create table ${WORKLOAD_TABLE}
(
    workload_id numeric(18,0) identity not null,
    workload_ts datetime not null,
    workload_value int not null
)
go
select workload_rows = count(*) from ${WORKLOAD_TABLE}
go
SQL
)"
printf '%s\n' "${OUT}"
if isql_failed "${OUT}" || ! grep -Eq '^[[:space:]]+0[[:space:]]*$' <<< "${OUT}"; then
    echo "STATUS: ERROR"
    echo "[ERROR] Workload table was not created at zero rows."
    exit 1
fi
echo "[OK] Workload table recreated with zero rows"

###############################################################################
# Runner inside the container (sources SYBASE.sh; checks isql output, not its
# exit status; writes SYBASE_PROGRESS / SYBASE_ERROR lines)
###############################################################################

in_ase 'cat > "${WL_RUNNER}" && chmod 700 "${WL_RUNNER}"' <<'RUNNER'
#!/bin/bash
. /opt/sap/SYBASE.sh >/dev/null 2>&1
echo $$ > "${WL_PID}"
cat > /tmp/sybase_workload_batch.sql <<SQL
set nocount on
go
declare @i int
select @i = 1
while @i <= 100
begin
    insert into ${WL_TABLE} (workload_ts, workload_value) values (getdate(), @i)
    select @i = @i + 1
end
go
SQL
START_EPOCH=$(date +%s); OPS=0; FAILED=0
while :; do
    BATCH_START=$(date +%s)
    OUT=$(/opt/sap/OCS-16_1/bin/isql -w300 -U"${SYBASE_USER:-sa}" -P"${SYBASE_PASSWORD}" \
          -S"${SYBASE_SERVER:-SYBASE}" -D"${WL_DB}" -i /tmp/sybase_workload_batch.sql 2>&1)
    if printf '%s\n' "${OUT}" | grep -Eq 'CT-LIBRARY error|ct_connect|context allocation|Login failed|^Msg [0-9]+, Level (1[1-9]|2[0-9])'; then
        FAILED=$((FAILED + 1))
        printf '%s SYBASE_ERROR %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$(printf '%s' "${OUT}" | tr '\n\t' '  ' | cut -c1-300)"
    else
        OPS=$((OPS + 100))
    fi
    NOW=$(date +%s); ELAPSED=$((NOW - START_EPOCH))
    if [ "${ELAPSED}" -gt 0 ]; then OPS_SEC=$(awk -v o="${OPS}" -v e="${ELAPSED}" 'BEGIN { printf "%.2f", o / e }'); else OPS_SEC=0.00; fi
    printf '%s SYBASE_PROGRESS elapsed=%s operations=%s ops_sec=%s failed=%s\n' \
        "$(date '+%Y-%m-%dT%H:%M:%S%z')" "${ELAPSED}" "${OPS}" "${OPS_SEC}" "${FAILED}"
    [ $(( $(date +%s) - BATCH_START )) -lt 1 ] && sleep 1
done
RUNNER

: > "${LOG_FILE}"
{
    echo "=================================================="
    echo " SYBASE WORKLOAD START"
    echo "=================================================="
    echo "timestamp=$(date '+%Y-%m-%dT%H:%M:%S%z')"
    echo "scope=kubernetes"
    echo "namespace=${NAMESPACE}"
    echo "pod=${POD_NAME}"
    echo "container=${CONTAINER_NAME}"
    echo "database=${ASSESSMENT_DATABASE}"
    echo "table=${WORKLOAD_TABLE}"
    echo "starting_operations=0"
    echo "starting_failures=0"
    echo "starting_rows=0"
    echo "=================================================="
} >> "${LOG_FILE}"

echo "[STEP] Starting background ASE workload..."
in_ase 'rm -f "${WL_PID}"; : > "${WL_LOG}"; setsid nohup env WL_DB="${WL_DB}" WL_TABLE="${WL_TABLE}" WL_PID="${WL_PID}" bash "${WL_RUNNER}" >> "${WL_LOG}" 2>&1 < /dev/null & disown; sleep 1' </dev/null

###############################################################################
# Prove it works: the first batches must insert rows, not just run
###############################################################################

REMOTE_PID=""; LAST=""
for _ in $(seq 1 10); do
    sleep 2
    REMOTE_PID="$(in_ase 'cat "${WL_PID}" 2>/dev/null || true' </dev/null | tr -d '[:space:]')"
    LAST="$(in_ase 'tail -5 "${WL_LOG}" 2>/dev/null || true' </dev/null)"
    grep -Eq 'SYBASE_PROGRESS .*operations=[1-9]' <<< "${LAST}" && break
    grep -q 'SYBASE_ERROR' <<< "${LAST}" && break
done

printf '%s\n' "${LAST}" >> "${LOG_FILE}"

if ! grep -Eq 'SYBASE_PROGRESS .*operations=[1-9]' <<< "${LAST}"; then
    echo "STATUS: ERROR"
    echo "[ERROR] Sybase workload is not inserting rows:"
    printf '%s\n' "${LAST}" | tail -3 | sed 's/^/        /'
    [[ "${REMOTE_PID}" =~ ^[0-9]+$ ]] && in_ase "kill ${REMOTE_PID} 2>/dev/null; rm -f \"\${WL_PID}\"" </dev/null || true
    exit 1
fi

echo
echo "[OK] Sybase workload active inside pod ${POD_NAME} (PID ${REMOTE_PID})"
printf '%s\n' "${LAST}" | grep SYBASE_PROGRESS | tail -1 | sed 's/^/[INFO] /'
echo "[INFO] Progress inside the pod: ${REMOTE_LOG}"
echo
echo "STATUS: RUNNING"
echo
echo "=================================================="
echo " SYBASE WORKLOAD STARTED"
echo "=================================================="
