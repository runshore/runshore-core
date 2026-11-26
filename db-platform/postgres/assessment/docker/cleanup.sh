#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/db-platform/postgres/assessment/assessment.env"

CONTAINER_NAME="${POSTGRES_CONTAINER:-postgres-assessment}"
DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"

RUNTIME_ROOT="${ROOT_DIR}/runtime"
ASSESSMENT_RUNTIME="${RUNTIME_ROOT}/assessments/postgres"
LOG_DIR="${RUNTIME_ROOT}/logs/platform"

WORKLOAD_LOG="${LOG_DIR}/workload_platform_postgres_docker.log"

echo
echo "=================================================="
echo " POSTGRES ASSESSMENT CLEANUP"
echo "=================================================="
echo

###############################################################################
# DOCKER
###############################################################################

echo "[STEP] Validating Docker..."

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker unavailable"
    exit 1
}

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"; then
    echo "[ERROR] PostgreSQL container is not running: ${CONTAINER_NAME}"
    exit 1
fi

echo "[OK] PostgreSQL container running"

###############################################################################
# STOP PG_BENCH WORKLOAD
###############################################################################

echo
echo "[STEP] Stopping PostgreSQL workload..."

PIDS="$(
    pgrep -f "docker exec ${CONTAINER_NAME} pgbench" 2>/dev/null || true
)"

if [[ -n "${PIDS}" ]]; then
    while IFS= read -r PID; do
        [[ -z "${PID}" ]] && continue
        echo "[INFO] Stopping pgbench PID ${PID}..."
        kill "${PID}" 2>/dev/null || true
    done <<< "${PIDS}"

    sleep 1
fi

PIDS="$(
    pgrep -f "docker exec ${CONTAINER_NAME} pgbench" 2>/dev/null || true
)"

if [[ -n "${PIDS}" ]]; then
    while IFS= read -r PID; do
        [[ -z "${PID}" ]] && continue
        echo "[WARN] Force stopping pgbench PID ${PID}..."
        kill -9 "${PID}" 2>/dev/null || true
    done <<< "${PIDS}"
fi

echo "[OK] PostgreSQL workload stopped"

###############################################################################
# TERMINATE DATABASE CONNECTIONS
###############################################################################

echo
echo "[STEP] Terminating assessment database connections..."

docker exec "${CONTAINER_NAME}" \
    psql \
    -U postgres \
    -d postgres \
    -v ON_ERROR_STOP=1 \
    -c "
        SELECT pg_terminate_backend(pid)
        FROM pg_stat_activity
        WHERE datname = '${DATABASE}'
          AND pid <> pg_backend_pid();
    " >/dev/null

echo "[OK] Assessment connections terminated"

###############################################################################
# DROP DATABASE
###############################################################################

echo
echo "[STEP] Removing assessment database..."

DB_EXISTS="$(
    docker exec "${CONTAINER_NAME}" \
        psql \
        -U postgres \
        -d postgres \
        -tA \
        -v ON_ERROR_STOP=1 \
        -c "
            SELECT count(*)
            FROM pg_database
            WHERE datname = '${DATABASE}';
        "
)"

DB_EXISTS="$(printf '%s' "${DB_EXISTS}" | tr -d '[:space:]')"

case "${DB_EXISTS}" in
    0)
        echo "[OK] Assessment database already absent"
        ;;
    1)
        docker exec "${CONTAINER_NAME}" \
            psql \
            -U postgres \
            -d postgres \
            -v ON_ERROR_STOP=1 \
            -c "DROP DATABASE ${DATABASE};"

        echo "[OK] Assessment database removed"
        ;;
    *)
        echo "[ERROR] Unexpected database existence result: ${DB_EXISTS}"
        exit 1
        ;;
esac

###############################################################################
# RESET RUNTIME STATE
###############################################################################

echo
echo "[STEP] Resetting PostgreSQL assessment runtime..."

rm -rf "${ASSESSMENT_RUNTIME}"
mkdir -p "${ASSESSMENT_RUNTIME}"

echo "[OK] Assessment runtime reset"

###############################################################################
# RESET WORKLOAD LOG
###############################################################################

echo
echo "[STEP] Resetting PostgreSQL workload log..."

mkdir -p "${LOG_DIR}"
: > "${WORKLOAD_LOG}"

echo "[OK] Workload log reset"

###############################################################################
# FINAL VALIDATION
###############################################################################

echo
echo "[STEP] Validating clean state..."

REMAINING_PIDS="$(
    pgrep -f "docker exec ${CONTAINER_NAME} pgbench" 2>/dev/null || true
)"

if [[ -n "${REMAINING_PIDS}" ]]; then
    echo "[ERROR] pgbench is still running:"
    echo "${REMAINING_PIDS}"
    exit 1
fi

DB_REMAINS="$(
    docker exec "${CONTAINER_NAME}" \
        psql \
        -U postgres \
        -d postgres \
        -tA \
        -v ON_ERROR_STOP=1 \
        -c "
            SELECT count(*)
            FROM pg_database
            WHERE datname = '${DATABASE}';
        " |
        tr -d '[:space:]'
)"

if [[ "${DB_REMAINS}" != "0" ]]; then
    echo "[ERROR] Assessment database still exists: ${DATABASE}"
    exit 1
fi

echo "[OK] No active pgbench workload"
echo "[OK] Assessment database absent"
echo "[OK] Assessment runtime empty"
echo "[OK] Workload log reset"

echo
echo "=================================================="
echo " POSTGRES ASSESSMENT CLEAN"
echo "=================================================="
echo
