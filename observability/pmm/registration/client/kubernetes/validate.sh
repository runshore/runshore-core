#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_CLIENT_NAME="${PMM_CLIENT_NAME:-pmm-client}"

kubectl get --raw='/readyz' --request-timeout="${KUBECTL_REQUEST_TIMEOUT:-10s}" >/dev/null

kubectl rollout status deployment/"${PMM_CLIENT_NAME}" \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_CLIENT_READY_TIMEOUT:-600s}"

# Confirmed live: deploy.sh's actual pod manifest labels the pod
# app.kubernetes.io/name=pmm-client (the standard Kubernetes recommended
# label) -- it never sets a plain app= label at all. This selector was
# looking for a label that doesn't exist, so kubectl always returned
# zero pods regardless of whether the client was actually running,
# crashing on the jsonpath index into an empty list.
CLIENT_POD="$(
    kubectl get pods \
        -n "${PMM_NAMESPACE}" \
        -l "app.kubernetes.io/name=pmm-client" \
        -o jsonpath='{.items[0].metadata.name}'
)"

[[ -n "${CLIENT_POD}" ]] || {
    echo "[ERROR] PMM Client pod not found"
    exit 1
}

kubectl wait \
    --for=condition=Ready \
    "pod/${CLIENT_POD}" \
    -n "${PMM_NAMESPACE}" \
    --timeout="${PMM_CLIENT_READY_TIMEOUT:-600s}"

kubectl exec \
    -n "${PMM_NAMESPACE}" \
    "${CLIENT_POD}" \
    -- pmm-admin status

echo "[OK] PMM Kubernetes Client validated"
