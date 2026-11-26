#!/usr/bin/env bash

set -Eeuo pipefail

__DESTROY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
source "${__DESTROY_ROOT}/shared/lib/idempotent_destroy.sh"
stop_workload_if_present "${__DESTROY_ROOT}" postgres kubernetes || exit 1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
CNPG_RESOURCE="clusters.postgresql.cnpg.io"
CNPG_HELM_RELEASE="cnpg"
CNPG_NAMESPACE="cnpg-system"

echo
echo "=================================================="
echo " POSTGRES PLATFORM DESTROY"
echo "=================================================="

command -v kubectl >/dev/null
command -v helm >/dev/null

echo
echo "[STEP 1] Validate Kubernetes API"

if ! kubectl get --raw='/readyz' --request-timeout=10s >/dev/null 2>&1
then
    echo "[INFO] Kubernetes API unavailable"
    echo "[OK] Kubernetes platform already absent"
    exit 0
fi

echo "[OK] Kubernetes API reachable"

echo
echo "[STEP 2] Remove PostgreSQL clusters"

if kubectl get crd "${CNPG_RESOURCE}" >/dev/null 2>&1
then
    CLUSTERS="$(
        kubectl get "${CNPG_RESOURCE}" -A \
        -o jsonpath='{range .items[*]}{.metadata.namespace}{"|"}{.metadata.name}{"\n"}{end}'
    )"

    while IFS='|' read -r NS NAME
    do
        [[ -n "${NAME}" ]] || continue

        echo "[INFO] Deleting ${NS}/${NAME}"

        kubectl delete "${CNPG_RESOURCE}" "${NAME}" \
            -n "${NS}" \
            --wait=false \
            --ignore-not-found=true
    done <<< "${CLUSTERS}"

    echo "[INFO] Waiting for PostgreSQL clusters to terminate"

    ELAPSED=0

    while true
    do
        REMAINING="$(
            kubectl get "${CNPG_RESOURCE}" -A \
                --no-headers 2>/dev/null || true
        )"

        if [[ -z "${REMAINING//[[:space:]]/}" ]]
        then
            echo "[OK] All PostgreSQL clusters removed"
            break
        fi

        if (( ELAPSED >= 120 ))
        then
            echo "[ERROR] PostgreSQL clusters still exist after ${ELAPSED}s"
            echo "${REMAINING}"
            exit 1
        fi

        echo "[INFO] PostgreSQL clusters still terminating (${ELAPSED}s)"
        sleep 5
        ELAPSED=$((ELAPSED + 5))
    done
else
    echo "[OK] CNPG CRD absent"
fi

echo
# >>> dbplat-pg-wait-pods >>>
# Deleting a Cluster removes it at once, but its pods keep shutting down in the
# background. DESTROY is only done when they are gone, so a DEPLOY straight after
# cannot collide with them.
echo "[INFO] Waiting for PostgreSQL pods to stop"
_dbplat_t="${POSTGRES_POD_STOP_TIMEOUT:-300}"; _dbplat_e=0
while :; do
    _dbplat_left="$(kubectl get pods -A -l cnpg.io/cluster --no-headers 2>/dev/null | awk 'NF{printf "%s ", $2}')"
    if [[ -z "${_dbplat_left// /}" ]]; then echo "[OK] PostgreSQL pods stopped (${_dbplat_e}s)"; break; fi
    if (( _dbplat_e >= _dbplat_t )); then
        echo "[WARN] Still stopping after ${_dbplat_e}s: ${_dbplat_left}-- forcing"
        kubectl delete pods -A -l cnpg.io/cluster --grace-period=0 --force --ignore-not-found=true >/dev/null 2>&1 || true
        sleep 5; break
    fi
    if (( _dbplat_e % 15 == 0 )); then echo "[INFO] Still stopping: ${_dbplat_left}(${_dbplat_e}s)"; fi
    sleep 5; _dbplat_e=$((_dbplat_e + 5))
done
# <<< dbplat-pg-wait-pods <<<

echo "[STEP 3] Remove CloudNativePG operator"

echo "[INFO] PostgreSQL platform owns the CloudNativePG operator"
echo "[INFO] Uninstalling Helm release ${CNPG_HELM_RELEASE}"

if helm status "${CNPG_HELM_RELEASE}" -n "${CNPG_NAMESPACE}" >/dev/null 2>&1
then
    helm uninstall "${CNPG_HELM_RELEASE}" \
        -n "${CNPG_NAMESPACE}"
else
    echo "[OK] CloudNativePG Helm release already absent"
fi

echo "[INFO] Removing ${CNPG_NAMESPACE} namespace"

kubectl delete namespace "${CNPG_NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

ELAPSED=0

while kubectl get namespace "${CNPG_NAMESPACE}" >/dev/null 2>&1
do
    if (( ELAPSED >= 120 ))
    then
        echo "[ERROR] CNPG operator namespace removal timed out after ${ELAPSED}s"
        exit 1
    fi

    echo "[INFO] Waiting for ${CNPG_NAMESPACE} namespace removal (${ELAPSED}s)"
    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

echo "[OK] CloudNativePG operator removed"

echo
echo "[STEP 4] Remove PostgreSQL namespace"

kubectl delete namespace "${NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

ELAPSED=0

while kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
do
    if (( ELAPSED >= ${POSTGRES_NAMESPACE_TIMEOUT:-180} ))   # dbplat-pg-ns-wait
    then
        echo "[ERROR] PostgreSQL namespace still exists after ${ELAPSED}s"
        kubectl get all,pvc -n "${NAMESPACE}" 2>/dev/null || true
        exit 1
    fi

    echo "[INFO] Waiting for namespace removal (${ELAPSED}s)"
    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

echo "[OK] PostgreSQL namespace removed"

echo
echo "=================================================="
echo " POSTGRES PLATFORM DESTROY COMPLETE"
echo "=================================================="
