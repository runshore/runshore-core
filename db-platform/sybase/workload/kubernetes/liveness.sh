#!/usr/bin/env bash
# dbplat-workload-live: one rule for "is the Sybase workload really working"
# (sourced by status.sh). The runner inside the ASE pod inserts 100 rows per
# batch and logs "SYBASE_PROGRESS elapsed=S operations=N ops_sec=X failed=F" after every batch.
#   sybase_workload_liveness <namespace> <container> <pod> -> live | degraded | starting | stalled
#   live     : log moved in the last 30 s and operations went up between the last two lines
#   degraded : they did, but under 1 op/s or failures >= 10% (platform/lib/workload_health.sh)
#   starting : only one progress line so far
#   stalled  : no new line for 30 s (ASE frozen) or batches failing (operations not going up)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"
sybase_workload_liveness() {
    local ns="$1" ctr="$2" pod="$3" out age a b fa fb ea eb ops err
    out="$(kubectl exec -n "${ns}" -c "${ctr}" "${pod}" -- bash -lc \
        'f=/tmp/sybase_workload_runtime.log; echo "AGE $(( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) ))"; grep SYBASE_PROGRESS "$f" 2>/dev/null | tail -2' \
        2>/dev/null || true)"
    field() { printf '%s\n' "${out}" | grep SYBASE_PROGRESS | sed -nE "s/.* $1=([0-9.]+).*/\\1/p" | sed -n "$2p"; }
    age="$(printf '%s\n' "${out}" | sed -nE 's/^AGE (-?[0-9]+)$/\1/p')"
    a="$(field operations 1)"; b="$(field operations 2)"
    if [[ -z "${age}" ]] || (( age > 30 )); then
        echo stalled
    elif [[ -z "${b}" ]]; then
        echo starting
    elif (( b > a )); then
        # dbplat-workload-degraded: failures between the last two batches per second
        # dbplat-sybase-rates: rates between the last two batches (shared parser);
        # a failed batch is 100 rows that did not go in
        read -r ops err <<< "$(workload_text_rates sybase "${out}")"
        workload_health "${ops:-0}" "${err:-0}"
    else
        echo stalled
    fi
}
