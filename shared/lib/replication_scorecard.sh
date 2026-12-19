#!/usr/bin/env bash
# Shared, display-only replication scorecard.
#
# Usage:
#   replication_scorecard <platform> <evidence-file-or-empty> \
#       'Check|Primary|Replica|Status' ...
#
# The function prints the scorecard and optionally appends the same output to
# an evidence file. Callers may run it in a subshell with `|| true`; it does
# not decide or change the replication test result.

# Return `present` when a non-empty marker exists in a file; otherwise absent.
rs_present() {
    local file="${1:-}"
    local marker="${2:-}"

    if [[ -n "${marker}" && -f "${file}" ]] && grep -qF -- "${marker}" "${file}"; then
        echo present
    else
        echo absent
    fi
}

replication_scorecard() {
    local platform="$1"
    local output_file="$2"
    local row check primary replica status
    shift 2

    {
        printf '\n==================================================\n'
        printf ' REPLICATION SCORECARD\n'
        printf '==================================================\n\n'
        printf 'Platform : %s\n\n' "${platform}"
        printf '%-30s %-10s %-10s %s\n' 'Check' 'Primary' 'Replica' 'Status'
        printf '%-30s %-10s %-10s %s\n' '-----' '-------' '-------' '------'

        for row in "$@"; do
            IFS='|' read -r check primary replica status <<< "${row}"
            printf '%-30s %-10s %-10s %s\n' \
                "${check}" "${primary:--}" "${replica:--}" "${status:--}"
        done

        printf '\n==================================================\n'
    } | if [[ -n "${output_file}" ]]; then
        tee -a "${output_file}"
    else
        cat
    fi
}
