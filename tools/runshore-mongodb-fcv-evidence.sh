#!/usr/bin/env bash
# RUN ON: Mac (reaches the Lima VM runshore-linux itself). READ-ONLY: changes nothing in K3s, MongoDB or the PVCs.
# Gathers evidence for the MongoDB "missing featureCompatibilityVersion document" (fassert 40652) failure:
# PVC ages, pod restarts/terminations, CR profiling config, operator initiate history, events, data on disk, OOM kills.
set -uo pipefail
VM=runshore-linux; NS=mongodb; CR=mongodb-psmdb-db; STS=mongodb-psmdb-db-rs0
TS=$(date +%Y%m%d-%H%M%S)
OUT="$HOME/runshore-v2-containerd/logs/mongodb-fcv/$TS"; mkdir -p "$OUT"
exec > >(tee "$OUT/evidence.txt") 2>&1
L(){ echo "+ (lima) $1"; limactl shell "$VM" -- bash -lc "$1" </dev/null 2>&1 | sed 's/^/    /'; }
hdr(){ printf '\n=================== %s ===================\n' "$*"; }
K="kubectl --context k3s -n $NS"

echo "== RunShore MongoDB FCV evidence (read-only) == $(date '+%F %T %Z')"
echo "Output: $OUT/evidence.txt"
limactl list -q 2>/dev/null | grep -qx "$VM" || { echo "FAIL: Lima VM $VM not found"; exit 1; }

hdr "1. Cluster and VM"
L "kubectl config current-context; uptime; nproc; free -h | head -2; df -h / | tail -1"

hdr "2. PVCs and PVs (creation time = when this data was born)"
L "$K get pvc -o custom-columns=PVC:.metadata.name,STATUS:.status.phase,VOLUME:.spec.volumeName,CREATED:.metadata.creationTimestamp"
L "for pv in \$($K get pvc -o jsonpath='{range .items[*]}{.spec.volumeName}{\"\\n\"}{end}' | grep .); do kubectl --context k3s get pv \$pv -o jsonpath='{.metadata.name}  created={.metadata.creationTimestamp}  path={.spec.hostPath.path}{.spec.local.path}{\"\\n\"}'; done"

hdr "3. CR: version, image, profiling, upgrade options, status"
L "$K get psmdb $CR -o jsonpath='crVersion={.spec.crVersion}{\"\\n\"}image={.spec.image}{\"\\n\"}created={.metadata.creationTimestamp}{\"\\n\"}state={.status.state}{\"\\n\"}upgradeOptions={.spec.upgradeOptions}{\"\\n\"}'"
L "$K get psmdb $CR -o jsonpath='{range .spec.replsets[*]}replset={.name} size={.size} arbiter={.arbiter.enabled}{\"\\n\"}configuration:{\"\\n\"}{.configuration}{\"\\n\"}{end}'"
L "$K get psmdb $CR -o jsonpath='{.status.conditions}' | tr '}' '\\n' | tail -15"

hdr "4. StatefulSet and pods: age, restarts, last termination"
L "$K get sts $STS -o jsonpath='created={.metadata.creationTimestamp} replicas={.spec.replicas} ready={.status.readyReplicas} policy={.spec.podManagementPolicy} update={.spec.updateStrategy.type}{\"\\n\"}'"
L "$K get pods -o wide"
L "for p in \$($K get pods -o name | grep rs0-); do echo \"--- \$p\"; $K get \$p -o jsonpath='{range .status.containerStatuses[*]}{.name}: restarts={.restartCount} state={.state} last={.lastState.terminated.reason}/exit={.lastState.terminated.exitCode} started={.lastState.terminated.startedAt} finished={.lastState.terminated.finishedAt}{\"\\n\"}{end}'; done"
L "$K get configmap -o name | grep -i rs0 || true"

hdr "5. mongod logs (previous container): the startup sequence before the abort"
for i in 0 1 2; do
  L "$K logs $STS-$i -c mongod --previous --tail=400 2>/dev/null | grep -E '\"id\":(20698|4615611|4784|21529|40652|20565|4939300|21856|21392|21313|21314)|featureCompatibility|fassert|Fatal|initial sync|replSetInitiate|system.profile|WiredTiger opened|Recovery' | cut -c1-400 | tail -25 || echo 'no previous log'"
done

hdr "6. Operator log: replset initiation, member adds, errors (oldest first)"
L "op=\$($K get pods -o name | grep -i operator | head -1); echo operator=\$op; [ -n \"\$op\" ] && $K logs \$op --tail=5000 2>/dev/null | grep -iE 'initiat|replset|add member|fcv|featureCompat|error|failed' | grep -v 'level\":\"debug' | cut -c1-300 | head -60"

hdr "7. Namespace events (probe failures, kills, scheduling, OOM)"
L "$K get events --sort-by=.lastTimestamp -o custom-columns=LAST:.lastTimestamp,TYPE:.type,REASON:.reason,OBJ:.involvedObject.name,MSG:.message | tail -40"

hdr "8. Data on disk (read-only listing of each member's PV)"
L "for pvc in \$($K get pvc -o name | grep rs0- | sed 's#.*/##'); do pv=\$($K get pvc \$pvc -o jsonpath='{.spec.volumeName}'); d=\$(kubectl --context k3s get pv \$pv -o jsonpath='{.spec.hostPath.path}{.spec.local.path}'); echo \"--- \$pvc -> \$d\"; sudo -n du -sh \$d 2>/dev/null; sudo -n ls -la --time-style=+%F_%T \$d 2>/dev/null | grep -vE 'collection-|index-' | head -20; echo \"collection files: \$(sudo -n ls \$d 2>/dev/null | grep -c '^collection-')  index files: \$(sudo -n ls \$d 2>/dev/null | grep -c '^index-')\"; echo 'namespaces in catalog (best effort):'; sudo -n strings \$d/_mdb_catalog.wt 2>/dev/null | grep -oE '^(admin|local|config|idurar[A-Za-z0-9_-]*|[a-z][a-z0-9_-]*)\\.[A-Za-z0-9_.\$-]+' | sort -u | head -40; echo 'FTDC metrics files (first = first start of mongod on this data):'; sudo -n ls -1 \$d/diagnostic.data 2>/dev/null | head -3; echo '  ...'; sudo -n ls -1 \$d/diagnostic.data 2>/dev/null | tail -3; done"

hdr "9. VM kernel: OOM kills and k3s pressure/evictions"
L "sudo -n dmesg -T 2>/dev/null | grep -iE 'killed process|out of memory|oom' | tail -15 || echo none"
L "sudo -n journalctl -u k3s --since '10 days ago' --no-pager 2>/dev/null | grep -iE 'evict|pressure|oom|mongod' | cut -c1-250 | tail -20 || echo none"

hdr "DONE (read-only; nothing changed)"
echo "Evidence: $OUT/evidence.txt"
command -v pbcopy >/dev/null && pbcopy < "$OUT/evidence.txt" && echo "(copied to clipboard)"
