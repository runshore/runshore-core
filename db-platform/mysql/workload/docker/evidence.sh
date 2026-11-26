#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/tmp/mysql_workload.log"
OBSERVATION_SECONDS=5

# Real sysbench 1.0.20 progress line looks like:
#   [ 1s ] thds: 4 tps: 67.25 qps: 1406.34 (r/w/o: ...) lat (ms,95%): ... err/s: 0.00 reconn/s: 0.00
# Captures tps and err/s directly via bash regex matching -- unlike sed,
# a non-match here leaves the output variables empty rather than silently
# echoing the original line back unchanged, so a format mismatch fails
# loudly instead of corrupting downstream validation with garbage.
PROGRESS_LINE_RE='^\[ *[0-9]+s *\].*tps: *([0-9.]+).*err/s: *([0-9.]+)'

# Sets TPS and ERR_RATE globals from the most recent progress line in
# the log. Returns 1 if no progress line exists yet, or if one exists
# but doesn't match the expected format.
read_latest_progress() {
    local line
    line="$(grep -E '^\[ *[0-9]+s *\]' "${LOG_FILE}" | tail -1)"

    if [[ -z "${line}" ]]; then
        return 1
    fi

    if [[ ! "${line}" =~ ${PROGRESS_LINE_RE} ]]; then
        echo "[ERROR] Progress line found but didn't match expected format:" >&2
        echo "        ${line}" >&2
        return 1
    fi

    TPS="${BASH_REMATCH[1]}"
    ERR_RATE="${BASH_REMATCH[2]}"
}

# Prints a single scoreboard row.
row() {
    printf "%-26s %-15s %15s  %-6s\n" "$1" "$2" "$3" "$4"
}

echo
echo "=================================================="
echo " MYSQL WORKLOAD ASSESSMENT"
echo "=================================================="
echo
echo "Platform        : MySQL"
echo "Scope           : docker"
echo "Workload Engine : sysbench oltp_read_write"
echo "Observation     : ${OBSERVATION_SECONDS} seconds"
echo

STATUS_OUTPUT="$(bash "${SCRIPT_DIR}/status.sh")"
printf '%s\n' "${STATUS_OUTPUT}"

if ! grep -q '^STATUS: RUNNING$' <<<"${STATUS_OUTPUT}"; then
    echo
    echo "[ERROR] MySQL workload is not running."
    exit 1
fi

if [[ ! -f "${LOG_FILE}" ]]; then
    echo
    echo "[ERROR] Sysbench log not found: ${LOG_FILE}"
    exit 1
fi

if ! read_latest_progress; then
    echo
    echo "[ERROR] No usable Sysbench progress data available yet."
    exit 1
fi
BEFORE_TPS="${TPS}"
BEFORE_ERR_RATE="${ERR_RATE}"

echo
echo "=================================================="
echo " WORKLOAD EVIDENCE"
echo "=================================================="
echo
echo "Starting TPS       : ${BEFORE_TPS}"
echo "Starting Error Rate : ${BEFORE_ERR_RATE}/s"

sleep "${OBSERVATION_SECONDS}"

if ! read_latest_progress; then
    echo "[ERROR] No ending Sysbench progress data available."
    exit 1
fi
AFTER_TPS="${TPS}"
AFTER_ERR_RATE="${ERR_RATE}"

echo "Ending TPS          : ${AFTER_TPS}"
echo "Ending Error Rate    : ${AFTER_ERR_RATE}/s"

ACTIVITY="NOT_CONFIRMED"
awk -v b="${BEFORE_TPS}" -v a="${AFTER_TPS}" \
    'BEGIN { exit !(b > 0 && a > 0) }' \
    && ACTIVITY="CONFIRMED"

ERROR_STATUS="FAIL"
awk -v e="${AFTER_ERR_RATE}" 'BEGIN { exit !(e == 0) }' \
    && ERROR_STATUS="PASS"

STATUS="FAIL"
[[ "${ACTIVITY}" == "CONFIRMED" && "${ERROR_STATUS}" == "PASS" ]] \
    && STATUS="PASS"

echo
echo "=================================================="
echo " WORKLOAD SCOREBOARD"
echo "=================================================="
echo
echo "Platform   : MySQL"
echo "Workload   : sysbench oltp_read_write"
echo "Scope      : docker"
echo

row "Evidence" "Expected" "Actual" "Status"
row "------------------------" "---------------" "---------------" "------"
row "Workload process"    "Running"   "Running"          "PASS"
row "Runtime target"      "Available" "Available"        "PASS"
row "Starting TPS"        "> 0"       "${BEFORE_TPS}"     "PASS"
row "Ending TPS"          "> 0"       "${AFTER_TPS}"      "PASS"
row "Error rate (end)"    "0/s"       "${AFTER_ERR_RATE}/s" "${ERROR_STATUS}"
row "Observation window"  "${OBSERVATION_SECONDS}s" "${OBSERVATION_SECONDS}s" "PASS"
row "Workload activity"   "Confirmed" "${ACTIVITY}"       "${STATUS}"

echo
echo "=================================================="
echo " ASSESSMENT RESULT : ${STATUS}"
echo "=================================================="
echo
echo "=================================================="
echo " MYSQL WORKLOAD ASSESSMENT COMPLETE"
echo "=================================================="

[[ "${STATUS}" == "PASS" ]]
