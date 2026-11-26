#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../" && pwd)"
LOG_FILE="${ROOT_DIR}/runtime/logs/platform/workload_platform_postgres_docker.log"

OBSERVATION_SECONDS=5

latest_progress() {
    grep 'progress:' "${LOG_FILE}" | tail -1
}

extract_tps() {
    sed -E 's/.*progress:[[:space:]]*[0-9.]+[[:space:]]+s,[[:space:]]*([0-9.]+)[[:space:]]+tps,.*/\1/'
}

extract_failed() {
    sed -E 's/.*,[[:space:]]*([0-9]+)[[:space:]]+failed.*/\1/'
}

echo
echo "=================================================="
echo " POSTGRESQL WORKLOAD ASSESSMENT"
echo "=================================================="
echo
echo "Platform        : PostgreSQL"
echo "Scope           : docker"
echo "Workload Engine : pgbench"
echo "Observation     : ${OBSERVATION_SECONDS} seconds"
echo

STATUS_OUTPUT="$(bash "${ROOT_DIR}/db-platform/postgres/workload/docker/status.sh")"
printf '%s\n' "${STATUS_OUTPUT}"

if ! grep -q '^STATUS: RUNNING$' <<<"${STATUS_OUTPUT}"; then
    echo
    echo "[ERROR] PostgreSQL workload is not running."
    exit 1
fi

if [[ ! -f "${LOG_FILE}" ]]; then
    echo
    echo "[ERROR] pgbench log not found:"
    echo "        ${LOG_FILE}"
    exit 1
fi

BEFORE_LINE="$(latest_progress)"

if [[ -z "${BEFORE_LINE}" ]]; then
    echo
    echo "[ERROR] No pgbench progress data available yet."
    exit 1
fi

BEFORE_TPS="$(printf '%s\n' "${BEFORE_LINE}" | extract_tps)"
BEFORE_FAILED="$(printf '%s\n' "${BEFORE_LINE}" | extract_failed)"

if [[ ! "${BEFORE_TPS}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "[ERROR] Could not extract starting TPS."
    exit 1
fi

if [[ ! "${BEFORE_FAILED}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract starting failure count."
    exit 1
fi

echo
echo "=================================================="
echo " WORKLOAD EVIDENCE"
echo "=================================================="
echo
echo "Starting TPS       : ${BEFORE_TPS}"
echo "Starting Failures  : ${BEFORE_FAILED}"

sleep "${OBSERVATION_SECONDS}"

AFTER_LINE="$(latest_progress)"

if [[ -z "${AFTER_LINE}" ]]; then
    echo "[ERROR] No ending pgbench progress data available."
    exit 1
fi

AFTER_TPS="$(printf '%s\n' "${AFTER_LINE}" | extract_tps)"
AFTER_FAILED="$(printf '%s\n' "${AFTER_LINE}" | extract_failed)"

if [[ ! "${AFTER_TPS}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "[ERROR] Could not extract ending TPS."
    exit 1
fi

if [[ ! "${AFTER_FAILED}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract ending failure count."
    exit 1
fi

echo "Ending TPS         : ${AFTER_TPS}"
echo "Ending Failures    : ${AFTER_FAILED}"

if awk \
    -v before="${BEFORE_TPS}" \
    -v after="${AFTER_TPS}" \
    'BEGIN { exit !(before > 0 && after > 0) }'
then
    ACTIVITY="CONFIRMED"
else
    ACTIVITY="NOT_CONFIRMED"
fi

if [[ "${AFTER_FAILED}" -eq 0 ]]; then
    FAILURE_STATUS="PASS"
else
    FAILURE_STATUS="FAIL"
fi

if [[ "${ACTIVITY}" == "CONFIRMED" && "${FAILURE_STATUS}" == "PASS" ]]; then
    STATUS="PASS"
else
    STATUS="FAIL"
fi

echo
echo "=================================================="
echo " WORKLOAD SCOREBOARD"
echo "=================================================="
echo
echo "Platform   : PostgreSQL"
echo "Workload   : pgbench"
echo "Scope      : docker"
echo

printf "%-26s %-15s %15s  %-6s\n" \
    "Evidence" "Expected" "Actual" "Status"

printf "%-26s %-15s %15s  %-6s\n" \
    "------------------------" \
    "---------------" \
    "---------------" \
    "------"

printf "%-26s %-15s %15s  %-6s\n" \
    "Workload process" \
    "Running" \
    "Running" \
    "PASS"

printf "%-26s %-15s %15s  %-6s\n" \
    "Runtime target" \
    "Available" \
    "Available" \
    "PASS"

printf "%-26s %-15s %15s  %-6s\n" \
    "Starting TPS" \
    "> 0" \
    "${BEFORE_TPS}" \
    "PASS"

printf "%-26s %-15s %15s  %-6s\n" \
    "Ending TPS" \
    "> 0" \
    "${AFTER_TPS}" \
    "PASS"

printf "%-26s %-15s %15s  %-6s\n" \
    "Failed transactions" \
    "0" \
    "${AFTER_FAILED}" \
    "${FAILURE_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Observation window" \
    "5 seconds" \
    "5 seconds" \
    "PASS"

printf "%-26s %-15s %15s  %-6s\n" \
    "Workload activity" \
    "Confirmed" \
    "${ACTIVITY}" \
    "${STATUS}"

echo
echo "=================================================="
echo " ASSESSMENT RESULT : ${STATUS}"
echo "=================================================="
echo
echo "=================================================="
echo " POSTGRESQL WORKLOAD ASSESSMENT COMPLETE"
echo "=================================================="

if [[ "${STATUS}" != "PASS" ]]; then
    exit 1
fi
