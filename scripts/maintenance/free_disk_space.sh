#!/usr/bin/env bash
###############################################################################
# scripts/maintenance/free_disk_space.sh  (dbplat-free-disk)
#
# Shows the free disk space on the Kubernetes node(s) of the current context
# (the local k3s node, or a cloud cluster). Read-only: it changes nothing.
# When the node disk fills, every local database freezes (seen live: MySQL/PXC
# froze all writes, then crashed).
#
#   bash scripts/maintenance/free_disk_space.sh            report
#   bash scripts/maintenance/free_disk_space.sh --report   same (what the app's DISK SPACE button runs)
#
# Container images live in k3s's own containerd. To list them:
#   sudo k3s crictl images
# Nothing here removes anything: remove an image yourself with
#   sudo k3s crictl rmi <image>
###############################################################################
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
echo "== Disk space =="
echo "-- Kubernetes nodes (context: $(kubectl config current-context 2>/dev/null || echo none)) --"
if [[ -f "${ROOT}/platform/lib/k8s_disk_check.sh" ]]; then
  ( source "${ROOT}/platform/lib/k8s_disk_check.sh"; dbplat_check_node_disk ) | sed 's/^/  /'
else
  echo "  [WARN] platform/lib/k8s_disk_check.sh not found -- node disk not checked"
fi
if command -v k3s >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
  echo "-- Largest container images in k3s (containerd) --"
  sudo -n k3s crictl images 2>/dev/null | awk 'NR==1 || NR>1' | head -12 | sed 's/^/  /'
else
  echo "-- k3s image list skipped (k3s or password-less sudo is not available here) --"
fi
echo
echo "(report only -- nothing changed)"
exit 0
