#!/usr/bin/env bash
###############################################################################
# platform/lib/workload_health.sh  (dbplat-workload-degraded)
# One rule, every database, for "is the workload doing real work or barely
# limping along". Sourced by each database's workload liveness.sh once the
# workload has reported throughput:
#   workload_health <ops_per_sec> [errors_per_sec]  -> prints live | degraded,
#   then a 2nd line "ops/sec X, errors/sec Y" (callers use line 1; status.sh shows line 2)
#   degraded : fewer than WORKLOAD_MIN_OPS (1) operations/sec, or errors are at
#              least WORKLOAD_MAX_ERROR_PCT (10) % of operations
# Seen live: MySQL at 0.16 tps with "Lost connection" errors showed RUNNING.
###############################################################################
WORKLOAD_MIN_OPS="${WORKLOAD_MIN_OPS:-1}"
WORKLOAD_MAX_ERROR_PCT="${WORKLOAD_MAX_ERROR_PCT:-10}"
workload_health() {
    local ops="${1:-0}" err="${2:-0}"
    [[ "${ops}" =~ ^[0-9.]+$ ]] || ops=0
    [[ "${err}" =~ ^[0-9.]+$ ]] || err=0
    awk -v o="${ops}" -v e="${err}" -v m="${WORKLOAD_MIN_OPS}" -v p="${WORKLOAD_MAX_ERROR_PCT}" \
        'BEGIN { if (o < m || (e > 0 && e * 100 >= p * o)) print "degraded"; else print "live";
               printf "ops/sec %s, errors/sec %s\n", o, e }'
}

# dbplat-workload-docker: shared parser (Docker logs and the Sybase Kubernetes runner)
# workload_text_rates <db> <text> -> "ops errors_per_sec" from the latest report(s), or nothing
workload_text_rates() {
    local db="$1" text="$2" last
    case "${db}" in
        mysql)
            last="$(printf '%s\n' "${text}" | grep -E 'tps: [0-9.]+' | tail -1)"
            [[ -n "${last}" ]] || return 0
            printf '%s %s\n' "$(sed -nE 's/.*tps: ([0-9.]+).*/\1/p' <<< "${last}")" \
                             "$(sed -nE 's/.*err\/s: ([0-9.]+).*/\1/p' <<< "${last}")" ;;
        postgres)
            last="$(printf '%s\n' "${text}" | grep -E '^progress: ' | tail -1)"
            [[ -n "${last}" ]] || return 0
            printf '%s %s\n' "$(sed -nE 's/.*, ([0-9.]+) tps.*/\1/p' <<< "${last}")" \
                             "$(awk -v f="$(sed -nE 's/.*, ([0-9]+) failed.*/\1/p' <<< "${last}")" 'BEGIN { printf "%.2f", (f + 0) / 5 }')" ;;
        mongodb)
            last="$(printf '%s\n' "${text}" | grep -E '[0-9.]+ current ops/sec' | tail -1)"
            [[ -n "${last}" ]] || return 0
            printf '%s %s\n' "$(sed -nE 's/.* ([0-9.]+) current ops\/sec.*/\1/p' <<< "${last}")" \
                             "$(grep -oE '[A-Z]+-FAILED: Count=[0-9]+' <<< "${last}" | sed -E 's/.*=//' | awk '{ s += $1 } END { printf "%.2f", s / 10 }')" ;;
        sybase)
            # rates between the last two batches; a failed batch is 100 rows that did not go in
            printf '%s\n' "${text}" | grep SYBASE_PROGRESS | tail -2 | awk '
                { for (i = 1; i <= NF; i++) { split($i, kv, "="); v[NR, kv[1]] = kv[2] } }
                END {
                    if (NR < 2) exit
                    d = v[2, "elapsed"] - v[1, "elapsed"]
                    ops = (d > 0) ? (v[2, "operations"] - v[1, "operations"]) / d : 0
                    err = (d > 0) ? (v[2, "failed"] - v[1, "failed"]) * 100 / d : 0
                    if (ops < 0) ops = 0; if (err < 0) err = 0
                    printf "%.2f %.2f\n", ops, err
                }' ;;
    esac
}
