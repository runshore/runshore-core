#!/usr/bin/env bash
###############################################################################
# platform/lib/workload_log_health.sh  (dbplat-workload-docker)
# Docker-scope workloads run on this machine and write their progress to a log
# file. Same rule as Kubernetes (platform/lib/workload_health.sh):
#   workload_log_health <db> <log file> -> live | degraded | starting | stalled
#                                          (2nd line: "ops/sec X, errors/sec Y")
#   workload_log_status <db> <log file> -> prints STATUS: RUNNING | DEGRADED |
#                                          STARTING | STALLED (+ a [WARN] line)
# db: mysql (sysbench "tps: / err/s:"), postgres (pgbench "progress: ... N failed"),
#     mongodb (YCSB "current ops/sec" + *-FAILED counts), sybase (SYBASE_PROGRESS)
# stalled : the log has not moved for 60 s, or no work between the last two reports
# starting: no progress line yet and the log moved in the last 120 s
###############################################################################
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/workload_health.sh"

workload_log_health() {
    local db="$1" log="$2" now mt age rates ops err
    [[ -f "${log}" ]] || { echo starting; return 0; }
    now="$(date +%s)"; mt="$(date -r "${log}" +%s 2>/dev/null || stat -c %Y "${log}" 2>/dev/null || echo 0)"
    age=$(( now - mt ))
    rates="$(workload_text_rates "${db}" "$(tail -n 400 "${log}" 2>/dev/null)")"
    if [[ -z "${rates}" ]]; then
        (( age <= 120 )) && echo starting || echo stalled
        return 0
    fi
    read -r ops err <<< "${rates}"
    if (( age > 60 )) || ! awk -v o="${ops:-0}" 'BEGIN { exit !(o > 0) }'; then
        echo stalled; echo "ops/sec ${ops:-0}, errors/sec ${err:-0}"; return 0
    fi
    workload_health "${ops}" "${err}"
}

workload_log_status() {
    local out state detail
    out="$(workload_log_health "$1" "$2")"
    state="$(sed -n 1p <<< "${out}")"; detail="$(sed -n 2p <<< "${out}")"
    case "${state}" in
        live)     echo "STATUS: RUNNING" ;;
        starting) echo "STATUS: STARTING" ;;
        degraded) echo "STATUS: DEGRADED"
                  echo "[WARN] Workload is running but barely working or mostly failing (${detail:-low throughput}). Usually the database is struggling: check PLATFORM STATUS and the containers." ;;
        *)        echo "STATUS: STALLED"
                  echo "[WARN] The workload process is up but did no work recently (log: $2). Press STOP, then START." ;;
    esac
}
