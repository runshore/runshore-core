#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

LOG_FILE="${ROOT_DIR}/runtime/logs/platform/workload_platform_sybase_docker.log"
OBSERVATION_SECONDS=5

echo
echo "=================================================="
echo " SYBASE WORKLOAD ASSESSMENT"
echo "=================================================="
echo
echo "Platform        : SAP ASE"
echo "Scope           : docker"
echo "Workload Engine : ASE isql"
echo "Observation     : ${OBSERVATION_SECONDS} seconds"
echo

###############################################################################
# Workload state
###############################################################################

STATUS_OUTPUT="$(bash "${SCRIPT_DIR}/status.sh")"
printf '%s\n' "${STATUS_OUTPUT}"

if ! grep -q '^STATUS: RUNNING$' <<<"${STATUS_OUTPUT}"; then
    echo
    echo "[ERROR] Sybase workload is not running."
    exit 1
fi

###############################################################################
# Runtime log
###############################################################################

if [[ ! -f "${LOG_FILE}" ]]; then
    echo
    echo "[ERROR] Sybase workload log not found:"
    echo "        ${LOG_FILE}"
    exit 1
fi

if [[ ! -s "${LOG_FILE}" ]]; then
    echo
    echo "[ERROR] Sybase workload log is empty:"
    echo "        ${LOG_FILE}"
    exit 1
fi

###############################################################################
# Progress parsing
###############################################################################

latest_progress() {
    grep 'SYBASE_PROGRESS' "${LOG_FILE}" | tail -1
}

extract_operations() {
    sed -E 's/.*operations=([0-9]+).*/\1/'
}

extract_ops_sec() {
    sed -E 's/.*ops_sec=([0-9]+([.][0-9]+)?).*/\1/'
}

extract_failed() {
    sed -E 's/.*failed=([0-9]+).*/\1/'
}

###############################################################################
# Starting evidence
###############################################################################

BEFORE_LINE="$(latest_progress)"

if [[ -z "${BEFORE_LINE}" ]]; then
    echo
    echo "[ERROR] No SYBASE_PROGRESS data available."
    exit 1
fi

BEFORE_OPERATIONS="$(printf '%s\n' "${BEFORE_LINE}" | extract_operations)"
BEFORE_OPS_SEC="$(printf '%s\n' "${BEFORE_LINE}" | extract_ops_sec)"
BEFORE_FAILED="$(printf '%s\n' "${BEFORE_LINE}" | extract_failed)"

if [[ ! "${BEFORE_OPERATIONS}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract starting operation count."
    exit 1
fi

if [[ ! "${BEFORE_OPS_SEC}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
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
echo "Starting Ops/sec    : ${BEFORE_OPS_SEC}"
echo "Starting Failures   : ${BEFORE_FAILED}"

###############################################################################
# Observation
###############################################################################

sleep "${OBSERVATION_SECONDS}"

AFTER_LINE="$(latest_progress)"

if [[ -z "${AFTER_LINE}" ]]; then
    echo
    echo "[ERROR] No ending SYBASE_PROGRESS data available."
    exit 1
fi

AFTER_OPERATIONS="$(printf '%s\n' "${AFTER_LINE}" | extract_operations)"
AFTER_OPS_SEC="$(printf '%s\n' "${AFTER_LINE}" | extract_ops_sec)"
AFTER_FAILED="$(printf '%s\n' "${AFTER_LINE}" | extract_failed)"

if [[ ! "${AFTER_OPERATIONS}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract ending operation count."
    exit 1
fi

if [[ ! "${AFTER_OPS_SEC}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "[ERROR] Could not extract ending operations/sec."
    exit 1
fi

if [[ ! "${AFTER_FAILED}" =~ ^[0-9]+$ ]]; then
    echo "[ERROR] Could not extract ending failure count."
    exit 1
fi

echo "Ending Operations   : ${AFTER_OPERATIONS}"
echo "Ending Ops/sec      : ${AFTER_OPS_SEC}"
echo "Ending Failures     : ${AFTER_FAILED}"

###############################################################################
# Evidence calculations
###############################################################################

OPERATIONS_DELTA=$((AFTER_OPERATIONS - BEFORE_OPERATIONS))

if (( OPERATIONS_DELTA > 0 )); then
    ACTIVITY="CONFIRMED"
    ACTIVITY_STATUS="PASS"
else
    ACTIVITY="NOT_CONFIRMED"
    ACTIVITY_STATUS="FAIL"
fi

if (( AFTER_FAILED >= BEFORE_FAILED )); then
    FAILED_DELTA=$((AFTER_FAILED - BEFORE_FAILED))
else
    FAILED_DELTA="${AFTER_FAILED}"
fi

if [[ "${FAILED_DELTA}" -eq 0 ]]; then
    FAILURE_STATUS="PASS"
else
    FAILURE_STATUS="FAIL"
fi

if awk \
    -v before="${BEFORE_OPS_SEC}" \
    -v after="${AFTER_OPS_SEC}" \
    'BEGIN { exit !(before > 0 && after > 0) }'
then
    THROUGHPUT_STATUS="PASS"
else
    THROUGHPUT_STATUS="FAIL"
fi

if [[ "${ACTIVITY_STATUS}" == "PASS" &&
      "${THROUGHPUT_STATUS}" == "PASS" &&
      "${FAILURE_STATUS}" == "PASS" ]]
then
    STATUS="PASS"
else
    STATUS="FAIL"
fi

###############################################################################
# Scoreboard
###############################################################################

echo
echo "=================================================="
echo " WORKLOAD SCOREBOARD"
echo "=================================================="
echo
echo "Platform   : SAP ASE"
echo "Workload   : ASE isql"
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
    "${BEFORE_OPS_SEC}" \
    "${THROUGHPUT_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Ending Ops/sec" \
    "> 0" \
    "${AFTER_OPS_SEC}" \
    "${THROUGHPUT_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Operations completed" \
    "> 0 delta" \
    "${OPERATIONS_DELTA}" \
    "${ACTIVITY_STATUS}"

printf "%-26s %-15s %15s  %-6s\n" \
    "Failed operations" \
    "0 delta" \
    "${FAILED_DELTA}" \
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
echo " SYBASE WORKLOAD ASSESSMENT COMPLETE"
echo "=================================================="

if [[ "${STATUS}" != "PASS" ]]; then
    exit 1
fi
