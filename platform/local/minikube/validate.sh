#!/usr/bin/env bash

set -Eeuo pipefail
# dbplat: not-deployed guard
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/platform/lib/cluster_deployed_guard.sh"
skip_validate_if_not_deployed minikube

PROFILE="${MINIKUBE_PROFILE:-minikube}"

command -v minikube >/dev/null 2>&1 || {
    echo "[ERROR] minikube is not installed or not in PATH."
    exit 1
}

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl is not installed or not in PATH."
    exit 1
}

echo "=================================================="
echo " VALIDATE MINIKUBE"
echo "=================================================="
echo
echo "[INFO] Profile: ${PROFILE}"

STATUS="$(
    minikube status \
        --profile="${PROFILE}" \
        --format='{{.Host}}' \
        2>/dev/null || true
)"

if [[ "${STATUS}" != "Running" ]]; then
    echo "[FAIL] Minikube is not running."
    echo "[FAIL] Current status: ${STATUS:-not found}"
    exit 1
fi

echo "[OK] Minikube is running."

CURRENT_CONTEXT="$(
    kubectl config current-context 2>/dev/null || true
)"

if [[ "${CURRENT_CONTEXT}" != "${PROFILE}" ]]; then
    echo "[WARN] Current kubectl context: ${CURRENT_CONTEXT:-none}"
    echo "[WARN] Expected Minikube context: ${PROFILE}"
else
    echo "[OK] Active kubectl context: ${CURRENT_CONTEXT}"
fi

kubectl get nodes
kubectl get pods -A
kubectl get storageclass

echo
echo "=================================================="
echo " MINIKUBE VALIDATION: PASS"
echo "=================================================="
