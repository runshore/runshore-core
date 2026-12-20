#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

if ! command -v kubectl >/dev/null 2>&1; then
  echo "ERROR: kubectl is not installed or not in PATH." >&2
  exit 2
fi

OUT="${1:-$HOME/runshore-support-k8s-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/kubernetes-health.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
exec > >(tee "$REPORT") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
run() { echo "+ $*"; "$@" 2>&1 || echo "WARNING: command failed (see output above)."; }

section "COLLECTION METADATA"
if kubectl config current-context >/dev/null 2>&1; then
  echo "Kubernetes context: configured"
else
  echo "Kubernetes context: unavailable"
fi
kubectl version --client 2>&1 || true

section "CLUSTER API READINESS"
run kubectl get --raw=/readyz

section "NODE HEALTH"
run kubectl get nodes \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,KUBELET:.status.nodeInfo.kubeletVersion,DISK_PRESSURE:.status.conditions[?(@.type=="DiskPressure")].status,MEMORY_PRESSURE:.status.conditions[?(@.type=="MemoryPressure")].status,PID_PRESSURE:.status.conditions[?(@.type=="PIDPressure")].status'

section "PODS"
run kubectl get pods -A
run kubectl get pods -A --field-selector=status.phase!=Running,status.phase!=Succeeded

section "WORKLOADS"
run kubectl get deployments,statefulsets,daemonsets -A

section "STORAGE"
run kubectl get storageclass
run kubectl get pv
run kubectl get pvc -A -o wide

section "WARNING EVENT SUMMARY"
run kubectl get events -A --field-selector=type=Warning \
  -o custom-columns='NAMESPACE:.metadata.namespace,TYPE:.type,REASON:.reason,COUNT:.count,LAST_SEEN:.lastTimestamp'

section "RESOURCE USAGE"
run kubectl top nodes
run kubectl top pods -A

section "K3S / CONTAINER RUNTIME SERVICE STATE"
if command -v systemctl >/dev/null 2>&1; then
  for unit in k3s k3s-agent containerd; do
    if systemctl list-unit-files "${unit}.service" --no-legend 2>/dev/null |
        grep -q "${unit}.service"; then
      state="$(systemctl is-active "${unit}.service" 2>/dev/null || true)"
      printf '%-16s %s\n' "$unit" "${state:-unknown}"
    fi
  done
else
  echo "systemctl unavailable; service state not collected."
fi

section "END"
echo "Kubernetes evidence saved: kubernetes-health.txt"
echo "Note: this script does not retrieve Secret objects or their data."
