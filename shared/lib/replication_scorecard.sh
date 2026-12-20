#!/usr/bin/env bash
# shared/lib/replication_scorecard.sh -- one REPLICATION SCORECARD layout for
# every database's REPLICATION TEST (same style as the PITR scorecard).
#
#   replication_scorecard <platform> <evidence-file|""> "Check|Primary|Replica|Status" ...
#
# Display only: prints to stdout and appends to the evidence file. Callers run
# it in a subshell with "|| true" -- it can never change the test result.

rs_present() {  # rs_present <file> <marker> -> present|absent
    if [[ -n "${2:-}" && -f "${1:-}" ]] && grep -qF -- "$2" "$1"; then echo present; else echo absent; fi
}

replication_scorecard() {
    local platform="$1" out="$2" row c p r s
    shift 2
    {
        printf '\n==================================================\n'
        printf ' REPLICATION SCORECARD\n'
        printf '==================================================\n\n'
        printf 'Platform : %s\n\n' "${platform}"
        printf '%-30s %-10s %-10s %s\n' "Check" "Primary" "Replica" "Status"
        printf '%-30s %-10s %-10s %s\n' "-----" "-------" "-------" "------"
        for row in "$@"; do
            IFS='|' read -r c p r s <<< "${row}"
            printf '%-30s %-10s %-10s %s\n' "${c}" "${p:--}" "${r:--}" "${s:--}"
        done
        printf '\n==================================================\n'
    } | if [[ -n "${out}" ]]; then tee -a "${out}"; else cat; fi
}
