#!/usr/bin/env bash
###############################################################################
# SCRIPT: platform/lib/workload_log_health.sh
# PURPOSE: Classify database workloads from their local progress log files.
#
# WHERE USED:
#   Docker-scope local workloads. This helper reads a log already written by
#   the workload process; it does not start, stop or inspect containers.
#
# PREREQUISITES:
#   bash, date, stat, tail, and the parsing utilities used by workload_health.sh.
#
# HOW TO USE:
#   Source this file, then call:
#     workload_log_health <database> <log_file>
#       Prints live | degraded | starting | stalled, followed where available
#       by the same "ops/sec X, errors/sec Y" detail line as workload_health.
#
#     workload_log_status <database> <log_file>
#       Prints the operator-facing STATUS line and any warning.
#
# CLASSIFICATION:
#   - starting: no recognised progress yet and the log is no more than 120 s old,
#     or the log does not exist.
#   - stalled: the log is older than 60 s, or the latest report shows no work.
#   - live/degraded: delegated to workload_health.sh using the shared thresholds.
#
# COMPATIBILITY CONTRACT:
#   Preserve function names, arguments, state strings, output lines, freshness
#   windows and warning text because UI and operational callers consume them.
#
# SAFETY:
#   Read-only local file inspection. No workload lifecycle or infrastructure
#   operation is performed.
###############################################################################

# Stage 1: Load the common rate classifier and progress-report parsers.
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/workload_health.sh"

# Stage 2: Classify the latest progress information in a workload log.
workload_log_health() {
    local database="$1"
    local log_file="$2"
    local current_time
    local modification_time
    local age_seconds
    local rates
    local operations
    local errors

    # A workload may not have created its log yet. Preserve the existing
    # operator-facing interpretation: no log means it is still starting.
    [[ -f "${log_file}" ]] || {
        echo starting
        return 0
    }

    # macOS and Linux expose file modification time differently. Keep the
    # existing portable date/stat fallback sequence.
    current_time="$(date +%s)"
    modification_time="$(
        date -r "${log_file}" +%s 2>/dev/null ||
            stat -c %Y "${log_file}" 2>/dev/null ||
            echo 0
    )"
    age_seconds=$(( current_time - modification_time ))

    # Only the latest 400 log lines are needed for the latest progress report.
    rates="$(workload_text_rates "${database}" "$(tail -n 400 "${log_file}" 2>/dev/null)")"

    if [[ -z "${rates}" ]]; then
        if (( age_seconds <= 120 )); then
            echo starting
        else
            echo stalled
        fi
        return 0
    fi

    read -r operations errors <<< "${rates}"

    # A stale log or a zero-throughput report is stalled regardless of the
    # error percentage. Otherwise apply the shared live/degraded rule.
    if (( age_seconds > 60 )) ||
        ! awk -v rate="${operations:-0}" 'BEGIN { exit !(rate > 0) }'; then
        echo stalled
        echo "ops/sec ${operations:-0}, errors/sec ${errors:-0}"
        return 0
    fi

    workload_health "${operations}" "${errors}"
}

# Stage 3: Translate the machine-readable state into operator-facing wording.
workload_log_status() {
    local health_output
    local state
    local detail

    health_output="$(workload_log_health "$1" "$2")"
    state="$(sed -n 1p <<< "${health_output}")"
    detail="$(sed -n 2p <<< "${health_output}")"

    case "${state}" in
        live)
            echo "STATUS: RUNNING"
            ;;
        starting)
            echo "STATUS: STARTING"
            ;;
        degraded)
            echo "STATUS: DEGRADED"
            echo "[WARN] Workload is running but barely working or mostly failing (${detail:-low throughput}). Usually the database is struggling: check PLATFORM STATUS and the containers."
            ;;
        *)
            echo "STATUS: STALLED"
            echo "[WARN] The workload process is up but did no work recently (log: $2). Press STOP, then START."
            ;;
    esac
}
