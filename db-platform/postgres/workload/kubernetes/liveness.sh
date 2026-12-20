#!/usr/bin/env bash
# dbplat-workload-live: one rule for "is the PostgreSQL workload really working"
# (sourced by status.sh). pgbench runs with -P 5 and appends a progress line
# ("progress: 10.0 s, 812.3 tps, lat 4.9 ms stddev 2.1, 0 failed") every 5 s.
#   postgres_workload_liveness <log file>  -> prints live | degraded | starting | stalled
#   live     : last progress line shows tps > 0 and the log moved in the last 30 s
#   degraded : it did, but under 1 tps or failed >= 10% (platform/lib/workload_health.sh)
#   starting : no progress line yet and the log moved in the last 120 s
#   stalled  : pgbench is up but did no transactions recently (e.g. full disk)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"
postgres_workload_liveness() {
    local log="$1" now mt age last tps failed
    [[ -f "${log}" ]] || { echo starting; return; }
    now="$(date +%s)"
    mt="$(date -r "${log}" +%s 2>/dev/null || echo 0)"
    age=$(( now - mt ))
    last="$(grep -E '^progress: ' "${log}" 2>/dev/null | tail -1 || true)"
    tps="$(printf '%s' "${last}" | sed -nE 's/.*, ([0-9.]+) tps.*/\1/p')"
    failed="$(printf '%s' "${last}" | sed -nE 's/.*, ([0-9]+) failed.*/\1/p')"
    if [[ -n "${tps}" ]] && (( age <= 30 )) && awk -v t="${tps}" 'BEGIN { exit !(t > 0) }'; then
        # dbplat-workload-degraded: "N failed" is per 5 s progress interval
        workload_health "${tps}" "$(awk -v f="${failed:-0}" 'BEGIN { printf "%.2f", f / 5 }')"
    elif [[ -z "${last}" ]] && (( age <= 120 )); then
        echo starting
    else
        echo stalled
    fi
}
