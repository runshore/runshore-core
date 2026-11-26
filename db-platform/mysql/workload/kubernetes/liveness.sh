#!/usr/bin/env bash
# dbplat-mysql-workload-live: one rule for "is the MySQL workload really working"
# (sourced by start.sh and status.sh; uses their kubectl_scoped).
#   mysql_workload_liveness <namespace> <pod>  -> prints live | degraded | starting | stalled
#   live     : sysbench reported transactions (tps > 0) in the last 60 s
#   degraded : it did, but under 1 tps or errors >= 10% (platform/lib/workload_health.sh)
#   starting : preparing its tables / just started (last 120 s)
#   stalled  : pod is up but no transactions in the last 60 s
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"
mysql_workload_liveness() {
    local ns="$1" pod="$2" last tps err
    # dbplat-workload-truth: a crash-looping pod or a FATAL error is never "starting"
    # (sysbench prints "Cleaning up" on every crash-restart)
    if [[ -n "$(kubectl_scoped get pod "${pod}" -n "${ns}" -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' 2>/dev/null)" ]] ||
       kubectl_scoped logs "${pod}" -n "${ns}" --since=120s 2>/dev/null | grep -q 'FATAL'; then
        echo stalled
        return 0
    fi
    last="$(kubectl_scoped logs "${pod}" -n "${ns}" --since=60s 2>/dev/null | grep -E 'tps: [0-9.]+' | tail -1 || true)"
    tps="$(printf '%s' "${last}" | sed -nE 's/.*tps: ([0-9.]+).*/\1/p')"
    err="$(printf '%s' "${last}" | sed -nE 's/.*err\/s: ([0-9.]+).*/\1/p')"
    if [[ -n "${tps}" ]] && awk -v t="${tps}" 'BEGIN { exit !(t > 0) }'; then
        MYSQL_WORKLOAD_LAST="${last}"
        workload_health "${tps}" "${err}"   # dbplat-workload-degraded
    elif kubectl_scoped logs "${pod}" -n "${ns}" --since=120s 2>/dev/null |
         grep -qE 'Cleaning up|Dropping table|Preparing|Creating table|Inserting|Threads started'; then
        echo starting
    else
        echo stalled
    fi
}
