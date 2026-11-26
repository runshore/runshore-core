#!/usr/bin/env bash
###############################################################################
# platform/local/k3s/validate.sh -- live health of the local k3s cluster:
# service, kubectl context, node, pods, storage classes, containerd.
# Not installed / stopped -> "nothing to validate" (exit 0), unless
# DBPLAT_VALIDATE_STRICT=1 (called by a deploy: always validate for real).
###############################################################################
set -Eeuo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
command -v kubectl >/dev/null 2>&1 || { echo "[ERROR] kubectl is not installed or not in PATH."; exit 1; }
if [[ "${DBPLAT_VALIDATE_STRICT:-0}" != 1 ]]; then
    if ! k3s_installed; then banner "KUBERNETES not deployed -- nothing to validate"; echo " k3s is not installed. Press DEPLOY first."; exit 0; fi
    if ! k3s_active; then banner "KUBERNETES not running -- nothing to validate"; echo " k3s is installed but stopped. Press DEPLOY (or RESTART) first."; exit 0; fi
fi
banner "VALIDATE K3S"
echo
k3s_active || { echo "[FAIL] k3s is not running."; exit 1; }
echo "[OK] k3s is running ($(k3s --version | head -1))."
CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
if [[ "${CURRENT_CONTEXT}" != "${K3S_CONTEXT}" ]]; then
    echo "[WARN] Current kubectl context: ${CURRENT_CONTEXT:-none}"
    echo "[WARN] Expected k3s context: ${K3S_CONTEXT}"
else
    echo "[OK] Active kubectl context: ${CURRENT_CONTEXT}"
fi
k get nodes -o wide
k get pods -A
k get storageclass
k get storageclass standard >/dev/null || { echo "[FAIL] storage class 'standard' missing."; exit 1; }
echo "[OK] container runtime: $(k get nodes -o jsonpath='{.items[0].status.nodeInfo.containerRuntimeVersion}')"
echo
banner "K3S VALIDATION: PASS"
