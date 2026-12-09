#!/usr/bin/env bash
###############################################################################
# platform/local/k3s/deploy.sh -- KUBERNETES DEPLOY on Linux, WSL 2 and macOS Lima guest.
# Idempotent: installs/configures k3s if missing (the existing installer, k3s group),
# starts it if stopped, waits for the node + metrics API, resumes paused databases.
###############################################################################
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
banner "DEPLOY LOCAL KUBERNETES (k3s, containerd)"
if ! k3s_installed || ! kubectl config get-contexts -o name 2>/dev/null | grep -qx "${K3S_CONTEXT}"; then
    echo "[INFO] k3s or its kubectl context is missing -- running the installer (Kubernetes group)"
    bash "${K3S_ROOT}/scripts/install/install_prereqs_linux.sh" --only kubernetes
fi
if ! k3s_active; then
    echo "[START] k3s service"
    k3s_sudo systemctl start k3s
fi
echo "[OK] k3s service: $(systemctl is-active k3s 2>/dev/null)   $(k3s --version | head -1)"
echo "Waiting for Kubernetes node readiness..."
wait_node_ready 300 || { echo "[ERROR] node not Ready within 300 s" >&2; exit 1; }
k get nodes -o wide
echo "Waiting for metrics-server deployment..."
k -n kube-system wait --for=condition=Available deployment/metrics-server --timeout=300s
echo "Waiting for Metrics API..."
for attempt in {1..60}; do
    if k get --raw='/apis/metrics.k8s.io/v1beta1' >/dev/null 2>&1; then echo "Metrics API is available."; break; fi
    [[ "${attempt}" -eq 60 ]] && { echo "[ERROR] Metrics API did not become available within 120 seconds." >&2; exit 1; }
    sleep 2
done
k get storageclass standard >/dev/null || { echo "[ERROR] storage class 'standard' missing -- run: bash scripts/install/install_prereqs_linux.sh --only kubernetes" >&2; exit 1; }
echo "[OK] storage class 'standard' (local-path)"
# Resume databases paused by a graceful shutdown (no-op if none are paused).
KUBE_CONTEXT="${K3S_CONTEXT}" bash "${LIFECYCLE}" resume || true
banner "LOCAL KUBERNETES (k3s) READY"
