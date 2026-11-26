#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

ENV_FILE="${ROOT_DIR}/shared/env/splunk.env"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ENV_FILE}"

READY_TIMEOUT="${SPLUNK_READY_TIMEOUT:-180s}"

echo
echo "=================================================="
echo " VALIDATE SPLUNK"
echo "=================================================="

echo
echo "[STEP 1] Validate namespace"

kubectl get namespace "${SPLUNK_NAMESPACE}" >/dev/null || {
    echo "[ERROR] Namespace ${SPLUNK_NAMESPACE} not found"
    exit 1
}

echo "[OK] Namespace present"

# Confirmed live: this validation previously only ran kubectl get
# pods/daemonsets/deployments to DISPLAY status, then unconditionally
# printed "[OK] Splunk validation complete" regardless of what that
# output actually showed -- a deploy where every single pod was in
# ErrImagePull/ImagePullBackOff was reported as a successful
# deployment. Genuinely wait for and check real readiness instead.

echo
echo "[STEP 2] Wait for DaemonSets to become ready"

DAEMONSETS="$(kubectl get daemonsets -n "${SPLUNK_NAMESPACE}" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || true)"

if [[ -z "${DAEMONSETS}" ]]; then
    echo "[WARN] No DaemonSets found in ${SPLUNK_NAMESPACE}"
else
    for ds in ${DAEMONSETS}; do
        echo "[INFO] Waiting for daemonset/${ds}"
        if ! kubectl rollout status "daemonset/${ds}" -n "${SPLUNK_NAMESPACE}" --timeout="${READY_TIMEOUT}"; then
            echo "[ERROR] daemonset/${ds} did not become ready within ${READY_TIMEOUT}"
            kubectl get pods -n "${SPLUNK_NAMESPACE}" -l "app=${ds}" -o wide || true
            exit 1
        fi
    done
    echo "[OK] All DaemonSets ready"
fi

echo
echo "[STEP 3] Wait for Deployments to become ready"

DEPLOYMENTS="$(kubectl get deployments -n "${SPLUNK_NAMESPACE}" -o jsonpath='{.items[*].metadata.name}' 2>/dev/null || true)"

if [[ -z "${DEPLOYMENTS}" ]]; then
    echo "[WARN] No Deployments found in ${SPLUNK_NAMESPACE}"
else
    for dep in ${DEPLOYMENTS}; do
        echo "[INFO] Waiting for deployment/${dep}"
        if ! kubectl rollout status "deployment/${dep}" -n "${SPLUNK_NAMESPACE}" --timeout="${READY_TIMEOUT}"; then
            echo "[ERROR] deployment/${dep} did not become ready within ${READY_TIMEOUT}"
            kubectl get pods -n "${SPLUNK_NAMESPACE}" -l "app=${dep}" -o wide || true
            exit 1
        fi
    done
    echo "[OK] All Deployments ready"
fi

echo
echo "[STEP 4] Verify no pods are in a failed/backoff state"

FAILED_PODS="$(
    kubectl get pods -n "${SPLUNK_NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[*].state.waiting.reason}{"\n"}{end}' 2>/dev/null |
    grep -E "ErrImagePull|ImagePullBackOff|CrashLoopBackOff" || true
)"

if [[ -n "${FAILED_PODS}" ]]; then
    echo "[ERROR] One or more pods are in a failed state:"
    echo "${FAILED_PODS}"
    echo
    kubectl get pods -n "${SPLUNK_NAMESPACE}" -o wide
    exit 1
fi

echo "[OK] No pods in a failed state"

echo
echo "[STEP 4b] Validate Splunk accepts a HEC test event"
# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/credential_checks.sh"
check_splunk_hec_k8s "${SPLUNK_NAMESPACE}" || exit 1

echo
echo "[STEP 5] Evidence"

kubectl get pods -n "${SPLUNK_NAMESPACE}" -o wide
kubectl get daemonsets -n "${SPLUNK_NAMESPACE}"
kubectl get deployments -n "${SPLUNK_NAMESPACE}"

echo
echo "[OK] Splunk validation complete"
