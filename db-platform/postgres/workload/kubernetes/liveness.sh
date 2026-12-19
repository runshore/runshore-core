#!/usr/bin/env bash
###############################################################################
# SCRIPT: db-platform/postgres/workload/kubernetes/liveness.sh
# PURPOSE: Classify PostgreSQL pgbench workload progress from its local log.
#
# WHERE USED:
#   Sourced by the PostgreSQL workload status script.
#
# FUNCTION:
#   postgres_workload_liveness <log_file>
#
# OUTPUT:
#   One state: live | degraded | starting | stalled
#
# RULES:
#   - live/degraded: the latest pgbench progress report is no more than 30 s
#     old and reports positive TPS. The shared classifier applies thresholds.
#   - starting: no progress report exists and the log is no more than 120 s old.
#   - stalled: progress is stale, throughput is zero, or the log is missing
#     after the initial startup window.
#
# DEPENDENCIES:
#   date, grep, sed, tail, awk and platform/lib/workload_health.sh.
#
# SAFETY:
#   Reads a local log only. It does not start or stop pgbench or PostgreSQL.
###############################################################################

# Stage 1: Load the shared workload classification rules.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/platform/lib/workload_health.sh"

postgres_workload_liveness() {
    local log_file="$1"
    local current_time
    local modification_time
    local age_seconds
    local latest_report
    local transactions_per_second
    local failed_transactions

    # Stage 2: A missing log is treated as a workload that has not started
    # producing output yet, matching the existing caller contract.
    [[ -f "${log_file}" ]] || {
        echo starting
        return
    }

    current_time="$(date +%s)"
    modification_time="$(date -r "${log_file}" +%s 2>/dev/null || echo 0)"
    age_seconds=$(( current_time - modification_time ))

    # Stage 3: Extract the most recent pgbench progress line.
    latest_report="$(
        grep -E '^progress: ' "${log_file}" 2>/dev/null |
            tail -1 || true
    )"
    transactions_per_second="$(
        printf '%s' "${latest_report}" |
            sed -nE 's/.*, ([0-9.]+) tps.*/\1/p'
    )"
    failed_transactions="$(
        printf '%s' "${latest_report}" |
            sed -nE 's/.*, ([0-9]+) failed.*/\1/p'
    )"

    # Stage 4: pgbench reports failures per five-second progress interval.
    # Convert that interval count to errors per second before classification.
    if [[ -n "${transactions_per_second}" ]] &&
        (( age_seconds <= 30 )) &&
        awk -v rate="${transactions_per_second}" 'BEGIN { exit !(rate > 0) }'; then
        workload_health \
            "${transactions_per_second}" \
            "$(awk -v failed="${failed_transactions:-0}" \
                'BEGIN { printf "%.2f", failed / 5 }')"
    # No progress line during the startup window means pgbench may still be
    # preparing. Once that window expires, the workload is considered stalled.
    elif [[ -z "${latest_report}" ]] && (( age_seconds <= 120 )); then
        echo starting
    else
        echo stalled
    fi
}
