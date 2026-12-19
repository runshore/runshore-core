#!/usr/bin/env bash
###############################################################################
# tools/check_failover_watch.sh -- READ-ONLY live view for recording failover
#
# Shows, refreshed every few seconds, the pods of one database and which pod
# is primary, so a screen recording captures the pod failing and the new
# primary taking over while you press FAILOVER or REPLICATION in RunShore.
#
#   PostgreSQL  CNPG cluster PRIMARY column + pods with their role label
#   MySQL       PXC cluster status + pods (multi-primary: no promotion; the
#               deleted member is recreated and rejoins)
#   MongoDB     PSMDB cluster status + pods (the new PRIMARY is named in the
#               RunShore failover log; reading it here would need a login)
#
# Only "kubectl get" is used. Nothing is changed, no secret is read.
#
# Usage:
#   bash tools/check_failover_watch.sh <postgres|mysql|mongodb> [kubernetes|aws|azure|gcp] [seconds]
#   bash tools/check_failover_watch.sh postgres aws --once    # one snapshot
# Ctrl-C stops it; the last snapshot is copied to the clipboard.
###############################################################################
set -uo pipefail

ONCE=0; ARGS=()
for a in "$@"; do if [[ "$a" == "--once" ]]; then ONCE=1; else ARGS+=("$a"); fi; done
DB="${ARGS[0]:-}"; SCOPE="${ARGS[1]:-kubernetes}"; EVERY="${ARGS[2]:-2}"
[[ "${EVERY}" =~ ^[0-9]+$ ]] || EVERY=2

case "${DB}" in
    postgres|postgresql) DB=postgres; NS="${POSTGRES_NAMESPACE_WATCH:-postgres}"; CL="${POSTGRES_CLUSTER_NAME:-platform-postgres}" ;;
    mysql)               NS="${MYSQL_NAMESPACE:-mysql}";       CL="${PXC_NAME:-pxc-db}" ;;
    mongodb|mongo)       DB=mongodb; NS="${MONGODB_NAMESPACE:-mongodb}"; CL="${PSMDB_CLUSTER_NAME:-mongodb-psmdb-db}" ;;
    *) echo "Usage: bash tools/check_failover_watch.sh <postgres|mysql|mongodb> [kubernetes|aws|azure|gcp] [seconds] [--once]"; exit 2 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${RUNSHORE_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"
SCOPES="${ROOT}/shared/config/scopes.json"
command -v kubectl >/dev/null 2>&1 || { echo "[FAIL] kubectl not found"; exit 1; }
[[ -f "${SCOPES}" ]] || { echo "[FAIL] ${SCOPES} not found"; exit 1; }

# Scope -> kubectl context, read from shared/config/scopes.json (read-only;
# resolve_scope.sh is not sourced because it writes state.env).
WANT="$(python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]) or {}; print(v.get("kube_context") or "")' "${SCOPES}" "${SCOPE}")"
[[ -n "${WANT}" ]] || { echo "[FAIL] scope '${SCOPE}' has no kube_context in scopes.json"; exit 1; }
echo "+ kubectl config get-contexts -o name"
CTX=""
while IFS= read -r c; do
    if [[ "$c" == "${WANT}" || "$c" == */"${WANT}" || ( "$c" == gke_* && "$c" == *_"${WANT}" ) ]]; then CTX="$c"; break; fi
done < <(kubectl config get-contexts -o name 2>/dev/null)
[[ -n "${CTX}" ]] || { echo "[FAIL] no kubectl context for cluster '${WANT}' (scope ${SCOPE}) on this machine"; exit 1; }
echo "[OK]   scope ${SCOPE} -> context ${CTX}"

K=(kubectl --context "${CTX}" --request-timeout=8s)
LAST=""

show() {   # print the command, then run it
    echo "+ kubectl get $*"
    "${K[@]}" get "$@" 2>&1
    echo
}

snapshot() {
    echo "RunShore failover watch · ${DB} · ${SCOPE} · $(date '+%H:%M:%S')   (read-only, Ctrl-C to stop)"
    echo "------------------------------------------------------------------------------"
    case "${DB}" in
        postgres)
            show cluster.postgresql.cnpg.io "${CL}" -n "${NS}"
            show pods -n "${NS}" -l "cnpg.io/cluster=${CL}" -L role ;;
        mysql)
            show pxc "${CL}" -n "${NS}"
            show pods -n "${NS}" ;;
        mongodb)
            show psmdb "${CL}" -n "${NS}"
            show pods -n "${NS}"
            echo "New PRIMARY: see the RunShore failover log (\"New PRIMARY elected\")." ;;
    esac
}

copy_last() {
    if [[ -n "${LAST}" ]] && command -v pbcopy >/dev/null 2>&1; then
        printf '%s\n' "${LAST}" | pbcopy && echo "[OK]   last snapshot copied to the clipboard"
    fi
}
trap 'echo; copy_last; exit 0' INT TERM

while :; do
    LAST="$(snapshot)"
    [[ "${ONCE}" == 1 ]] || { [[ -t 1 ]] && clear; }
    printf '%s\n' "${LAST}"
    if [[ "${ONCE}" == 1 ]]; then copy_last; exit 0; fi
    sleep "${EVERY}"
done
