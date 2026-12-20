#!/usr/bin/env bash
# dbplat-workload-live: one rule for "is the MongoDB workload really working"
# (sourced by status.sh). YCSB runs with -s and logs every 10 s:
#   "... 20 sec: 9500 operations; 480.2 current ops/sec; ... [READ-FAILED: Count=3, ...]"
#   mongodb_workload_liveness <context> <namespace> <pod> -> live | degraded | starting | stalled
#   live     : YCSB reported ops/sec > 0 in the last 60 s
#   degraded : it did, but under 1 op/s or failures >= 10% (platform/lib/workload_health.sh)
#   starting : just started / loading its dataset (last 120 s)
#   stalled  : pod is up but no operations in the last 60 s
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"
mongodb_workload_liveness() {
    local ctx="$1" ns="$2" pod="$3" last ops failed
    last="$(kubectl --context "${ctx}" logs "${pod}" -n "${ns}" --since=60s 2>/dev/null |
            grep -E '[0-9.]+ current ops/sec' | tail -1 || true)"
    ops="$(printf '%s' "${last}" | sed -nE 's/.* ([0-9.]+) current ops\/sec.*/\1/p')"
    if [[ -n "${ops}" ]] && awk -v o="${ops}" 'BEGIN { exit !(o > 0) }'; then
        # dbplat-workload-degraded: *-FAILED counts are per 10 s status interval
        failed="$(printf '%s' "${last}" | grep -oE '[A-Z]+-FAILED: Count=[0-9]+' | sed -E 's/.*=//' | awk '{ s += $1 } END { printf "%.2f", s / 10 }')"
        workload_health "${ops}" "${failed}"
    elif kubectl --context "${ctx}" logs "${pod}" -n "${ns}" --since=120s 2>/dev/null |
         grep -qE '\[INFO\]|\[STEP\]|\[OK\] YCSB dataset loaded|Loading workload|Starting test'; then
        echo starting
    else
        echo stalled
    fi
}
