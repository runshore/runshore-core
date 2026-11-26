#!/usr/bin/env bash

set -euo pipefail

###############################################################################
# MYSQL WORKLOAD ACTIVITY MONITOR
#
# Purpose:
#   Continuously demonstrate that the MySQL sysbench workload is generating
#   database activity.
#
# Measurement:
#   MySQL SHOW GLOBAL STATUS counters are sampled every 5 seconds.
#
# Display:
#   ORIGINAL  = counter at the beginning of the current 5-second interval
#   LATEST    = counter at the end of the interval
#   PER SECOND = counter increase divided by 5 seconds
#
# The terminal is cleared and redrawn after every sample so the display
# remains in one place instead of scrolling.
###############################################################################

CONTEXT="lima-k8s-admin@lima-k8s"
NAMESPACE="mysql"
MYSQL_POD="pxc-db-pxc-0"
SECRET_NAME="pxc-db-secrets"
INTERVAL=5

###############################################################################
# Read MySQL global status counters.
#
# The Kubernetes Secret supplies the existing PXC root password.
#
# A quoted heredoc is used for the SQL so Bash does not interpret SQL
# characters such as parentheses or quotes.
###############################################################################

get_status() {
    local root_password

    root_password="$(
        kubectl --context "${CONTEXT}" \
            get secret "${SECRET_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.root}' |
        base64 -d
    )"

    kubectl --context "${CONTEXT}" \
        exec -n "${NAMESPACE}" "${MYSQL_POD}" -- \
        mysql \
            -uroot \
            -p"${root_password}" \
            -N \
            -B \
            -e '
                SHOW GLOBAL STATUS
                WHERE Variable_name IN (
                    "Questions",
                    "Com_select",
                    "Com_insert",
                    "Com_update",
                    "Com_delete",
                    "Threads_connected"
                );
            '
}

###############################################################################
# Convert MySQL tab-separated output into shell variables.
###############################################################################

read_status() {
    local output="$1"

    QUESTIONS=0
    COM_SELECT=0
    COM_INSERT=0
    COM_UPDATE=0
    COM_DELETE=0
    THREADS_CONNECTED=0

    while IFS=$'\t' read -r name value; do
        case "${name}" in
            Questions)
                QUESTIONS="${value}"
                ;;
            Com_select)
                COM_SELECT="${value}"
                ;;
            Com_insert)
                COM_INSERT="${value}"
                ;;
            Com_update)
                COM_UPDATE="${value}"
                ;;
            Com_delete)
                COM_DELETE="${value}"
                ;;
            Threads_connected)
                THREADS_CONNECTED="${value}"
                ;;
        esac
    done <<< "${output}"
}

###############################################################################
# Calculate the rate of change over the 5-second interval.
###############################################################################

calculate_rate() {
    local original="$1"
    local latest="$2"

    awk \
        -v original="${original}" \
        -v latest="${latest}" \
        -v interval="${INTERVAL}" \
        'BEGIN {
            printf "%.1f", (latest - original) / interval
        }'
}

###############################################################################
# Redraw the display.
#
# clear prevents the monitor from scrolling the terminal.
###############################################################################

draw_display() {
    clear

    echo "=========================================================================="
    echo "                    MYSQL WORKLOAD ACTIVITY"
    echo "=========================================================================="
    echo
    echo "Context : ${CONTEXT}"
    echo "Pod     : ${MYSQL_POD}"
    echo "Interval: ${INTERVAL} seconds"
    echo
    printf "%-20s %18s %18s %18s\n" \
        "COUNTER" \
        "ORIGINAL" \
        "LATEST" \
        "PER SECOND"

    printf "%-20s %18s %18s %18s\n" \
        "--------------------" \
        "------------------" \
        "------------------" \
        "------------------"

    printf "%-20s %18s %18s %18s\n" \
        "Questions" \
        "${ORIGINAL_QUESTIONS}" \
        "${LATEST_QUESTIONS}" \
        "${QUESTIONS_RATE}"

    printf "%-20s %18s %18s %18s\n" \
        "Com_select" \
        "${ORIGINAL_COM_SELECT}" \
        "${LATEST_COM_SELECT}" \
        "${SELECT_RATE}"

    printf "%-20s %18s %18s %18s\n" \
        "Com_insert" \
        "${ORIGINAL_COM_INSERT}" \
        "${LATEST_COM_INSERT}" \
        "${INSERT_RATE}"

    printf "%-20s %18s %18s %18s\n" \
        "Com_update" \
        "${ORIGINAL_COM_UPDATE}" \
        "${LATEST_COM_UPDATE}" \
        "${UPDATE_RATE}"

    printf "%-20s %18s %18s %18s\n" \
        "Com_delete" \
        "${ORIGINAL_COM_DELETE}" \
        "${LATEST_COM_DELETE}" \
        "${DELETE_RATE}"

    printf "%-20s %18s %18s %18s\n" \
        "Threads_connected" \
        "${ORIGINAL_THREADS_CONNECTED}" \
        "${LATEST_THREADS_CONNECTED}" \
        "—"

    echo
    echo "Positive PER SECOND values indicate continuing database activity."
    echo
    echo "Press Ctrl-C to stop."
}

###############################################################################
# Initial sample.
###############################################################################

echo "[INFO] Reading initial MySQL counters..."

INITIAL_OUTPUT="$(get_status)"
read_status "${INITIAL_OUTPUT}"

ORIGINAL_QUESTIONS="${QUESTIONS}"
ORIGINAL_COM_SELECT="${COM_SELECT}"
ORIGINAL_COM_INSERT="${COM_INSERT}"
ORIGINAL_COM_UPDATE="${COM_UPDATE}"
ORIGINAL_COM_DELETE="${COM_DELETE}"
ORIGINAL_THREADS_CONNECTED="${THREADS_CONNECTED}"

###############################################################################
# Continuous five-second polling loop.
###############################################################################

while true; do

    sleep "${INTERVAL}"

    LATEST_OUTPUT="$(get_status)"
    read_status "${LATEST_OUTPUT}"

    LATEST_QUESTIONS="${QUESTIONS}"
    LATEST_COM_SELECT="${COM_SELECT}"
    LATEST_COM_INSERT="${COM_INSERT}"
    LATEST_COM_UPDATE="${COM_UPDATE}"
    LATEST_COM_DELETE="${COM_DELETE}"
    LATEST_THREADS_CONNECTED="${THREADS_CONNECTED}"

    QUESTIONS_RATE="$(
        calculate_rate \
            "${ORIGINAL_QUESTIONS}" \
            "${LATEST_QUESTIONS}"
    )"

    SELECT_RATE="$(
        calculate_rate \
            "${ORIGINAL_COM_SELECT}" \
            "${LATEST_COM_SELECT}"
    )"

    INSERT_RATE="$(
        calculate_rate \
            "${ORIGINAL_COM_INSERT}" \
            "${LATEST_COM_INSERT}"
    )"

    UPDATE_RATE="$(
        calculate_rate \
            "${ORIGINAL_COM_UPDATE}" \
            "${LATEST_COM_UPDATE}"
    )"

    DELETE_RATE="$(
        calculate_rate \
            "${ORIGINAL_COM_DELETE}" \
            "${LATEST_COM_DELETE}"
    )"

    draw_display

    ###########################################################################
    # Move the latest reading into the ORIGINAL column for the next interval.
    #
    # This means PER SECOND always represents activity during the immediately
    # preceding five seconds.
    ###########################################################################

    ORIGINAL_QUESTIONS="${LATEST_QUESTIONS}"
    ORIGINAL_COM_SELECT="${LATEST_COM_SELECT}"
    ORIGINAL_COM_INSERT="${LATEST_COM_INSERT}"
    ORIGINAL_COM_UPDATE="${LATEST_COM_UPDATE}"
    ORIGINAL_COM_DELETE="${LATEST_COM_DELETE}"
    ORIGINAL_THREADS_CONNECTED="${LATEST_THREADS_CONNECTED}"

done
