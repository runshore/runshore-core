#!/usr/bin/env bash

set -Eeuo pipefail
# >>> dbplat-sybase-cancel-build >>>
# DESTROY also cancels a Sybase image build still running from a first DEPLOY.
_dbplat_builder="${SYBASE_BUILD_CONTAINER:-sybase-ase-image-builder}"
if command -v podman >/dev/null 2>&1 && sudo -n podman ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "${_dbplat_builder}"; then
    echo "[INFO] Cancelling the Sybase image build that was still running..."
    sudo -n podman rm -f -v "${_dbplat_builder}" >/dev/null 2>&1 || true
    echo "[OK] Sybase image build cancelled (the next DEPLOY starts it again)."
fi
# <<< dbplat-sybase-cancel-build <<<

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" sybase kubernetes || exit 1

###############################################################################
# Sybase ASE Kubernetes Destroy
#
# Default:
#   Full Sybase Kubernetes platform removal.
#
# Removes:
#   - Sybase namespace
#   - Deployment
#   - Service
#   - Secret
#   - Namespace-scoped Sybase resources
#
# Does NOT remove:
#   - Kubernetes cluster
#   - Minikube
#   - Docker ASE image
#   - ASE installer software
#   - Other database platforms
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

###############################################################################
# CONFIGURATION
###############################################################################

NAMESPACE="${SYBASE_NAMESPACE:-sybase}"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sybase/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/destroy_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " SYBASE KUBERNETES DESTROY FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code: ${exit_code}"
    echo "[FAIL] Log      : ${LOG_FILE}"
    echo

    exit "${exit_code}"
}

trap on_error ERR

###############################################################################
# BANNER
###############################################################################

echo
echo "=================================================="
echo " SYBASE ASE KUBERNETES DESTROY"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[1/4] Validating Kubernetes..."

command -v kubectl >/dev/null 2>&1 || {
    echo "[FAIL] kubectl unavailable."
    exit 1
}

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API unavailable."
    exit 1
}

echo "[PASS] Kubernetes available."

###############################################################################
# STEP 2
###############################################################################

echo
echo "[2/4] Checking Sybase namespace..."

if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[PASS] Namespace ${NAMESPACE} does not exist."
    echo "[PASS] Nothing to destroy."

    rm -f "${RUNTIME_DIR}/deployment.json"

    exit 0
fi

echo "[INFO] Namespace ${NAMESPACE} exists."

###############################################################################
# STEP 3
###############################################################################

echo
echo "[3/4] Removing Sybase Kubernetes platform..."

kubectl delete namespace "${NAMESPACE}" \
    --wait=true \
    --timeout=300s

echo "[PASS] Namespace deletion requested."

###############################################################################
# STEP 4
###############################################################################

echo
echo "[4/4] Validating removal..."

for ((attempt=1; attempt<=60; attempt++))
do
    if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
    then
        echo "[PASS] Sybase namespace removed."
        break
    fi

    if [[ "${attempt}" -eq 60 ]]
    then
        echo "[FAIL] Namespace ${NAMESPACE} still exists."
        exit 1
    fi

    sleep 2
done

rm -f "${RUNTIME_DIR}/deployment.json"

echo
echo "=================================================="
echo " SYBASE KUBERNETES DESTROY COMPLETE"
echo "=================================================="
echo
echo "[PASS] Sybase Kubernetes migration source removed."
echo
echo "Preserved:"
echo "  Kubernetes cluster"
echo "  Minikube"
echo "  Docker image: sybase-ase-installed:latest"
echo "  ASE installation media"
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
