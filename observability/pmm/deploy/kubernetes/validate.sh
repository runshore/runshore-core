#!/usr/bin/env bash

set -Eeuo pipefail

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/pmm.env"

echo
echo "=================================================="
echo " VALIDATE PMM PLATFORM"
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

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Kubernetes reachable"

echo
echo "[STEP 2] Validate namespace"

kubectl get namespace "${PMM_NAMESPACE}" >/dev/null

echo "[OK] Namespace present"

echo
echo "[STEP 3] Validate Helm release"

helm status \
    "${PMM_HELM_RELEASE}" \
    -n "${PMM_NAMESPACE}" >/dev/null

echo "[OK] Helm release deployed"

echo
echo "[STEP 4] Validate StatefulSets"

kubectl get statefulset \
    -n "${PMM_NAMESPACE}"

kubectl rollout status \
    statefulset/"${PMM_HELM_RELEASE}" \
    -n "${PMM_NAMESPACE}" \
    --timeout=300s

echo "[OK] StatefulSet ready"

echo
echo "[STEP 5] Validate Services"

kubectl get svc \
    -n "${PMM_NAMESPACE}"

echo "[OK] Services available"

echo
echo "[STEP 6] Validate PVC"

kubectl get pvc \
    -n "${PMM_NAMESPACE}"

echo "[OK] PVC present"

echo
echo "[STEP 7] Validate Pods"

TOTAL=$(
kubectl get pods \
-n "${PMM_NAMESPACE}" \
--no-headers | wc -l | tr -d ' '
)

# Was comparing $2 (READY column, e.g. "1/1") against $3 (STATUS column,
# e.g. "Running") -- never equal, so this always reported 0 ready
# regardless of actual pod state. Confirmed live: a genuinely healthy
# pmm-0 1/1 Running pod still failed this check. Fixed to split the
# READY field on "/" and compare its own two halves against each other.
READY=$(
kubectl get pods \
-n "${PMM_NAMESPACE}" \
--no-headers \
| awk '{split($2,a,"/"); if (a[1]==a[2]) count++} END{print count+0}'
)

if [[ "${TOTAL}" -eq 0 ]]
then
    echo "[ERROR] No PMM pods found"
    exit 1
fi

if [[ "${READY}" -ne "${TOTAL}" ]]
then
    echo "[ERROR] PMM pods Ready ${READY}/${TOTAL}"
    kubectl get pods -n "${PMM_NAMESPACE}" -o wide
    exit 1
fi

echo "[OK] Pods Ready ${READY}/${TOTAL}"

echo
echo "[STEP 7b] Validate the PMM token from ADMIN is accepted"
# dbplat-pmm-token: no token in ADMIN, or PMM rejects it -> make one through the PMM API
SCOPE="${SCOPE:-kubernetes}" PMM_NAMESPACE="${PMM_NAMESPACE}" \
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/ensure_token.sh" || true
# dbplat-pmm-token-fresh: a token just made is in ADMIN; the environment still holds the old copy
unset PMM_SERVER_TOKEN
# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/credential_checks.sh"
check_pmm_token_k8s "${PMM_NAMESPACE}" "${PMM_HELM_RELEASE}-0" || exit 1

echo
echo "[STEP 8] Evidence"

helm list -n "${PMM_NAMESPACE}"

echo

kubectl get pods -n "${PMM_NAMESPACE}" -o wide

echo

kubectl get svc -n "${PMM_NAMESPACE}"

echo

kubectl get pvc -n "${PMM_NAMESPACE}"

echo
echo "=================================================="
echo " PMM VALIDATION SUCCESS"
echo "=================================================="
