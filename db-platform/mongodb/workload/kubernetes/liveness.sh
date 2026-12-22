#!/usr/bin/env bash
###############################################################################
# SCRIPT: db-platform/mongodb/workload/kubernetes/liveness.sh
# PURPOSE: Classify MongoDB YCSB workload progress from recent pod logs.
#
# WHERE USED:
#   Sourced by the MongoDB workload status script.
#
# FUNCTION:
#   mongodb_workload_liveness <context> <namespace> <pod>
#
# OUTPUT:
#   One state: live | degraded | starting | stalled
#
# RULES:
#   - live/degraded: a recent YCSB report has positive current ops/sec.
#     The shared classifier applies throughput/error thresholds.
#   - starting: recognised YCSB preparation or dataset-loading messages exist.
#   - stalled: no recent workload report or recognised startup activity exists.
#
# DEPENDENCIES:
#   kubectl, grep, sed, awk and platform/lib/workload_health.sh.
#
# SAFETY:
#   Read-only Kubernetes log inspection. No workload lifecycle actions occur.
###############################################################################

# Stage 1: Load the shared workload classification rules.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"

mongodb_workload_liveness() {
    local context="$1"
    local namespace="$2"
    local pod="$3"
    local latest_report
    local operations_per_second
    local failed_operations

    # Stage 2: YCSB emits progress reports at ten-second intervals. Use the
    # latest report from the last minute.
    latest_report="$(
        kubectl --context "${context}" logs "${pod}" -n "${namespace}" --since=60s 2>/dev/null |
            grep -E '[0-9.]+ current ops/sec' |
            tail -1 || true
    )"
    operations_per_second="$(
        printf '%s' "${latest_report}" |
            sed -nE 's/.* ([0-9.]+) current ops\/sec.*/\1/p'
    )"

    # Stage 3: Convert YCSB's ten-second failed-operation counters to a
    # per-second rate, then use the common classification rule.
    if [[ -n "${operations_per_second}" ]] &&
        awk -v rate="${operations_per_second}" 'BEGIN { exit !(rate > 0) }'; then
        failed_operations="$(
            printf '%s' "${latest_report}" |
                grep -oE '[A-Z]+-FAILED: Count=[0-9]+' |
                sed -E 's/.*=//' |
                awk '{ total += $1 } END { printf "%.2f", total / 10 }'
        )"
        workload_health "${operations_per_second}" "${failed_operations}"
    # No throughput report yet: check for known YCSB initialization messages.
    elif kubectl --context "${context}" logs "${pod}" -n "${namespace}" --since=120s 2>/dev/null |
        grep -qE '\[INFO\]|\[STEP\]|\[OK\] YCSB dataset loaded|Loading workload|Starting test'; then
        echo starting
    else
        echo stalled
    fi
}
