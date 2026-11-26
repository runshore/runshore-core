#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" arm postgres kubernetes || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"

STATE_FILE="${ROOT_DIR}/db-platform/postgres/runtime/state.env"

PID_FILE="/tmp/postgres_workload.pid"
LOG_FILE="${ROOT_DIR}/runtime/logs/platform/workload_platform_postgres_kubernetes.log"

if [[ ! -f "${STATE_FILE}" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] PostgreSQL is not currently deployed (state file missing)."
    exit 1
fi

source "${STATE_FILE}"

NAMESPACE="${POSTGRES_NAMESPACE}"
CLUSTER="${CNPG_CLUSTER_NAME}"
SECRET="${POSTGRES_SECRET_NAME}"
USER_KEY="${POSTGRES_SECRET_USERNAME_KEY}"
PASSWORD_KEY="${POSTGRES_SECRET_PASSWORD_KEY}"

###############################################################################
# Resolve the current CNPG primary.
#
# Do not select an arbitrary Running pod. CNPG clusters contain replicas which
# are read-only. The primary can also move after a failover, so the workload
# must discover the current primary every time it starts.
###############################################################################

PRIMARY_COUNT="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER},role=primary" \
        --field-selector=status.phase=Running \
        --no-headers 2>/dev/null |
    wc -l |
    tr -d ' '
)"

if [[ "${PRIMARY_COUNT}" == "0" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] No running CNPG primary found for cluster ${CLUSTER}."
    exit 1
fi

if [[ "${PRIMARY_COUNT}" != "1" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] Expected exactly one running CNPG primary for cluster ${CLUSTER}; found ${PRIMARY_COUNT}."
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER}" \
        -L role \
        -o wide || true
    exit 1
fi

POD="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER},role=primary" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}'
)"

if [[ -z "${POD}" ]]; then
    echo "STATUS: ERROR"
    echo "[ERROR] CNPG primary pod could not be resolved."
    exit 1
fi

PGUSER="$(
    kubectl get secret "${SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.${USER_KEY}}" |
    base64 -d
)"

PGPASSWORD="$(
    kubectl get secret "${SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.${PASSWORD_KEY}}" |
    base64 -d
)"

PGDB="$(
    kubectl get secret "${SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.database}' 2>/dev/null |
    base64 -d || true
)"

PGDB="${PGDB:-postgres}"

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if [[ "${PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        # dbplat-workload-degraded: a repeated START reports the real state (status.sh), never a blind RUNNING
        _dbplat_st="$(bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/status.sh" 2>/dev/null || true)"
        grep -E '^(STATUS|PID|\[WARN\])' <<< "${_dbplat_st}" || echo "STATUS: RUNNING"
        exit 0
    fi

    rm -f "${PID_FILE}"
fi

mkdir -p "$(dirname "${LOG_FILE}")"
: > "${LOG_FILE}"

echo "[INFO] PostgreSQL workload target: ${NAMESPACE}/${POD}/${PGDB}" \
    | tee -a "${LOG_FILE}"

###############################################################################
# Prepare pgbench schema/data.
###############################################################################

echo "[STEP] Validating pgbench schema..." | tee -a "${LOG_FILE}"

PGBENCH_SCHEMA_EXISTS="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -- \
        psql \
        -U postgres \
        -d "${PGDB}" \
        -tAc \
        "SELECT CASE
            WHEN to_regclass('public.pgbench_accounts') IS NOT NULL
             AND to_regclass('public.pgbench_branches') IS NOT NULL
             AND to_regclass('public.pgbench_history') IS NOT NULL
             AND to_regclass('public.pgbench_tellers') IS NOT NULL
            THEN 'yes'
            ELSE 'no'
         END"
)"

if [[ "${PGBENCH_SCHEMA_EXISTS}" == "yes" ]]; then
    echo "[OK] pgbench schema already exists." | tee -a "${LOG_FILE}"
else
    echo "[INFO] pgbench schema not found. Initializing as postgres..." \
        | tee -a "${LOG_FILE}"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -- \
        pgbench \
        -U postgres \
        -d "${PGDB}" \
        -i \
        -s 10 \
        >> "${LOG_FILE}" 2>&1

    echo "[OK] pgbench schema initialized." | tee -a "${LOG_FILE}"
fi

###############################################################################
# Grant only the privileges required by the pgbench runtime user.
###############################################################################

echo "[STEP] Ensuring pgbench runtime permissions..." | tee -a "${LOG_FILE}"

kubectl exec \
    -n "${NAMESPACE}" \
    "${POD}" \
    -- \
    psql \
    -U postgres \
    -d "${PGDB}" \
    -v ON_ERROR_STOP=1 \
    -c "
GRANT SELECT, INSERT, UPDATE, DELETE
ON TABLE
    public.pgbench_accounts,
    public.pgbench_branches,
    public.pgbench_history,
    public.pgbench_tellers
TO ${PGUSER};
" >> "${LOG_FILE}" 2>&1

echo "[OK] pgbench runtime permissions ensured for ${PGUSER}." \
    | tee -a "${LOG_FILE}"

###############################################################################
# Validate the prepared schema.
###############################################################################

echo "[STEP] Validating pgbench tables..." | tee -a "${LOG_FILE}"

PGBENCH_TABLE_COUNT="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${POD}" \
        -- \
        psql \
        -U postgres \
        -d "${PGDB}" \
        -tAc \
        "SELECT count(*)
           FROM pg_catalog.pg_tables
          WHERE schemaname = 'public'
            AND tablename IN (
                'pgbench_accounts',
                'pgbench_branches',
                'pgbench_history',
                'pgbench_tellers'
            )"
)"

if [[ "${PGBENCH_TABLE_COUNT}" != "4" ]]; then
    echo "[ERROR] pgbench schema validation failed: expected 4 tables, found ${PGBENCH_TABLE_COUNT}." \
        | tee -a "${LOG_FILE}"
    exit 1
fi

echo "[OK] pgbench schema validated." | tee -a "${LOG_FILE}"

###############################################################################
# Start the actual workload as the application user.
###############################################################################

echo "[STEP] Starting pgbench workload..." | tee -a "${LOG_FILE}"

###############################################################################
# dbplat-workload-failover: ride through a failover.
#   - pgbench connects to the ${CLUSTER}-rw service, which always points at the
#     current primary (not 127.0.0.1 inside one pod);
#   - a small loop restarts pgbench (on any running instance pod) if a failover
#     drops it, until STOP or the workload time limit;
#   - --progress-timestamp puts the clock time on every progress line, so the
#     run stays one continuous timeline across a restart (Insights, Splunk feed).
###############################################################################

RW_SERVICE="${CLUSTER}-rw"

(
    trap 'exit 0' TERM INT
    while :; do
        RUN_POD="$(
            kubectl get pods \
                -n "${NAMESPACE}" \
                -l "cnpg.io/cluster=${CLUSTER},role" \
                --field-selector=status.phase=Running \
                -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
        )"
        if [[ -n "${RUN_POD}" ]]; then
            kubectl exec \
                -n "${NAMESPACE}" \
                "${RUN_POD}" \
                -c postgres \
                -- \
                env \
                "PGPASSWORD=${PGPASSWORD}" \
                pgbench \
                -h "${RW_SERVICE}" \
                -p 5432 \
                -U "${PGUSER}" \
                -d "${PGDB}" \
                -c 4 \
                -j 4 \
                -T 86400 \
                -P 5 \
                --progress-timestamp || true
        fi
        echo "[WARN] $(date -u +%H:%M:%S) pgbench stopped (failover?) - reconnecting through ${RW_SERVICE} in 2 s"
        sleep 2
    done
) >> "${LOG_FILE}" 2>&1 &

PID="$!"
echo "${PID}" > "${PID_FILE}"

sleep 2

if kill -0 "${PID}" 2>/dev/null; then
    echo "[INFO] pgbench connects through ${RW_SERVICE} and reconnects after a failover"
    echo "STATUS: RUNNING"
    echo "PID: ${PID}"
else
    echo "STATUS: ERROR"
    echo "[ERROR] pgbench exited during startup."
    rm -f "${PID_FILE}"
    tail -20 "${LOG_FILE}" || true
    exit 1
fi
