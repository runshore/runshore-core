#!/usr/bin/env bash
set -Eeuo pipefail
# dbplat-workload-timer: set the deadline (stops by itself after WORKLOAD_MAX_MINUTES)
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_timer.sh" arm postgres docker || true

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"

PID_FILE="/tmp/postgres_workload.pid"
LOG_FILE="${ROOT_DIR}/runtime/logs/platform/workload_platform_postgres_docker.log"

CONTAINER="${POSTGRES_CONTAINER_NAME:-postgres-assessment}"
USER="${POSTGRES_USER:-postgres}"
DATABASE="${POSTGRES_DATABASE:-assessmentdb}"

if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"

    if [[ "${PID}" =~ ^[0-9]+$ ]] &&
       kill -0 "${PID}" 2>/dev/null
    then
        echo "STATUS: RUNNING"
        echo "PID: ${PID}"
        exit 0
    fi

    rm -f "${PID_FILE}"
fi

docker ps --format '{{.Names}}' |
    grep -qx "${CONTAINER}" || {
        echo "STATUS: ERROR"
        echo "[ERROR] PostgreSQL container not running: ${CONTAINER}"
        exit 1
    }

docker exec "${CONTAINER}" pgbench --version >/dev/null 2>&1 || {
    echo "STATUS: ERROR"
    echo "[ERROR] pgbench is not available in ${CONTAINER}"
    exit 1
}

mkdir -p "$(dirname "${LOG_FILE}")"
: > "${LOG_FILE}"

echo "[INFO] Ensuring pgbench dataset exists"

if ! docker exec "${CONTAINER}" \
    psql \
    -U "${USER}" \
    -d "${DATABASE}" \
    -tAc "SELECT to_regclass('public.pgbench_accounts')" |
    grep -qx 'pgbench_accounts'
then
    echo "[INFO] Initializing pgbench dataset"

    docker exec "${CONTAINER}" \
        pgbench \
        -U "${USER}" \
        -d "${DATABASE}" \
        -i \
        -s 10
fi

echo "[OK] pgbench dataset ready"

nohup docker exec "${CONTAINER}" \
    pgbench \
    -U "${USER}" \
    -d "${DATABASE}" \
    -c 4 \
    -j 4 \
    -T 86400 \
    -P 5 \
    >> "${LOG_FILE}" 2>&1 &

PID="$!"
echo "${PID}" > "${PID_FILE}"

sleep 2

if kill -0 "${PID}" 2>/dev/null; then
    echo "STATUS: RUNNING"
    echo "PID: ${PID}"
else
    echo "STATUS: ERROR"
    echo "[ERROR] pgbench exited during startup"
    rm -f "${PID_FILE}"
    tail -20 "${LOG_FILE}" || true
    exit 1
fi
