#!/usr/bin/env bash
###############################################################################
# platform/lib/prune_test_backups.sh  (dbplat-prune-test-backups)
# Part of the clean start: removes backups that earlier PITR assessments made,
# keeping only the newest successful one, for one database (Kubernetes scopes).
#   MySQL   pxc-backup   pitr-demo-*  (+ finished pxc-restore pitr-demo-restore-*)
#   MongoDB psmdb-backup pitr-demo-*  (+ finished psmdb-restore)
#   PostgreSQL backups.postgresql.cnpg.io pitr-demo-*
# MySQL / MongoDB: the operator removes a backup's files from MinIO / S3 / GCS /
# Azure only when the backup carries percona.com/delete-backup -- added before
# the delete. PostgreSQL: deleting the record never removes files; CloudNativePG
# removes them itself by the cluster's retentionPolicy (10 days).
# Never touches: a backup still in progress, anything not named pitr-demo-*,
# the newest successful test backup. Never waits.
#   prune_test_backups.sh <mysql|mongodb|postgres>     (sybase: nothing to do)
###############################################################################
set -uo pipefail
DB="${1:-}"
case "${DB}" in
    mysql)    NS="${MYSQL_NAMESPACE:-mysql}";      B=pxc-backup;   R=pxc-restore;   FIN=1 ;;
    mongodb)  NS="${MONGODB_NAMESPACE:-mongodb}";  B=psmdb-backup; R=psmdb-restore; FIN=1 ;;
    postgres) NS="${POSTGRES_NAMESPACE:-postgres}"; B=backups.postgresql.cnpg.io; R=""; FIN=0 ;;
    sybase)   echo "  sybase: no Kubernetes test backups"; exit 0 ;;
    *) echo "Usage: $0 mysql|mongodb|postgres"; exit 2 ;;
esac
x() { echo "  \$ $*"; "$@" 2>&1 | sed 's/^/    /'; return "${PIPESTATUS[0]}"; }

J="$(kubectl get "${B}" -n "${NS}" -o json 2>/dev/null)" || { echo "  ${DB}: backups cannot be listed -- skipped (nothing deleted on a guess)"; exit 0; }
# name<TAB>state<TAB>created, oldest first; state normalised to done / failed / busy
LIST="$(printf '%s' "${J}" | python3 -c '
import json, sys
items = json.load(sys.stdin).get("items", [])
for i in sorted(items, key=lambda i: i["metadata"].get("creationTimestamp", "")):
    n = i["metadata"]["name"]
    if not n.startswith("pitr-demo-"): continue
    s = ((i.get("status") or {}).get("state") or (i.get("status") or {}).get("phase") or "").lower()
    st = "done" if s in ("succeeded", "ready", "completed") else "failed" if s in ("failed", "error") else "busy"
    print(n, st, i["metadata"].get("creationTimestamp", ""), sep="\t")')"
KEEP="$(printf '%s\n' "${LIST}" | awk -F'\t' '$2=="done"{k=$1} END{print k}')"
n=0
while IFS=$'\t' read -r name st created; do
    [[ -n "${name}" ]] || continue
    if [[ "${name}" == "${KEEP}" ]]; then echo "  ${DB}: keep newest test backup ${name} (${created})"; continue; fi
    if [[ "${st}" == busy ]]; then echo "  ${DB}: keep ${name} -- still in progress"; continue; fi
    echo "  ${DB}: remove old test backup ${name} (${st}, ${created})"
    if [[ "${FIN}" == 1 ]]; then
        x kubectl patch "${B}" "${name}" -n "${NS}" --type=merge -p '{"metadata":{"finalizers":["percona.com/delete-backup"]}}'
    fi
    x kubectl delete "${B}" "${name}" -n "${NS}" --ignore-not-found=true --wait=false
    n=$((n + 1))
done <<< "${LIST}"
[[ "${n}" == 0 && -z "${LIST}" ]] && echo "  ${DB}: no test backups"
[[ "${FIN}" == 0 && "${n}" -gt 0 ]] && echo "  ${DB}: files are removed by CloudNativePG's retention (10 days), not by this"

if [[ -n "${R}" ]]; then
    RJ="$(kubectl get "${R}" -n "${NS}" -o json 2>/dev/null || true)"
    for rn in $(printf '%s' "${RJ:-{\}}" | python3 -c '
import json, sys
try: items = json.load(sys.stdin).get("items", [])
except Exception: items = []
for i in items:
    n = i["metadata"]["name"]; s = ((i.get("status") or {}).get("state") or "").lower()
    if n.startswith("pitr-demo-restore-") and s in ("succeeded", "ready", "failed", "error"): print(n)'); do
        echo "  ${DB}: remove finished test restore record ${rn} (holds no data)"
        x kubectl delete "${R}" "${rn}" -n "${NS}" --ignore-not-found=true --wait=false
    done
fi
exit 0
