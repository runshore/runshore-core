#!/usr/bin/env bash
###############################################################################
# db-platform/mysql/pitr/kubernetes/trim_pitr_binlogs.sh  (dbplat-pitr-trim)
# Deletes PITR change-log files (binlog_<epoch>_<seq>_<hash>, and their
# -gtid-set companions) stored BEFORE a cut-off time, in the cluster's own PITR
# storage: MinIO / AWS S3 / GCS (S3 API) or Azure Blob. Every scope.
#
# Why: a PITR restore reads every stored change-log file after the oldest one,
# about 30 s each. A cluster that has run for two days with the workload had
# 501 files (13 GB): the restore needed ~4 h although the backup it restored
# from was 4 s old. Only files after the backup being restored are needed.
#
#   trim_pitr_binlogs.sh <cutoff-epoch>      delete files stored before it
#   trim_pitr_binlogs.sh --latest-backup     cut-off = newest Succeeded backup
#                                            start minus 10 min
#   TRIM_DRY_RUN=1 ...                       only count, delete nothing
# Runs in a short-lived pod in the MySQL namespace that reads the backup
# credentials secret itself: no key ever reaches this machine. Never fails the
# caller hard: problems are [WARN] and exit 0 (a restore is only slower).
###############################################################################
set -Eeuo pipefail
NS="${MYSQL_NAMESPACE:-mysql}"; CL="${MYSQL_CLUSTER_NAME:-pxc-db}"
MARGIN="${TRIM_MARGIN_SECONDS:-600}"
S3_IMAGE="${TRIM_S3_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"
AZ_IMAGE="${TRIM_AZ_IMAGE:-mcr.microsoft.com/azure-cli:2.67.0}"
warn() { echo "[WARN] $* -- nothing trimmed (a PITR restore is only slower)"; exit 0; }

ARG="${1:-}"
if [[ "${ARG}" == "--latest-backup" ]]; then
    START="$(kubectl get pxc-backup -n "${NS}" -o json 2>/dev/null | python3 -c '
import json, sys, datetime
try: items = json.load(sys.stdin)["items"]
except Exception: sys.exit(0)
ok = [i for i in items if (i.get("status") or {}).get("state") == "Succeeded"]
if not ok: sys.exit(0)
t = max(i["metadata"]["creationTimestamp"] for i in ok)
print(int(datetime.datetime.strptime(t, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).timestamp()))')"
    [[ -n "${START}" ]] || warn "no Succeeded MySQL backup found"
    CUTOFF=$((START - MARGIN))
elif [[ "${ARG}" =~ ^[0-9]{10}$ ]]; then
    CUTOFF="${ARG}"
else
    echo "Usage: $0 <cutoff-epoch> | --latest-backup"; exit 2
fi
CUT_TXT="$(python3 -c 'import sys,datetime;print(datetime.datetime.fromtimestamp(int(sys.argv[1]),datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S UTC"))' "${CUTOFF}")"

# The cluster's own PITR storage
SPEC="$(kubectl get pxc "${CL}" -n "${NS}" -o json 2>/dev/null)" || warn "MySQL cluster ${CL} not found"
read -r SNAME STYPE BUCKET ENDPOINT REGION SECRET CONTAINER <<< "$(printf '%s' "${SPEC}" | python3 -c '
import json, sys
b = json.load(sys.stdin)["spec"].get("backup", {})
n = (b.get("pitr") or {}).get("storageName", "")
s = (b.get("storages") or {}).get(n, {})
t = s.get("type", "")
x = s.get(t) or {}
print(n or "-", t or "-", x.get("bucket") or "-", x.get("endpointUrl") or "-", x.get("region") or "-",
      x.get("credentialsSecret") or "-", x.get("container") or "-")')"
[[ "${SNAME}" != "-" ]] || warn "PITR has no storage configured"
echo "[INFO] PITR storage ${SNAME} (${STYPE}); trimming change-log files stored before ${CUT_TXT}"

POD="dbplat-pitr-trim-$(date +%s)"
DRY="${TRIM_DRY_RUN:-0}"
run_pod() {   # image, env-json, script
    local ov
    ov="$(python3 -c '
import json, sys
img, env, script, pod = sys.argv[1:5]
print(json.dumps({"apiVersion": "v1", "spec": {"restartPolicy": "Never", "containers": [{
    "name": "trim", "image": img, "command": ["sh", "-c", script], "env": json.loads(env),
    "resources": {"requests": {"cpu": "50m", "memory": "64Mi"}}}]}}))' "$1" "$2" "$3" "${POD}")"
    kubectl run "${POD}" -n "${NS}" --rm -i --quiet --restart=Never --image="$1" \
        --pod-running-timeout=5m --overrides="${ov}" 2>&1
}
senv() { printf '{"name":"%s","valueFrom":{"secretKeyRef":{"name":"%s","key":"%s"}}}' "$1" "${SECRET}" "$2"; }
penv() { printf '{"name":"%s","value":"%s"}' "$1" "$2"; }

case "${STYPE}" in
    s3)
        B="${BUCKET%%/*}"; P=""; [[ "${BUCKET}" == */* ]] && P="${BUCKET#*/}/"
        EP="${ENDPOINT}"
        if [[ "${EP}" == "-" ]]; then EP="https://s3.${REGION/-/us-east-1}.amazonaws.com"; [[ "${REGION}" == "-" ]] && EP="https://s3.amazonaws.com"; fi
        ENV="[$(senv AWS_ACCESS_KEY_ID AWS_ACCESS_KEY_ID),$(senv AWS_SECRET_ACCESS_KEY AWS_SECRET_ACCESS_KEY),$(penv EP "${EP}"),$(penv B "${B}"),$(penv P "${P}"),$(penv CUT "${CUTOFF}"),$(penv DRY "${DRY}")]"
        SCRIPT='export MC_CONFIG_DIR=/tmp/mc
mc alias set s "$EP" "$AWS_ACCESS_KEY_ID" "$AWS_SECRET_ACCESS_KEY" >/dev/null 2>&1 || { echo "ERR cannot log in to $EP"; exit 0; }
mc ls --recursive --json "s/$B/$P" 2>/dev/null > /tmp/ls || true
awk -v cut="$CUT" '"'"'{ if (match($0, /"key": *"[^"]*"/)) { k = substr($0, RSTART, RLENGTH); sub(/^"key": *"/, "", k); sub(/"$/, "", k); n = k; sub(/.*\//, "", n);
   if (match(n, /^binlog_[0-9]+_/)) { e = substr(n, 8, RLENGTH-8) + 0; sz = 0; if (match($0, /"size": *[0-9]+/)) { z = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", z); sz = z + 0 }
     tot++; if (e < cut) { old++; bytes += sz; print k > "/tmp/del" } } } }
   END { printf "COUNT total=%d old=%d bytes=%d\n", tot, old, bytes }'"'"' /tmp/ls
[ "$DRY" = 1 ] && exit 0
[ -s /tmp/del ] || exit 0
sed "s#^#s/$B/$P#" /tmp/del | xargs -n 200 mc rm --force >/dev/null 2>&1 && echo "DELETED $(wc -l < /tmp/del)" || echo "ERR delete failed"'
        OUT="$(run_pod "${S3_IMAGE}" "${ENV}" "${SCRIPT}")" ;;
    azure)
        C="${CONTAINER%%/*}"; P=""; [[ "${CONTAINER}" == */* ]] && P="${CONTAINER#*/}/"
        ENV="[$(senv AZURE_STORAGE_ACCOUNT AZURE_STORAGE_ACCOUNT_NAME),$(senv AZURE_STORAGE_KEY AZURE_STORAGE_ACCOUNT_KEY),$(penv C "${C}"),$(penv P "${P}"),$(penv CUT "${CUTOFF}"),$(penv DRY "${DRY}")]"
        SCRIPT='az storage blob list -c "$C" --prefix "${P}binlog_" --num-results "*" --query "[].[name,properties.contentLength]" -o tsv 2>/dev/null > /tmp/ls || { echo "ERR cannot list container $C"; exit 0; }
awk -v cut="$CUT" '"'"'{ n = $1; sub(/.*\//, "", n); if (match(n, /^binlog_[0-9]+_/)) { e = substr(n, 8, RLENGTH-8) + 0; tot++;
   if (e < cut) { old++; bytes += $2; print $1 > "/tmp/del" } } } END { printf "COUNT total=%d old=%d bytes=%d\n", tot, old, bytes }'"'"' /tmp/ls
[ "$DRY" = 1 ] && exit 0
[ -s /tmp/del ] || exit 0
n=0; while read -r b; do az storage blob delete -c "$C" -n "$b" --only-show-errors >/dev/null 2>&1 && n=$((n+1)); done < /tmp/del; echo "DELETED $n"'
        OUT="$(run_pod "${AZ_IMAGE}" "${ENV}" "${SCRIPT}")" ;;
    *) warn "PITR storage type '${STYPE}' not supported for trimming" ;;
esac

COUNT="$(printf '%s\n' "${OUT}" | grep '^COUNT' | tail -1 || true)"
DEL="$(printf '%s\n' "${OUT}" | sed -n 's/^DELETED //p' | tail -1)"
ERR="$(printf '%s\n' "${OUT}" | grep '^ERR' | tail -1 || true)"
[[ -n "${ERR}" ]] && warn "${ERR#ERR }"
[[ -n "${COUNT}" ]] || { printf '%s\n' "${OUT}" | tail -5 | sed 's/^/    | /'; warn "trim pod gave no answer"; }
TOT="$(sed -n 's/.*total=\([0-9]*\).*/\1/p' <<< "${COUNT}")"; OLD="$(sed -n 's/.*old=\([0-9]*\).*/\1/p' <<< "${COUNT}")"
BYTES="$(sed -n 's/.*bytes=\([0-9]*\).*/\1/p' <<< "${COUNT}")"
GB="$(python3 -c 'import sys;print(f"{int(sys.argv[1])/1073741824:.1f}")' "${BYTES:-0}")"
if [[ "${DRY}" == 1 ]]; then
    echo "[OK] ${TOT:-0} change-log files stored; ${OLD:-0} (${GB} GB) are older than the cut-off (dry run, nothing deleted)"
elif [[ "${OLD:-0}" == 0 ]]; then
    echo "[OK] ${TOT:-0} change-log files stored, none older than the cut-off -- nothing to trim"
else
    echo "[OK] trimmed ${DEL:-0} of ${OLD} old change-log files (${GB} GB); $(( ${TOT:-0} - ${DEL:-0} )) kept for the restore"
fi
