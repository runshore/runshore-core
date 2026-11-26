#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

[[ -f "${ROOT_DIR}/shared/env/platform.env" ]] && \
    source "${ROOT_DIR}/shared/env/platform.env"

[[ -f "${ROOT_DIR}/shared/env/newrelic.env" ]] && \
    source "${ROOT_DIR}/shared/env/newrelic.env"

NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
RELEASE="${NEWRELIC_RELEASE:-newrelic-bundle}"
TIMEOUT="${NEWRELIC_DESTROY_TIMEOUT:-300s}"

echo
echo "=================================================="
echo " DESTROY NEW RELIC PLATFORM"
echo "=================================================="

echo
echo "[STEP 1] Validate prerequisites"

for command_name in kubectl helm
do
    command -v "${command_name}" >/dev/null 2>&1 || {
        echo "[ERROR] ${command_name} unavailable"
        exit 1
    }
done

if ! kubectl get --raw='/readyz' --request-timeout=10s >/dev/null 2>&1
then
    echo "[INFO] Kubernetes API unavailable"
    echo "[OK] Nothing to destroy"
    exit 0
fi

echo "[OK] Kubernetes reachable"

echo
echo "[STEP 2] Remove Helm release"

if helm status "${RELEASE}" -n "${NAMESPACE}" >/dev/null 2>&1
then
    helm uninstall "${RELEASE}" \
        -n "${NAMESPACE}" \
        --wait

    echo "[OK] Helm release removed"
else
    echo "[OK] Helm release already absent"
fi

echo
echo "[STEP 3] Remove namespace"

if kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    kubectl delete namespace "${NAMESPACE}" \
        --wait=false

    echo "[INFO] Waiting for namespace removal..."

    ELAPSED=0

    while kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
    do
        if (( ELAPSED >= 120 ))
        then
            echo "[WARN] Namespace still terminating"
            break
        fi

        sleep 5
        ELAPSED=$((ELAPSED+5))
    done

    if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
    then
        echo "[OK] Namespace removed"
    fi
else
    echo "[OK] Namespace already absent"
fi

echo
echo "[STEP 4] Validate removal"

if helm list -A | grep -q "^${RELEASE}[[:space:]]"
then
    echo "[ERROR] Helm release still exists"
    exit 1
fi

if kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[ERROR] Namespace still exists"
    exit 1
fi

echo "[OK] New Relic platform removed"

echo
echo "=================================================="
echo " NEW RELIC PLATFORM DESTROY COMPLETE"
echo "=================================================="
