#!/usr/bin/env bash
set -Eeuo pipefail

umask 077

OUT="${1:-$HOME/runshore-storage-health-$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
chmod 0700 "$OUT"
REPORT="$OUT/storage-health.txt"
: > "$REPORT"
chmod 0600 "$REPORT"
exec > >(tee "$REPORT") 2>&1

section() { printf '\n========== %s ==========\n' "$1"; }
run() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
  "$@" 2>&1 || echo "[WARN] command returned non-zero; see output above."
}

command -v kubectl >/dev/null 2>&1 || {
  echo "ERROR: kubectl not found." >&2
  exit 2
}

section "COLLECTION METADATA"
date -u
hostname
kubectl config current-context 2>&1 || true

section "STORAGE CLASSES"
run kubectl get storageclass -o wide

section "PERSISTENT VOLUMES"
run kubectl get pv -o wide

section "PERSISTENT VOLUME CLAIMS"
run kubectl get pvc -A -o wide

section "POD STATUS OVERVIEW (STORAGE CONTEXT)"
run kubectl get pods -A

section "WARNING EVENTS"
run kubectl get events -A --field-selector=type=Warning \
  --sort-by=.metadata.creationTimestamp

section "NODE DISK PRESSURE"
run kubectl get nodes \
  -o custom-columns='NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,DISK_PRESSURE:.status.conditions[?(@.type=="DiskPressure")].status,MEMORY_PRESSURE:.status.conditions[?(@.type=="MemoryPressure")].status,PID_PRESSURE:.status.conditions[?(@.type=="PIDPressure")].status'

section "END"
echo "Report saved: storage-health.txt"
echo "Read-only: no resources changed; Kubernetes Secret objects/data were not requested."
