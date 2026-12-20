#!/usr/bin/env bash
# runshore-v2-cnpg-backup-check-20261210.sh
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-cnpg-backup-check-20261210.sh
# WHAT: READ-ONLY. Facts needed to move PostgreSQL backups from barmanObjectStore (removed in
#       CloudNativePG 1.32.0) to the Barman Cloud Plugin: installed and available operator versions,
#       cert-manager and plugin presence, the cluster's backup settings, recent backups.
#       Shows secret NAMES only, never values. Changes nothing.
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cnpg-backup-check-${TS}.log"
exec > >(tee "${LOG}") 2>&1
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; pbcopy < "${LOG}"; exit 1; }
limactl shell ${VM} -- bash -l -s <<'VM'
set -u
c() { echo; echo "+ $*"; eval "$@" 2>&1 | sed 's/^/    /' | head -${N:-25}; }
echo "==== CloudNativePG operator (installed)"
c "helm list -n cnpg-system"
c "kubectl -n cnpg-system get deploy -o jsonpath='{range .items[*]}{.metadata.name}{\"  \"}{.spec.template.spec.containers[0].image}{\"\n\"}{end}'"
echo; echo "==== Versions available from the Helm repository"
c "helm repo update cnpg >/dev/null 2>&1; helm search repo cnpg/cloudnative-pg --versions | head -6"
c "helm search repo cnpg/plugin-barman-cloud --versions | head -4"
echo; echo "==== Prerequisites for the plugin"
c "kubectl get ns cert-manager"
c "kubectl get crd certificates.cert-manager.io objectstores.barmancloud.cnpg.io"
c "kubectl get deploy -A | grep -i -E 'barman|cert-manager' || echo 'none found'"
echo; echo "==== PostgreSQL cluster backup settings (no secret values)"
c "kubectl -n postgres get cluster"
N=40 c "kubectl -n postgres get cluster platform-postgres -o jsonpath='{.spec.backup}' | python3 -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps(d,indent=2))'"
c "kubectl -n postgres get cluster platform-postgres -o jsonpath='{.spec.plugins}{\"\n\"}{.status.firstRecoverabilityPoint}{\"  \"}{.status.lastSuccessfulBackup}'"
echo; echo "==== Backups and scheduled backups"
c "kubectl -n postgres get scheduledbackup,backup --sort-by=.metadata.creationTimestamp | tail -8"
echo; echo "==== Deprecation warnings in the operator log (last 24h, count)"
c "kubectl -n cnpg-system logs deploy/cnpg-cloudnative-pg --since=24h | grep -c -i 'barmanObjectStore' || true"
echo; echo "==== Kubernetes and storage"
c "kubectl version 2>/dev/null | head -2"
c "kubectl -n postgres get svc minio -o wide"
VM
echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."
