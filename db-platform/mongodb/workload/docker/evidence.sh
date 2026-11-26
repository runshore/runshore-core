#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

LOG_FILE="${ROOT_DIR}/runtime/logs/platform/workload_platform_mongodb_docker.log"
OBSERVATION_SECONDS=5

echo
echo "=================================================="
echo " MONGODB WORKLOAD ASSESSMENT"
echo "=================================================="
echo
echo "Platform        : MongoDB"
echo "Scope           : docker"
echo "Workload Engine : YCSB"
echo "Observation     : ${OBSERVATION_SECONDS} seconds"
echo

STATUS_OUTPUT="$(bash "${SCRIPT_DIR}/status.sh")"
printf '%s\n' "${STATUS_OUTPUT}"

if ! grep -q '^STATUS: RUNNING$' <<<"${STATUS_OUTPUT}"; then
    echo
    echo "[ERROR] MongoDB YCSB workload is not running."
    exit 1
fi

if [[ ! -s "${LOG_FILE}" ]]; then
    echo
    echo "[ERROR] YCSB log is missing or empty:"
    echo "        ${LOG_FILE}"
    exit 1
fi

latest_progress() {
    grep -E \
        '^[0-9]{4}-[0-9]{2}-[0-9]{2} .* [0-9]+ sec: [0-9]+ operations; .* current ops/sec' \
        "${LOG_FILE}" |
        tail -1
}

extract_operations() {
    sed -E \
        's/.* [0-9]+ sec:[[:space:]]*([0-9]+)[[:space:]]+operations;.*/\1/'
}

extract_ops_per_sec() {
    sed -E \
        's/.*operations;[[:space:]]*([0-9.]+)[[:space:]]+current ops\/sec.*/\1/'
}

extract_failed() {
    local line="$1"

    local read_failed
    local update_failed

    read_failed="$(
        printf '%s\n' "${line}" |
            sed -nE 's/.*\[READ-FAILED:[[:space:]]*Count=([0-9]+).*/\1/p'
    )"

    update_failed="$(
        printf '%s\n' "${line}" |
            sed -nE 's/.*\[UPDATE-FAILED:[[:space:]]*Count=([0-9]+).*/\1/p'
    )"

    read_failed="${read_failed:-0}"
    update_failed="${update_failed:-0}"

    echo $((read_failed + update_failed))
}

BEFORE_LINE="$(latest_progress)"

if [[ -z "${BEFORE_LINE}" ]]; then
    echo
    echo "[ERROR] No YCSB progress data available."
    exit 1
fi

BEFORE_OPERATIONS="$(extract_operations <<<"${BEFORE_LINE}")"
BEFORE_OPS_PER_SEC="$(extract_ops_per_sec <<<"${BEFORE_LINE}")"
BEFORE_FAILED="$(extract_failed "${BEFORE_LINE}")"

if [[ ! "${BEFORE_OPERATIONS}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract starting operation count."
    exit 1
fi

if [[ ! "${BEFORE_OPS_PER_SEC}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "[ERROR] Could not extract starting operations/sec."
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
echo "Starting Operations : ${BEFORE_OPERATIONS}"
echo "Starting Ops/sec    : ${BEFORE_OPS_PER_SEC}"
echo "Starting Failures   : ${BEFORE_FAILED}"

sleep "${OBSERVATION_SECONDS}"

AFTER_LINE="$(latest_progress)"

if [[ -z "${AFTER_LINE}" ]]; then
    echo
    echo "[ERROR] No ending YCSB progress data available."
    exit 1
fi

AFTER_OPERATIONS="$(extract_operations <<<"${AFTER_LINE}")"
AFTER_OPS_PER_SEC="$(extract_ops_per_sec <<<"${AFTER_LINE}")"
AFTER_FAILED="$(extract_failed "${AFTER_LINE}")"

if [[ ! "${AFTER_OPERATIONS}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract ending operation count."
    exit 1
fi

if [[ ! "${AFTER_OPS_PER_SEC}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "[ERROR] Could not extract ending operations/sec."
    exit 1
fi

if [[ ! "${AFTER_FAILED}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract ending failure count."
    exit 1
fi

OPERATIONS_DELTA=$((AFTER_OPERATIONS - BEFORE_OPERATIONS))

echo "Ending Operations   : ${AFTER_OPERATIONS}"
echo "Ending Ops/sec      : ${AFTER_OPS_PER_SEC}"
echo "Ending Failures     : ${AFTER_FAILED}"

if (( OPERATIONS_DELTA > 0 )); then
    ACTIVITY="CONFIRMED"
    ACTIVITY_STATUS="PASS"
else
    ACTIVITY="NOT_CONFIRMED"
    ACTIVITY_STATUS="FAIL"
fi

if awk \
    -v value="${BEFORE_OPS_PER_SEC}" \
    'BEGIN { exit !(value > 0) }'
then
    START_TPS_STATUS="PASS"
else
    START_TPS_STATUS="FAIL"
fi

if awk \
    -v value="${AFTER_OPS_PER_SEC}" \
    'BEGIN { exit !(value > 0) }'
then
    END_TPS_STATUS="PASS"
else
    END_TPS_STATUS="FAIL"
fi

if [[ "${AFTER_FAILED}" -eq 0 ]]; then
    FAILURE_STATUS="PASS"
else
    FAILURE_STATUS="FAIL"
fi

if [[ "${START_TPS_STATUS}" == "PASS" &&
      "${END_TPS_STATUS}" == "PASS" &&
      "${ACTIVITY_STATUS}" == "PASS" &&
      "${FAILURE_STATUS}" == "PASS" ]]
then
    STATUS="PASS"
else
    STATUS="FAIL"
fi

echo
echo "=================================================="
echo " WORKLOAD SCOREBOARD"
echo "=================================================="
echo
echo "Platform   : MongoDB"
echo "Workload   : YCSB"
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
    "Starting Ops/sec" \
    "> 0" \
    "${BEFORE_OPS_PER_SEC}" \
    "${START_TPS_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Ending Ops/sec" \
    "> 0" \
    "${AFTER_OPS_PER_SEC}" \
    "${END_TPS_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Operations completed" \
    "> 0 delta" \
    "${OPERATIONS_DELTA}" \
    "${ACTIVITY_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Failed operations" \
    "0" \
    "${AFTER_FAILED}" \
    "${FAILURE_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Observation window" \
    "${OBSERVATION_SECONDS} seconds" \
    "${OBSERVATION_SECONDS} seconds" \
    "PASS"

printf "%-26s %-15s %15s  %-6s\n" \
    "Workload activity" \
    "Confirmed" \
    "${ACTIVITY}" \
    "${ACTIVITY_STATUS}"

echo
echo "=================================================="
echo " ASSESSMENT RESULT : ${STATUS}"
echo "=================================================="
echo
echo "=================================================="
echo " MONGODB WORKLOAD ASSESSMENT COMPLETE"
echo "=================================================="

if [[ "${STATUS}" != "PASS" ]]; then
    exit 1
fi
