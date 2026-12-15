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

# CloudNativePG operator's own Helm release/namespace -- confirmed from
# actual deploy logs this session ("Release "cnpg" has been upgraded",
# "NAMESPACE: cnpg-system"), same values deploy_cnpg_operator.sh installs.
CNPG_HELM_RELEASE="cnpg"
CNPG_NAMESPACE="cnpg-system"

echo
echo "=================================================="
echo " POSTGRES PLATFORM DESTROY-ALL (including operator)"
echo "=================================================="
echo
echo "[WARN] This removes the CloudNativePG operator itself, not just"
echo "[WARN] this Postgres instance. Any OTHER PostgreSQL clusters this"
echo "[WARN] operator manages elsewhere in the cluster will be affected."
echo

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
else
    echo "[OK] CNPG CRD absent"
fi

echo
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
# runshore-barman-plugin-v1: the Barman Cloud Plugin lives next to the operator; remove it first.
# cert-manager is a cluster-wide service other tools can use, so it is kept.
if helm status barman-cloud -n "${CNPG_NAMESPACE}" >/dev/null 2>&1
then
    echo "[INFO] Uninstalling Helm release barman-cloud (namespace ${CNPG_NAMESPACE})"
    helm uninstall barman-cloud -n "${CNPG_NAMESPACE}"
else
    echo "[OK] Barman Cloud Plugin Helm release not present"
fi
# The one real difference from destroy.sh: instead of preserving the
# operator as shared infrastructure, actually uninstall it. Confirmed
# release name/namespace from real deploy logs this session.

if helm status "${CNPG_HELM_RELEASE}" -n "${CNPG_NAMESPACE}" >/dev/null 2>&1
then
    echo "[INFO] Uninstalling Helm release ${CNPG_HELM_RELEASE} (namespace ${CNPG_NAMESPACE})"
    helm uninstall "${CNPG_HELM_RELEASE}" -n "${CNPG_NAMESPACE}"
else
    echo "[OK] CloudNativePG Helm release not present"
fi

echo "[INFO] Removing ${CNPG_NAMESPACE} namespace"
kubectl delete namespace "${CNPG_NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

ELAPSED=0
while kubectl get namespace "${CNPG_NAMESPACE}" >/dev/null 2>&1
do
    if (( ELAPSED >= 30 ))
    then
        echo "[WARN] ${CNPG_NAMESPACE} namespace still terminating"
        break
    fi
    echo "[INFO] Waiting for ${CNPG_NAMESPACE} namespace removal (${ELAPSED}s)"
    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

echo "[OK] Operator removed"

echo
echo "[STEP 4] Remove PostgreSQL namespace"

kubectl delete namespace "${NAMESPACE}" \
    --ignore-not-found=true \
    --wait=false

ELAPSED=0
while kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
do
    if (( ELAPSED >= 30 ))
    then
        echo "[WARN] Namespace still terminating"
        break
    fi
    echo "[INFO] Waiting for namespace removal (${ELAPSED}s)"
    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

echo
echo "=================================================="
echo " POSTGRES PLATFORM DESTROY-ALL COMPLETE"
echo "=================================================="
