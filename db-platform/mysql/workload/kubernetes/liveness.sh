#!/usr/bin/env bash
###############################################################################
# SCRIPT: db-platform/mysql/workload/kubernetes/liveness.sh
# PURPOSE: Decide whether the MySQL Kubernetes workload is live, degraded,
#          starting or stalled, using recent sysbench pod logs.
#
# WHERE USED:
#   Sourced by the MySQL workload start/status scripts. The caller provides
#   kubectl_scoped so requests use the selected Kubernetes context.
#
# FUNCTION:
#   mysql_workload_liveness <namespace> <pod>
#
# OUTPUT:
#   One state: live | degraded | starting | stalled
#
# RULES:
#   - live/degraded: a recent sysbench report contains a positive TPS value;
#     the shared workload_health function applies throughput/error thresholds.
#   - starting: recent preparation activity is present but no TPS report exists.
#   - stalled: the pod reports a waiting state, logs contain FATAL, or no
#     recognised recent progress/preparation is available.
#
# DEPENDENCIES:
#   kubectl_scoped (provided by the caller), grep, sed, tail, awk and the
#   shared platform/lib/workload_health.sh library.
#
# SAFETY:
#   Read-only Kubernetes pod/log inspection. This function does not restart,
#   create, modify or delete workloads.
###############################################################################

# Stage 1: Load the common classifier using a path relative to this script.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"

mysql_workload_liveness() {
    local namespace="$1"
    local pod="$2"
    local latest_report
    local transactions_per_second
    local errors_per_second

    # Stage 2: A waiting container or an explicit fatal log entry is not
    # considered a startup phase. A crash-loop can repeatedly print
    # "Cleaning up", which would otherwise look like normal preparation.
    if [[ -n "$(kubectl_scoped get pod "${pod}" -n "${namespace}" \
            -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null)" ]] ||
        kubectl_scoped logs "${pod}" -n "${namespace}" --since=120s 2>/dev/null |
            grep -q 'FATAL'; then
        echo stalled
        return 0
    fi

    # Stage 3: Read the latest sysbench TPS report from the last minute.
    latest_report="$(
        kubectl_scoped logs "${pod}" -n "${namespace}" --since=60s 2>/dev/null |
            grep -E 'tps: [0-9.]+' |
            tail -1 || true
    )"
    transactions_per_second="$(
        printf '%s' "${latest_report}" |
            sed -nE 's/.*tps: ([0-9.]+).*/\1/p'
    )"
    errors_per_second="$(
        printf '%s' "${latest_report}" |
            sed -nE 's/.*err\/s: ([0-9.]+).*/\1/p'
    )"

    # Stage 4: Delegate a valid throughput report to the shared health rule.
    if [[ -n "${transactions_per_second}" ]] &&
        awk -v rate="${transactions_per_second}" 'BEGIN { exit !(rate > 0) }'; then
        MYSQL_WORKLOAD_LAST="${latest_report}"
        workload_health "${transactions_per_second}" "${errors_per_second}"
    # No throughput report yet: look for known sysbench preparation messages.
    elif kubectl_scoped logs "${pod}" -n "${namespace}" --since=120s 2>/dev/null |
        grep -qE 'Cleaning up|Dropping table|Preparing|Creating table|Inserting|Threads started'; then
        echo starting
    else
        echo stalled
    fi
}
