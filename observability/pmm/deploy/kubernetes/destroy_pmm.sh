#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
PMM_ENV="${ROOT_DIR}/shared/env/pmm.env"

[[ -f "${PLATFORM_ENV}" ]] && source "${PLATFORM_ENV}"
[[ -f "${PMM_ENV}" ]] && source "${PMM_ENV}"

PMM_NAMESPACE="${PMM_NAMESPACE:-pmm}"
PMM_HELM_RELEASE="${PMM_HELM_RELEASE:-pmm}"
PMM_CLIENT_NAME="${PMM_CLIENT_NAME:-pmm-client}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"
PMM_DESTROY_TIMEOUT="${PMM_DESTROY_TIMEOUT:-180}"

echo
echo "=================================================="
echo " PMM KUBERNETES DESTROY"
echo "=================================================="

command -v kubectl >/dev/null 2>&1 || { echo "[ERROR] kubectl unavailable"; exit 1; }
command -v helm >/dev/null 2>&1 || { echo "[ERROR] helm unavailable"; exit 1; }

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null

echo
echo "[STEP 1] Remove Helm release"

if helm status "${PMM_HELM_RELEASE}" -n "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    helm uninstall \
        "${PMM_HELM_RELEASE}" \
        -n "${PMM_NAMESPACE}" \
        --no-hooks \
        --wait \
        --timeout 5m
else
    echo "[OK] PMM Helm release already absent"
fi

echo
echo "[STEP 2] Remove PMM Client Deployment"
# Confirmed live this session: pmm-client (registration/client/kubernetes/
# deploy.sh) is created via raw kubectl apply, entirely outside Helm --
# the Helm release removed in STEP 1 only ever owned the PMM server.
# Left running, pmm-client's pod still holds its own PVC
# (pmm-client-storage) via the pod's volume attachment, which blocks
# STEP 3's PVC deletion indefinitely if pmm-client is unhealthy/still
# running (confirmed: a real destroy hung 8+ minutes on exactly this
# before being manually unblocked). Must run before PVC cleanup, not
# after.
if kubectl get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    kubectl delete deployment "${PMM_CLIENT_NAME}" \
        -n "${PMM_NAMESPACE}" \
        --ignore-not-found=true \
        --wait=true \
        --timeout=60s || {
        echo "[WARN] pmm-client deployment did not terminate gracefully -- forcing"
        kubectl delete deployment "${PMM_CLIENT_NAME}" \
            -n "${PMM_NAMESPACE}" \
            --ignore-not-found=true \
            --grace-period=0 \
            --force || true
    }
    echo "[OK] PMM Client deployment removed"
else
    echo "[OK] PMM namespace already absent -- nothing to remove"
fi

echo
echo "[STEP 3] Remove PMM PVCs"

if kubectl get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    kubectl delete pvc \
        --all \
        -n "${PMM_NAMESPACE}" \
        --ignore-not-found=true \
        --wait=true
fi

echo
echo "[STEP 4] Delete PMM namespace"

if kubectl get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    kubectl delete namespace "${PMM_NAMESPACE}" \
        --ignore-not-found=true \
        --wait=false \
        --request-timeout="${REQUEST_TIMEOUT}"

    echo "[INFO] Waiting for namespace removal..."

    elapsed=0

    until ! kubectl get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1
    do
        if (( elapsed >= PMM_DESTROY_TIMEOUT ))
        then
            echo "[ERROR] PMM namespace did not terminate within ${PMM_DESTROY_TIMEOUT}s"
            kubectl get namespace "${PMM_NAMESPACE}" -o yaml || true
            exit 1
        fi

        echo "[WAIT] Namespace ${PMM_NAMESPACE} still terminating (${elapsed}/${PMM_DESTROY_TIMEOUT}s)"
        sleep 5
        elapsed=$((elapsed + 5))
    done
else
    echo "[OK] PMM namespace already absent"
fi

echo
echo "[STEP 5] Verify PMM removal"

if kubectl get namespace "${PMM_NAMESPACE}" >/dev/null 2>&1
then
    echo "[ERROR] PMM namespace still exists"
    kubectl get namespace "${PMM_NAMESPACE}" -o yaml || true
    exit 1
fi

if helm list -A 2>/dev/null | grep -qi "^${PMM_HELM_RELEASE}[[:space:]]"
then
    echo "[ERROR] PMM Helm release still exists"
    helm list -A | grep -i pmm || true
    exit 1
fi

echo "[OK] PMM namespace absent"
echo "[OK] PMM Helm release absent"

echo
echo "=================================================="
echo " PMM DESTROY COMPLETE"
echo "=================================================="
