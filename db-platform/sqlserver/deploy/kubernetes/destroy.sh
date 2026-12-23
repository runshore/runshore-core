#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Microsoft SQL Server Kubernetes Destroy
#
# Default:
#   Full SQL Server Kubernetes platform removal, including its data.
#
# Removes:
#   - SQL Server namespace
#   - Deployment, Service, Secret, licence record
#   - Persistent volume claims (data and backup) and their volumes
#
# Does NOT remove:
#   - Kubernetes cluster
#   - Other database platforms
#
# Idempotent: running it when nothing is deployed succeeds and changes nothing.
###############################################################################

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" sqlserver kubernetes || exit 1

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

NAMESPACE="${SQLSERVER_NAMESPACE:-sqlserver}"

RUNTIME_DIR="${ROOT_DIR}/db-platform/sqlserver/runtime"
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
    echo " SQL SERVER KUBERNETES DESTROY FAILED"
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
echo " MICROSOFT SQL SERVER KUBERNETES DESTROY"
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
echo "[2/4] Checking SQL Server namespace..."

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
echo "[3/4] Removing SQL Server Kubernetes platform..."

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
echo " SQL SERVER DESTROY COMPLETE"
echo "=================================================="
echo
echo "[PASS] SQL Server Kubernetes platform removed."
echo
