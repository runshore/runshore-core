#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP MaxDB Kubernetes Destroy
#
# Default:
#   Full MaxDB Kubernetes platform removal, including its data.
#
# Removes:
#   - MaxDB namespace
#   - Deployment, Service, Secret
#   - Persistent volume claims (data and backup) and their volumes
#
# Does NOT remove:
#   - Kubernetes cluster
#   - Other database platforms
#   - Your SAP package or the built image (software/maxdb, and K3s's image store)
#
# Idempotent: running it when nothing is deployed succeeds and changes nothing.
###############################################################################

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
# shellcheck source=/dev/null
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" maxdb kubernetes || exit 1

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

RUNTIME_DIR="${ROOT_DIR}/db-platform/maxdb/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
LOG_FILE="${LOG_DIR}/destroy_kubernetes_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

# shellcheck source=db-platform/maxdb/common/maxdb_common.sh
source "${ROOT_DIR}/db-platform/maxdb/common/maxdb_common.sh"   # local context only

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?

    echo
    echo "=================================================="
    echo " MAXDB KUBERNETES DESTROY FAILED"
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
echo " SAP MAXDB KUBERNETES DESTROY"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[1/4] Validating Kubernetes..."

kubectl cluster-info >/dev/null 2>&1 || {
    echo "[FAIL] Kubernetes API unavailable."
    exit 1
}

echo "[PASS] Kubernetes available (context ${KUBE_CONTEXT})."

###############################################################################
# STEP 2
###############################################################################

echo
echo "[2/4] Checking MaxDB namespace..."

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
echo "[3/4] Removing MaxDB Kubernetes platform..."

kubectl delete namespace "${NAMESPACE}" \
    --wait=true \
    --timeout=300s

for ((attempt=1; attempt<=60; attempt++))
do
    kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 || break
    sleep 3
done

if kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[FAIL] Namespace ${NAMESPACE} is still present."
    exit 1
fi

echo "[PASS] Namespace ${NAMESPACE} removed."

# Volumes released by the claims are removed by the storage provisioner; wait for them.
for ((attempt=1; attempt<=40; attempt++))
do
    if ! kubectl get pv \
        -o jsonpath='{range .items[*]}{.spec.claimRef.namespace}{"\n"}{end}' \
        2>/dev/null | grep -qx "${NAMESPACE}"
    then
        break
    fi
    sleep 3
done

if kubectl get pv \
    -o jsonpath='{range .items[*]}{.spec.claimRef.namespace}{"\n"}{end}' \
    2>/dev/null | grep -qx "${NAMESPACE}"
then
    echo "[FAIL] Persistent volumes of ${NAMESPACE} are still present."
    exit 1
fi

echo "[PASS] Persistent volumes removed."

###############################################################################
# STEP 4
###############################################################################

echo
echo "[4/4] Removing local deployment state..."

rm -f "${RUNTIME_DIR}/deployment.json"

echo "[PASS] Deployment state removed."

echo
echo "=================================================="
echo " MAXDB DESTROY COMPLETE"
echo "=================================================="
echo
echo "[PASS] MaxDB Kubernetes platform removed."
echo
