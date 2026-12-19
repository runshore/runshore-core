#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

cd "${ROOT_DIR}"

[[ -f "${ROOT_DIR}/shared/env/platform.env" ]] &&
    source "${ROOT_DIR}/shared/env/platform.env"

[[ -f "${ROOT_DIR}/shared/env/newrelic.env" ]] &&
    source "${ROOT_DIR}/shared/env/newrelic.env"

NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
RELEASE="${NEWRELIC_RELEASE:-newrelic-bundle}"
SECRET="${NEWRELIC_LICENSE_SECRET:-newrelic-license}"
TIMEOUT="${NEWRELIC_VALIDATE_TIMEOUT:-600s}"

echo
echo "=================================================="
echo " VALIDATE NEW RELIC PLATFORM"
echo "=================================================="

echo
echo "[STEP 1] Validate tooling and Kubernetes API"

for command_name in kubectl helm python3
do
    command -v "${command_name}" >/dev/null 2>&1 || {
        echo "[ERROR] ${command_name} unavailable"
        exit 1
    }
done

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Kubernetes API reachable"

echo
echo "[STEP 2] Validate namespace"

kubectl get namespace "${NAMESPACE}" >/dev/null

PHASE="$(
    kubectl get namespace "${NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

if [[ "${PHASE}" != "Active" ]]
then
    echo "[ERROR] Namespace state: ${PHASE}"
    exit 1
fi

echo "[OK] Namespace active"

echo
echo "[STEP 3] Validate Helm release"

helm status "${RELEASE}" \
    -n "${NAMESPACE}" >/dev/null

HELM_STATUS="$(
    helm status "${RELEASE}" \
        -n "${NAMESPACE}" \
        -o json |
    python3 -c \
        'import json,sys; print(json.load(sys.stdin)["info"]["status"])'
)"

if [[ "${HELM_STATUS}" != "deployed" ]]
then
    echo "[ERROR] Helm release state: ${HELM_STATUS}"
    exit 1
fi

echo "[OK] Helm release deployed"

echo
echo "[STEP 4] Validate license secret"

kubectl get secret "${SECRET}" \
    -n "${NAMESPACE}" >/dev/null

echo "[OK] License secret available"

echo
echo "[STEP 5] Validate deployments"

DEPLOYMENTS="$(
    kubectl get deployment \
        -n "${NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
)"

if [[ -z "${DEPLOYMENTS}" ]]
then
    echo "[ERROR] No New Relic deployments discovered"
    exit 1
fi

DEPLOYMENT_COUNT=0

while IFS= read -r deployment
do
    [[ -n "${deployment}" ]] || continue

    kubectl rollout status \
        "deployment/${deployment}" \
        -n "${NAMESPACE}" \
        --timeout="${TIMEOUT}"

    DEPLOYMENT_COUNT=$((DEPLOYMENT_COUNT + 1))
done <<< "${DEPLOYMENTS}"

echo "[OK] New Relic deployments ready"

echo
echo "[STEP 6] Validate daemonsets"

DAEMONSETS="$(
    kubectl get daemonset \
        -n "${NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
)"

if [[ -z "${DAEMONSETS}" ]]
then
    echo "[ERROR] No New Relic daemonsets discovered"
    exit 1
fi

DAEMONSET_COUNT=0

while IFS= read -r daemonset
do
    [[ -n "${daemonset}" ]] || continue

    kubectl rollout status \
        "daemonset/${daemonset}" \
        -n "${NAMESPACE}" \
        --timeout="${TIMEOUT}"

    DAEMONSET_COUNT=$((DAEMONSET_COUNT + 1))
done <<< "${DAEMONSETS}"

echo "[OK] New Relic daemonsets ready"

echo
echo "[STEP 7] Validate pod readiness"

TOTAL="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        --no-headers |
    grep -c . || true
)"

READY="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -o json |
    python3 -c '
import json
import sys

data = json.load(sys.stdin)
ready = 0

for pod in data["items"]:
    conditions = pod.get("status", {}).get("conditions", [])

    if any(
        condition.get("type") == "Ready"
        and condition.get("status") == "True"
        for condition in conditions
    ):
        ready += 1

print(ready)
'
)"

if (( TOTAL == 0 ))
then
    echo "[ERROR] No New Relic pods discovered"
    exit 1
fi

if (( READY != TOTAL ))
then
    echo "[ERROR] New Relic pods ready ${READY}/${TOTAL}"
    kubectl get pods -n "${NAMESPACE}" -o wide
    exit 1
fi

echo "[OK] New Relic pods ready ${READY}/${TOTAL}"

echo
echo "[STEP 8] Validate the licence key is accepted"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/../../../lib/credential_checks.sh"
check_newrelic_license_k8s "${NAMESPACE}" || exit 1

echo
echo "=================================================="
echo " VALIDATE NEW RELIC PLATFORM COMPLETE"
echo "=================================================="

echo
echo "=================================================="
echo " SCORECARD — New Relic platform validation"
echo "=================================================="
echo
printf "%-22s %-30s %s\n" "CHECK" "DETAIL" "RESULT"
printf "%-22s %-30s %s\n" "----------------------" "------------------------------" "------"
printf "%-22s %-30s %s\n" "Kubernetes API"    "reachable"                         "PASS"
printf "%-22s %-30s %s\n" "Namespace"         "${NAMESPACE} (Active)"             "PASS"
printf "%-22s %-30s %s\n" "Helm release"      "${RELEASE} (deployed)"             "PASS"
printf "%-22s %-30s %s\n" "License secret"    "${SECRET}"                         "PASS"
printf "%-22s %-30s %s\n" "Deployments"       "${DEPLOYMENT_COUNT} rolled out"    "PASS"
printf "%-22s %-30s %s\n" "DaemonSets"        "${DAEMONSET_COUNT} rolled out"     "PASS"
printf "%-22s %-30s %s\n" "Pod readiness"     "${READY}/${TOTAL} ready"           "PASS"
printf "%-22s %-30s %s\n" "Licence key"       "accepted by New Relic"             "PASS"
echo
