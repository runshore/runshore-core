#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd
)"

source "${ROOT_DIR}/db-platform/mysql/assessment/assessment.env"

CONTAINER_NAME="${MYSQL_CONTAINER:-mysql-assessment}"
MYSQL_USER="${MYSQL_USER:-root}"
MYSQL_PASSWORD="${MYSQL_PASSWORD:-mysql}"
ASSESSMENT_DATABASE="${ASSESSMENT_DATABASE:-assessmentdb}"

WORKLOAD_STOP="${ROOT_DIR}/db-platform/mysql/workload/docker/stop.sh"
PREPARE_SCRIPT="${ROOT_DIR}/db-platform/mysql/assessment/docker/prepare_assessment.sh"

RUNTIME_DIR="${ROOT_DIR}/runtime/assessments/mysql"
WORKLOAD_LOG="${ROOT_DIR}/runtime/logs/platform/workload_platform_mysql_docker.log"

PID_FILE="/tmp/mysql_workload.pid"
WORKLOAD_CONTAINER="mysql-sysbench-workload"

echo
echo "=================================================="
echo " MYSQL ASSESSMENT CLEANUP"
echo "=================================================="
echo

###############################################################################
# VALIDATE DOCKER
###############################################################################

echo "[STEP] Validating Docker..."

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker unavailable"
    exit 1
}

if ! docker ps --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"
then
    echo "[ERROR] MySQL container is not running: ${CONTAINER_NAME}"
    exit 1
fi

echo "[OK] MySQL container running"

###############################################################################
# STOP WORKLOAD
###############################################################################

echo
echo "[STEP] Stopping MySQL workload..."

if [[ -x "${WORKLOAD_STOP}" ]]
then
    bash "${WORKLOAD_STOP}"
else
    echo "[WARN] Workload stop script is not executable: ${WORKLOAD_STOP}"

    if [[ -f "${PID_FILE}" ]]
    then
        PID="$(cat "${PID_FILE}" 2>/dev/null || true)"

        if [[ "${PID}" =~ ^[0-9]+$ ]] &&
           kill -0 "${PID}" 2>/dev/null
        then
            echo "[INFO] Stopping MySQL workload PID ${PID}..."
            kill "${PID}" 2>/dev/null || true
            sleep 1
            kill -9 "${PID}" 2>/dev/null || true
        fi

        rm -f "${PID_FILE}"
    fi

    docker rm -f -v "${WORKLOAD_CONTAINER}" >/dev/null 2>&1 || true
fi

rm -f "${PID_FILE}"

echo "[OK] MySQL workload stopped"

###############################################################################
# VERIFY NO STALE WORKLOAD CONTAINER
###############################################################################

echo
echo "[STEP] Checking for stale Sysbench container..."

if docker ps -a --format '{{.Names}}' |
   grep -qx "${WORKLOAD_CONTAINER}"
then
    docker rm -f -v "${WORKLOAD_CONTAINER}" >/dev/null 2>&1 || true
fi

if docker ps -a --format '{{.Names}}' |
   grep -qx "${WORKLOAD_CONTAINER}"
then
    echo "[ERROR] Stale Sysbench container remains: ${WORKLOAD_CONTAINER}"
    exit 1
fi

echo "[OK] No stale Sysbench container"

###############################################################################
# VERIFY NO STALE PID
###############################################################################

echo
echo "[STEP] Checking for stale workload PID..."

if [[ -f "${PID_FILE}" ]]
then
    echo "[ERROR] Workload PID file still exists: ${PID_FILE}"
    exit 1
fi

echo "[OK] No stale workload PID"

###############################################################################
# RESET ASSESSMENT RUNTIME
###############################################################################

echo
echo "[STEP] Resetting MySQL assessment runtime..."

rm -rf "${RUNTIME_DIR}"

mkdir -p \
    "${RUNTIME_DIR}/backups/full" \
    "${RUNTIME_DIR}/binlog" \
    "${RUNTIME_DIR}/state" \
    "${RUNTIME_DIR}/customer-order-assessment"

echo "[OK] Assessment runtime reset"

###############################################################################
# RESET WORKLOAD LOG
###############################################################################

echo
echo "[STEP] Resetting MySQL workload log..."

rm -f "${WORKLOAD_LOG}"

mkdir -p "$(dirname "${WORKLOAD_LOG}")"

: > "${WORKLOAD_LOG}"

echo "[OK] Workload log reset"

###############################################################################
# VERIFY DATABASE STATE
###############################################################################

echo
echo "[STEP] Validating assessment database state..."

DB_EXISTS="$(
    docker exec "${CONTAINER_NAME}" \
        mysql \
        -u"${MYSQL_USER}" \
        -p"${MYSQL_PASSWORD}" \
        -N -B \
        -e "
            SELECT COUNT(*)
            FROM information_schema.schemata
            WHERE schema_name='${ASSESSMENT_DATABASE}';
        "
)"

if [[ "${DB_EXISTS}" != "1" ]]
then
    echo "[OK] Assessment database absent"
else
    echo "[INFO] Assessment database exists; prepare_assessment.sh will recreate it"
fi

###############################################################################
# FINAL STATE
###############################################################################

echo
echo "[STEP] Validating clean workload state..."

if [[ -f "${PID_FILE}" ]]
then
    echo "[ERROR] PID file remains: ${PID_FILE}"
    exit 1
fi

if docker ps -a --format '{{.Names}}' |
   grep -qx "${WORKLOAD_CONTAINER}"
then
    echo "[ERROR] Sysbench sidecar remains: ${WORKLOAD_CONTAINER}"
    exit 1
fi

if [[ -s "${WORKLOAD_LOG}" ]]
then
    echo "[ERROR] Workload log is not empty"
    exit 1
fi

echo "[OK] No active MySQL workload"
echo "[OK] No Sysbench sidecar"
echo "[OK] No workload PID"
echo "[OK] Assessment runtime reset"
echo "[OK] Workload log reset"

echo
echo "=================================================="
echo " MYSQL ASSESSMENT CLEAN"
echo "=================================================="
echo
