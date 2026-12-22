#!/usr/bin/env bash
###############################################################################
# SCRIPT: platform/lib/workload_health.sh
# PURPOSE: Shared workload-rate classification and database log parsing.
#
# WHERE USED:
#   - Kubernetes liveness checks for MySQL, PostgreSQL, MongoDB and Sybase.
#   - The shared log-based health check in workload_log_health.sh.
#
# HOW TO USE:
#   Source this file; do not execute it as a standalone health check.
#     source "/path/to/platform/lib/workload_health.sh"
#
#   workload_health <operations_per_second> [errors_per_second]
#     Prints two lines:
#       1. live | degraded
#       2. ops/sec X, errors/sec Y
#
#   workload_text_rates <database> <captured_text>
#     Prints "operations_per_second errors_per_second" for the latest
#     recognised progress report. Prints nothing when no report is recognised.
#
# CLASSIFICATION RULE:
#   - degraded when throughput is below WORKLOAD_MIN_OPS (default: 1), or
#     when errors are at least WORKLOAD_MAX_ERROR_PCT (default: 10%) of work.
#   - live otherwise.
#
# CONFIGURATION:
#   WORKLOAD_MIN_OPS and WORKLOAD_MAX_ERROR_PCT may be set before sourcing.
#
# IMPORTANT COMPATIBILITY CONTRACT:
#   Function names, arguments, environment variable names, output line order,
#   status strings, database parser formats and threshold comparisons are
#   consumed by existing callers. Keep them stable unless a separately tested
#   behaviour change is approved.
#
# SAFETY:
#   This library only classifies supplied measurements and parses supplied
#   text. It does not contact databases, Kubernetes, containers or cloud APIs.
###############################################################################

# Stage 1: Load the shared thresholds, retaining caller-provided overrides.
WORKLOAD_MIN_OPS="${WORKLOAD_MIN_OPS:-1}"
WORKLOAD_MAX_ERROR_PCT="${WORKLOAD_MAX_ERROR_PCT:-10}"

# Stage 2: Classify a pair of measured rates.
workload_health() {
    local ops="${1:-0}"
    local errors="${2:-0}"

    # Treat malformed numeric input as zero, matching the established
    # fail-safe behaviour: invalid throughput cannot be reported as healthy.
    [[ "${ops}" =~ ^[0-9.]+$ ]] || ops=0
    [[ "${errors}" =~ ^[0-9.]+$ ]] || errors=0

    # awk performs decimal comparisons without relying on shell integer maths.
    # Keep the two-line output contract: callers read line 1 as the state,
    # while status displays and diagnostics may use line 2.
    awk \
        -v operations="${ops}" \
        -v error_rate="${errors}" \
        -v minimum_ops="${WORKLOAD_MIN_OPS}" \
        -v maximum_error_percent="${WORKLOAD_MAX_ERROR_PCT}" \
        'BEGIN {
            if (operations < minimum_ops ||
                (error_rate > 0 && error_rate * 100 >= maximum_error_percent * operations)) {
                print "degraded"
            } else {
                print "live"
            }

            printf "ops/sec %s, errors/sec %s\n", operations, error_rate
        }'
}

# Stage 3: Parse the latest recognised progress report for a database.
# The parser deliberately uses each workload generator's existing log format.
# Do not change these patterns without updating the relevant producer and
# regression fixtures together.
workload_text_rates() {
    local database="$1"
    local captured_text="$2"
    local latest_report

    case "${database}" in
        mysql)
            latest_report="$(printf '%s\n' "${captured_text}" | grep -E 'tps: [0-9.]+' | tail -1)"
            [[ -n "${latest_report}" ]] || return 0

            printf '%s %s\n' \
                "$(sed -nE 's/.*tps: ([0-9.]+).*/\1/p' <<< "${latest_report}")" \
                "$(sed -nE 's/.*err\/s: ([0-9.]+).*/\1/p' <<< "${latest_report}")"
            ;;

        postgres)
            latest_report="$(printf '%s\n' "${captured_text}" | grep -E '^progress: ' | tail -1)"
            [[ -n "${latest_report}" ]] || return 0

            printf '%s %s\n' \
                "$(sed -nE 's/.*, ([0-9.]+) tps.*/\1/p' <<< "${latest_report}")" \
                "$(awk -v failed="$(sed -nE 's/.*, ([0-9]+) failed.*/\1/p' <<< "${latest_report}")" \
                    'BEGIN { printf "%.2f", (failed + 0) / 5 }')"
            ;;

        mongodb)
            latest_report="$(printf '%s\n' "${captured_text}" | grep -E '[0-9.]+ current ops/sec' | tail -1)"
            [[ -n "${latest_report}" ]] || return 0

            printf '%s %s\n' \
                "$(sed -nE 's/.* ([0-9.]+) current ops\/sec.*/\1/p' <<< "${latest_report}")" \
                "$(grep -oE '[A-Z]+-FAILED: Count=[0-9]+' <<< "${latest_report}" |
                    sed -E 's/.*=//' |
                    awk '{ total += $1 } END { printf "%.2f", total / 10 }')"
            ;;

        sybase)
            # Sybase emits cumulative counters. Rates must therefore be
            # calculated from the final two progress records, not from the
            # last record's displayed ops_sec field.
            # A failed batch represents 100 rows that did not get inserted.
            printf '%s\n' "${captured_text}" |
                grep SYBASE_PROGRESS |
                tail -2 |
                awk '
                    {
                        for (field = 1; field <= NF; field++) {
                            split($field, key_value, "=")
                            values[NR, key_value[1]] = key_value[2]
                        }
                    }
                    END {
                        if (NR < 2) {
                            exit
                        }

                        elapsed = values[2, "elapsed"] - values[1, "elapsed"]
                        operations = (elapsed > 0) ? (values[2, "operations"] - values[1, "operations"]) / elapsed : 0
                        errors = (elapsed > 0) ? (values[2, "failed"] - values[1, "failed"]) * 100 / elapsed : 0

                        if (operations < 0) operations = 0
                        if (errors < 0) errors = 0

                        printf "%.2f %.2f\n", operations, errors
                    }'
            ;;
    esac
}
