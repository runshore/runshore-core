#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/lib/platform.sh"

LOG_DIR="${LOG_ROOT}/kubernetes"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/destroy_kubernetes.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " KUBERNETES TEARDOWN"
echo "=================================================="

validate_aws

if ! validate_kubernetes
then
    echo "[WARN] Kubernetes unavailable"
    exit 0
fi

echo
echo "[STEP 1] Remove workloads"

for ns in pmm postgres newrelic cnpg-system
do
    kubectl delete namespace "${ns}" \
        --ignore-not-found=true \
        --timeout=120s \
        2>/dev/null || true
done

echo "[OK] Namespace cleanup submitted"

echo
echo "[STEP 2] Destroy storage"

bash "${CLOUD_ROOT}/kubernetes/storage/destroy/destroy_storage.sh" \
    || true

echo
echo "[STEP 3] Cluster status"

kubectl get nodes -o wide || true
kubectl get pods -A || true

echo
echo "=================================================="
echo " KUBERNETES TEARDOWN COMPLETE"
echo "=================================================="
