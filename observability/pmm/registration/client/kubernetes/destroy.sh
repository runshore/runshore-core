#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_CLIENT_NAME="${PMM_CLIENT_NAME:-pmm-client}"
PMM_CLIENT_PVC="${PMM_CLIENT_PVC:-pmm-client-pvc}"

echo "[INFO] Removing PMM Client Deployment"
kubectl delete deployment "${PMM_CLIENT_NAME}" -n "${PMM_NAMESPACE}" --ignore-not-found

echo "[INFO] Removing PMM Client credentials"
kubectl delete secret "${PMM_CLIENT_NAME}-credentials" -n "${PMM_NAMESPACE}" --ignore-not-found

echo "[INFO] Removing PMM Client PVC"
kubectl delete pvc "${PMM_CLIENT_PVC}" -n "${PMM_NAMESPACE}" --ignore-not-found

echo "[OK] PMM Kubernetes Client destroyed"
