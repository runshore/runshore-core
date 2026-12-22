#!/usr/bin/env bash
###############################################################################
# SCRIPT: db-platform/sybase/workload/kubernetes/liveness.sh
# PURPOSE: Classify SAP ASE workload progress using the runner's progress log.
#
# WHERE USED:
#   Sourced by the Sybase workload status script.
#
# FUNCTION:
#   sybase_workload_liveness <namespace> <container> <pod>
#
# OUTPUT:
#   One state: live | degraded | starting | stalled
#
# RULES:
#   - live/degraded: the log is fresh and the operation counter increased
#     between the latest two progress records. The shared classifier applies
#     throughput and failure-rate thresholds.
#   - starting: only one progress record is available.
#   - stalled: the log is older than 30 s, cannot be read, or the operation
#     counter did not increase.
#
# DEPENDENCIES:
#   kubectl, bash, grep, sed, stat and platform/lib/workload_health.sh.
#
# SAFETY:
#   Uses kubectl exec only to read the existing progress log inside the pod.
#   It does not modify the pod or database.
###############################################################################

# Stage 1: Load the common classifier and Sybase progress parser.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"

sybase_workload_liveness() {
    local namespace="$1"
    local container="$2"
    local pod="$3"
    local captured_output
    local log_age
    local previous_operations
    local latest_operations
    local operations_per_second
    local errors_per_second

    # Stage 2: Read the log age and latest two cumulative progress records.
    # The command inside the pod is deliberately read-only.
    captured_output="$(
        kubectl exec -n "${namespace}" -c "${container}" "${pod}" -- bash -lc \
            'f=/tmp/sybase_workload_runtime.log; echo "AGE $(( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) ))"; grep SYBASE_PROGRESS "$f" 2>/dev/null | tail -2' \
            2>/dev/null || true
    )"

    # Stage 3: Extract a named field from the first or second progress record.
    # The shared parser below calculates rates from the cumulative counters.
    field() {
        printf '%s\n' "${captured_output}" |
            grep SYBASE_PROGRESS |
            sed -nE "s/.* $1=([0-9.]+).*/\\1/p" |
            sed -n "$2p"
    }

    log_age="$(
        printf '%s\n' "${captured_output}" |
            sed -nE 's/^AGE (-?[0-9]+)$/\1/p'
    )"
    previous_operations="$(field operations 1)"
    latest_operations="$(field operations 2)"

    # Stage 4: Apply freshness and progress checks before classifying the rate.
    if [[ -z "${log_age}" ]] || (( log_age > 30 )); then
        echo stalled
    elif [[ -z "${latest_operations}" ]]; then
        echo starting
    elif (( latest_operations > previous_operations )); then
        read -r operations_per_second errors_per_second \
            <<< "$(workload_text_rates sybase "${captured_output}")"
        workload_health "${operations_per_second:-0}" "${errors_per_second:-0}"
    else
        echo stalled
    fi
}
