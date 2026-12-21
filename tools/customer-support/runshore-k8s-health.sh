#!/usr/bin/env bash
# runshore-k8s-health.sh
#
# WHAT IT DOES
#   Collects a read-only health report on the whole Kubernetes cluster: API
#   readiness, nodes, pods (including any that are not running), workloads,
#   storage, warning events, resource usage and the k3s/containerd services.
#
# WHEN TO RUN IT
#   As the first check when anything on the cluster looks wrong.
#
# HOW TO RUN IT
#   bash runshore-k8s-health.sh [output-folder]
#   Without an output folder, a new one is created in your home folder.
#
# WHAT IT NEVER DOES
#   It changes nothing in the cluster, and it never reads Kubernetes Secrets.
#   The cluster context name is not written to the report, and IP addresses are
#   replaced with <ip>.
#   The report is saved in a private folder (only you can read it).
set -Eeuo pipefail

# Files and folders created below are readable by the current user only.
umask 077

# Everything below needs kubectl, so stop early with advice if it is missing.
if ! command -v kubectl >/dev/null 2>&1; then
  echo "ERROR: kubectl is not installed or not in PATH. Run this on the machine where you manage the cluster, or install kubectl and check that 'kubectl get nodes' works." >&2
  exit 2
fi

# Where the report goes: the folder you pass in, or a new timestamped folder.
OUT="${1:-$HOME/runshore-support-k8s-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/kubernetes-health.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
# From here on, everything printed is shown on screen and saved to the report.
exec > >(tee "$REPORT") 2>&1

# Replaces IP addresses with <ip> so the report does not reveal your network.
redact_ips() {
  sed -E \
    -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<ip>/g' \
    -e 's/([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}/<ip>/g' \
    -e 's/([0-9a-fA-F]{1,4}:){1,6}:([0-9a-fA-F]{1,4}(:[0-9a-fA-F]{1,4}){0,5})?/<ip>/g'
}

# Prints a heading so the report is easy to scan.
section() { printf '\n========== %s ==========\n' "$1"; }
# Shows the command, runs it, and carries on with a warning if it fails.
run() { echo "+ $*"; "$@" 2>&1 | redact_ips || echo "WARNING: command failed (see output above)."; }

# Only says whether a context exists, not its name, because names can identify
# the customer's infrastructure.
section "COLLECTION METADATA"
if kubectl config current-context >/dev/null 2>&1; then
  echo "Kubernetes context: configured"
else
  echo "Kubernetes context: unavailable"
fi
kubectl version --client 2>&1 || true

# If this fails, nothing else in the cluster can be trusted.
section "CLUSTER API READINESS"
run kubectl get --raw=/readyz

# READY should be True; any PRESSURE column showing True needs attention.
section "NODE HEALTH"
run kubectl get nodes \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,KUBELET:.status.nodeInfo.kubeletVersion,DISK_PRESSURE:.status.conditions[?(@.type=="DiskPressure")].status,MEMORY_PRESSURE:.status.conditions[?(@.type=="MemoryPressure")].status,PID_PRESSURE:.status.conditions[?(@.type=="PIDPressure")].status'

# The second command lists only pods that are not running or finished.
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

# "top" needs the metrics service; if it is missing, the line says so.
section "RESOURCE USAGE"
run kubectl top nodes
run kubectl top pods -A

# Shows whether the cluster's own services are running (only those installed).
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
