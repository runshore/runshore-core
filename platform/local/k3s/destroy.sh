#!/usr/bin/env bash
###############################################################################
# platform/local/k3s/destroy.sh -- DESTROY the local Kubernetes cluster on Linux:
# removes k3s with ALL its data (every namespace, database and volume), like
# "minikube delete" on macOS. DEPLOY installs a clean k3s again.
# The rest of the installed tools (kubectl, Helm, ...) are kept.
###############################################################################
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
banner "DESTROY LOCAL KUBERNETES (k3s)"
if ! k3s_installed; then echo "[OK] k3s is not installed -- nothing to destroy."; exit 0; fi
for x in context cluster user; do kubectl config "delete-${x}" "${K3S_CONTEXT}" >/dev/null 2>&1 || true; done
rm -f "${HOME}/.kube/k3s.yaml"
k3s_sudo /usr/local/bin/k3s-uninstall.sh >/dev/null
k3s_installed && { echo "[ERROR] k3s is still installed" >&2; exit 1; }
echo "k3s removed (cluster, data and kubectl context). Press DEPLOY for a clean cluster."
