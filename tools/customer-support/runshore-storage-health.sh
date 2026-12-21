#!/usr/bin/env bash
# runshore-storage-health.sh
#
# WHAT IT DOES
#   Collects a read-only report on cluster storage: storage classes, volumes,
#   volume claims, warning events and node disk pressure.
#
# WHEN TO RUN IT
#   When a database pod is stuck in Pending, a volume will not mount, or a node
#   reports it is running out of disk.
#
# HOW TO RUN IT
#   bash runshore-storage-health.sh [output-folder]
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

# Where the report goes: the folder you pass in, or a new timestamped folder.
OUT="${1:-$HOME/runshore-storage-health-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/storage-health.txt"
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
run() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 | redact_ips || echo "[WARN] command returned non-zero; see output above."
}

# Everything below needs kubectl, so stop early with advice if it is missing.
command -v kubectl >/dev/null 2>&1 || {
  echo "ERROR: kubectl not found. Run this on the machine where you manage the cluster, or install kubectl and check that 'kubectl get nodes' works." >&2
  exit 2
}

section "COLLECTION METADATA"
date -u
hostname
# Only says whether a context exists, not its name, because names can identify
# the customer's infrastructure.
if kubectl config current-context >/dev/null 2>&1; then
  echo "Kubernetes context: configured"
else
  echo "Kubernetes context: unavailable"
fi

# The kinds of disk the cluster can hand out.
section "STORAGE CLASSES"
run kubectl get storageclass -o wide

# The disks that exist.
section "PERSISTENT VOLUMES"
run kubectl get pv -o wide

# The disks that pods have asked for. A claim stuck in Pending explains many
# database start-up problems.
section "PERSISTENT VOLUME CLAIMS"
run kubectl get pvc -A -o wide

section "POD STATUS OVERVIEW (STORAGE CONTEXT)"
run kubectl get pods -A

# Warnings such as FailedMount or FailedScheduling often name the storage fault.
section "WARNING EVENTS"
run kubectl get events -A --field-selector=type=Warning \
  --sort-by=.metadata.creationTimestamp

# DISK_PRESSURE=True means a node is short of disk space.
section "NODE DISK PRESSURE"
run kubectl get nodes \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,DISK_PRESSURE:.status.conditions[?(@.type=="DiskPressure")].status,MEMORY_PRESSURE:.status.conditions[?(@.type=="MemoryPressure")].status,PID_PRESSURE:.status.conditions[?(@.type=="PIDPressure")].status'

section "END"
echo "Report saved: storage-health.txt"
echo "Read-only: no resources changed; Kubernetes Secret objects/data were not requested."
