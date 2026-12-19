#!/usr/bin/env bash
###############################################################################
# platform/local/k3s/deploy.sh -- KUBERNETES DEPLOY on Linux, WSL 2 and macOS Lima guest.
# Idempotent: installs/configures k3s if missing (the existing installer, k3s group),
# starts it if stopped, waits for the node + metrics API, resumes paused databases.
###############################################################################
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
banner "DEPLOY LOCAL KUBERNETES (k3s, containerd)"
# runshore-k3s-context: the installer needs sudo, and the UI has no terminal to ask for a password.
# k3s missing -> installer (needs sudo; a clear error, not a silent loop, when it cannot get it).
# k3s present, context missing -> write the context directly (no sudo needed).
if ! k3s_installed; then
    echo "[INFO] k3s is not installed -- running the installer (Kubernetes group, needs sudo)"
    if [[ "$(id -u)" -ne 0 ]] && ! sudo -n true 2>/dev/null; then
        echo "[ERROR] installing k3s needs sudo, and this action has no terminal to ask for a password." >&2
        echo "        Run once in a terminal: bash scripts/install/install_prereqs_linux.sh --only kubernetes" >&2
        echo "        Then press DEPLOY again." >&2
        exit 1
    fi
    bash "${K3S_ROOT}/scripts/install/install_prereqs_linux.sh" --only kubernetes
elif ! kubectl config get-contexts -o name 2>/dev/null | grep -qx "${K3S_CONTEXT}"; then
    echo "[INFO] k3s is installed but kubectl context '${K3S_CONTEXT}' is missing -- writing it (no sudo needed)"
    if [[ "${K3S_CONTEXT}" != k3s ]]; then
        echo "[ERROR] context '${K3S_CONTEXT}' is not the k3s default; create it yourself or unset KUBE_CONTEXT." >&2
        exit 1
    fi
    k3s_write_kubeconfig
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
