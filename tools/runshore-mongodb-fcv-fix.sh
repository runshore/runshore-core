#!/usr/bin/env bash
# RUN ON: Mac (reaches the Lima VM runshore-linux itself).
# MongoDB fassert 40652 fix: the profiler is applied only after FCV exists on every member.
#  1. Code change in both editions: ~/runshore-v2 (Docker), ~/runshore-v2-containerd (Mac) and its Lima copy:
#     values.yaml (no profiler at first start), new values-profiling.yaml, deploy_cluster.sh STEP 11,
#     knowledge/troubleshooting/MONGODB.md (Ask AI). Each copy: backup, edit, bash -n, restore on failure.
#  2. Lima: archive the two broken PV folders, destroy MongoDB, deploy it again, verify FCV + profiler.
set -uo pipefail
VM=runshore-linux; TS=$(date +%Y%m%d-%H%M%S)
TOOLS="$(cd "$(dirname "$0")" && pwd)"; XF="$TOOLS/runshore-mongodb-fcv-safe-transform.py"
LOG="$HOME/runshore-v2-containerd/logs/mongodb-fcv/$TS-fix"; mkdir -p "$LOG"
exec > >(tee "$LOG/run.log") 2>&1
FILES="db-platform/mongodb/manifests/values.yaml db-platform/mongodb/manifests/values-profiling.yaml db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh knowledge/troubleshooting/MONGODB.md"
L(){ echo "+ (lima) $1"; limactl shell "$VM" -- bash -lc "$1" </dev/null; }
hdr(){ printf '\n=================== %s ===================\n' "$*"; }
finish(){ echo; echo "Log: $LOG/run.log"; command -v pbcopy >/dev/null && pbcopy < "$LOG/run.log" && echo "(output copied to clipboard)"; exit "${1:-0}"; }
[[ -f "$XF" ]] || { echo "FAIL: $XF missing"; exit 1; }

echo "== RunShore MongoDB FCV fix == $TS"
echo "Plan:"
echo "  1. Edit 4 files in ~/runshore-v2, ~/runshore-v2-containerd (Mac) and ~/runshore-v2-containerd (Lima)."
echo "  2. Lima: archive the rs0-0/rs0-1 PV folders to /var/lib/rancher/k3s/storage/mongodb-fcv-evidence-$TS.tgz"
echo "  3. Lima: destroy MongoDB (operator, CR, PVCs: no user data; the replica set was never initiated)."
echo "  4. Lima: deploy MongoDB again (no profiler first; STEP 11 adds it after FCV exists on every member)."
echo
echo "(Type y and Enter. Do not paste other commands while this waits.)"
read -r -p "Go ahead? [y/N] " a; [[ "$a" == y ]] || { echo "Nothing changed."; exit 0; }

mac_copy(){ # $1 label $2 repo root
  hdr "1. Code: $1 ($2)"
  [[ -d "$2/db-platform/mongodb" ]] || { echo "  [SKIP] not found"; return 0; }
  local bk="$LOG/$1-files.tgz" have=""
  for f in $FILES; do [[ -e "$2/$f" ]] && have="$have $f"; done
  echo "+ tar -czf $bk -C $2$have"; tar -czf "$bk" -C "$2" $have
  echo "+ python3 $(basename "$XF") $2"
  if python3 "$XF" "$2" && bash -n "$2/db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh"; then echo "  [OK] $1 changed, syntax OK"
  else echo "  [FAIL] restoring $1"; rm -f "$2/db-platform/mongodb/manifests/values-profiling.yaml"; tar -xzf "$bk" -C "$2"; finish 1; fi
}
mac_copy docker-mac "$HOME/runshore-v2"
mac_copy containerd-mac "$HOME/runshore-v2-containerd"

hdr "1. Code: containerd-lima ($VM:~/runshore-v2-containerd)"
limactl list -q 2>/dev/null | grep -qx "$VM" || { echo "FAIL: Lima VM $VM not found"; finish 1; }
R='$HOME/runshore-v2-containerd'; RBK="$R/logs/mongodb-fcv-fix-$TS-files.tgz"
L "cd $R && mkdir -p logs && tar -czf $RBK \$(for f in $FILES; do [ -e \$f ] && echo \$f; done)" || finish 1
echo "+ (lima) python3 - $R < $(basename "$XF")"
if limactl shell "$VM" -- bash -lc "python3 - $R && bash -n $R/db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh" < "$XF"; then echo "  [OK] containerd-lima changed, syntax OK"
else echo "  [FAIL] restoring Lima copy"; L "cd $R && rm -f db-platform/mongodb/manifests/values-profiling.yaml && tar -xzf $RBK"; finish 1; fi

hdr "2. Lima: archive the broken PV folders (evidence)"
ARC="/var/lib/rancher/k3s/storage/mongodb-fcv-evidence-$TS.tgz"
# The storage folder is root-only: every step here runs with sudo. Destroy only runs if the archive exists
# or the namespace has no mongod PVCs at all.
L "S=/var/lib/rancher/k3s/storage; n=\$(kubectl --context k3s -n mongodb get pvc -o name 2>/dev/null | grep -c mongod-data); d=\$(sudo -n find \$S -maxdepth 1 -type d -name 'pvc-*_mongodb_mongod-data-mongodb-psmdb-db-rs0-*' -printf '%f '); echo \"mongod PVCs: \$n  folders: \${d:-none}\"; if [ -z \"\$d\" ]; then [ \"\$n\" = 0 ] && echo 'no mongod PVCs: nothing to archive' || { echo 'FAIL: PVCs exist but their folders were not found'; exit 1; }; else sudo -n tar -czf $ARC -C \$S \$d && sudo -n tar -tzf $ARC >/dev/null && sudo -n ls -lh $ARC; fi" || { echo "FAIL: archive not made; nothing destroyed"; ARC=""; finish 1; }
L "sudo -n test -s $ARC" || ARC=""

hdr "3. Lima: destroy MongoDB"
L "cd $R && SCOPE=kubernetes bash db-platform/mongodb/deploy/kubernetes/destroy.sh" || { echo "FAIL: destroy failed (see above). Evidence archive: ${ARC:-none}"; finish 1; }

hdr "4. Lima: deploy MongoDB (profiler added only after FCV exists)"
if L "cd $R && SCOPE=kubernetes bash db-platform/mongodb/deploy/kubernetes/deploy.sh"; then
  hdr "RESULT"
  L "kubectl --context k3s -n mongodb get psmdb,pods"
  echo "  PASS: MongoDB redeployed; FCV present on every member; profiler on (see STEP 11 above)."
else
  hdr "RESULT"; echo "  FAIL: deploy did not finish (see the step above). Code changes are kept; evidence archive: ${ARC:-none}"; finish 1
fi
[ -n "$ARC" ] && echo "  Evidence archive (Lima): $ARC" || echo "  Evidence archive: none (there were no mongod PVCs)"
echo "  Next: Start IDURAR in the Apps panel (its database user and data are created by Start)."
finish 0
