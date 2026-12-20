#!/usr/bin/env bash

set -Eeuo pipefail

WIDTH=58

line() {
    printf '%*s\n' "${WIDTH}" '' | tr ' ' '='
}

section() {
    echo
    line
    printf " %s\n" "$1"
    line
}

info() {
    printf " %-24s : %s\n" "$1" "$2"
}

success() {
    printf " ✓ %s\n" "$1"
}

failure() {
    printf " ✗ %s\n" "$1"
}

phase_start() {
    local phase="$1"

    echo
    printf "[%s] %s\n" "$(date '+%H:%M:%S')" "${phase}"
}

phase_complete() {
    success "$1"
}

phase_failed() {
    failure "$1"
    exit 1
}

show_orders() {

    local title="$1"

    shift

    echo
    echo "${title}"
    echo "----------------------------------------"

    for item in "$@"
    do
        echo "${item}"
    done
}

show_scoreboard() {

    echo
    section "RECOVERY SCOREBOARD"

    while read -r line
    do
        echo "${line}"
    done
}

assessment_complete() {

    local duration="$1"

    echo
    section "ASSESSMENT COMPLETE"

    info "Duration" "${duration}"
}

