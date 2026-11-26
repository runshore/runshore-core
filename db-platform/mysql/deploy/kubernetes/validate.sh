#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"

# dbplat-disk-check: VALIDATE fails if a Kubernetes node disk is almost full
source "${ROOT_DIR}/platform/lib/k8s_disk_check.sh"
dbplat_check_node_disk || { echo "[FAIL] Kubernetes node disk almost full -- see above"; exit 1; }

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/mysql.env"

MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"

pass() {
    printf "[PASS] %s\n" "$1"
}

fail() {
    printf "[FAIL] %s\n" "$1"
    exit 1
}

skip() {
    printf "[SKIP] %s\n" "$1"
    exit 0
}

echo
echo "======================================"
echo " MYSQL PLATFORM VALIDATION"
echo "======================================"

###############################################################################
# PRE-VALIDATION GUARD
#
# Validation is only meaningful when MySQL is actually deployed.
#
# Not deployed:
#   - namespace missing
#   - PXC custom resource missing
#
# In those cases validation is intentionally skipped with exit 0 so that
# validating an unselected / stopped database platform does not appear as
# an infrastructure failure.
#
# If the PXC resource exists, MySQL is considered deployed and the normal
# validation stages below are allowed to report health/readiness failures.
###############################################################################

echo
echo "[GUARD] Checking whether MySQL is deployed..."

command -v kubectl >/dev/null 2>&1 || fail "kubectl not installed"

kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null \
    || fail "Kubernetes API unavailable"

if ! kubectl get namespace "${MYSQL_NAMESPACE}" \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null 2>&1; then
    skip "MySQL namespace ${MYSQL_NAMESPACE} is not present; MySQL is not deployed"
fi

PXC_NAMES="$(
    kubectl get pxc \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
        --request-timeout="${REQUEST_TIMEOUT}" \
        2>/dev/null || true
)"

if [[ -z "${PXC_NAMES}" ]]; then
    skip "No PXC cluster is deployed in namespace ${MYSQL_NAMESPACE}"
fi

PXC_NAME="$(printf '%s\n' "${PXC_NAMES}" | head -n 1)"

echo "[GUARD] MySQL deployment found: ${PXC_NAME}"
echo

echo "[1/7] Validating prerequisites..."

pass "Prerequisites validated"

echo
echo "[2/7] Validating PXC Operator..."

kubectl get deployment pxc-operator \
    -n "${MYSQL_NAMESPACE}" \
    --request-timeout="${REQUEST_TIMEOUT}" >/dev/null 2>&1 \
    || fail "pxc-operator deployment missing"

kubectl rollout status \
    deployment/pxc-operator \
    -n "${MYSQL_NAMESPACE}" \
    --timeout=180s >/dev/null \
    || fail "PXC operator not ready"

pass "PXC operator ready"

# dbplat-pxc-crversion: a crVersion/operator mismatch silently disables
# automatic recovery from a full-cluster crash (e.g. after Kubernetes restarts)
_pxc_op_ver="$(kubectl get deployment pxc-operator -n "${MYSQL_NAMESPACE}" \
    -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null | sed -n 's/.*:\([0-9][0-9.]*\)$/\1/p' || true)"
_pxc_cr_ver="$(kubectl get pxc "${PXC_CLUSTER_NAME:-pxc-db}" -n "${MYSQL_NAMESPACE}" \
    -o jsonpath='{.spec.crVersion}' 2>/dev/null || true)"
if [[ -n "${_pxc_op_ver}" && -n "${_pxc_cr_ver}" && "${_pxc_op_ver}" != "${_pxc_cr_ver}" ]]; then
    fail "PXC crVersion ${_pxc_cr_ver} does not match the operator ${_pxc_op_ver} -- automatic crash recovery cannot work. DEPLOY MySQL again to align them."
fi
pass "PXC crVersion matches the operator (${_pxc_op_ver:-unknown})"

echo
echo "[3/7] Validating PXC Custom Resource..."

PXC_COUNT="$(
    kubectl get pxc \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.items[*].metadata.name}' \
        --request-timeout="${REQUEST_TIMEOUT}" \
        2>/dev/null | wc -w | tr -d ' '
)"

if [[ "${PXC_COUNT}" -eq 0 ]]; then
    fail "No PXC cluster found in namespace ${MYSQL_NAMESPACE} -- MySQL deployment disappeared"
fi

pass "PXC cluster found: ${PXC_NAME}"

# dbplat-cr-state: the operator's own verdict must be "ready" -- the same rule as
# PostgreSQL ("Cluster in healthy state") and MongoDB (psmdb "ready"). Waits up to
# MYSQL_STATE_TIMEOUT seconds (180) while it is still initializing.
STATE_TIMEOUT="${MYSQL_STATE_TIMEOUT:-180}"
STATE_START="${SECONDS}"
while true; do
    CR_STATE="$(kubectl get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.state}' --request-timeout="${REQUEST_TIMEOUT}" 2>/dev/null || true)"
    [[ "${CR_STATE}" == "ready" ]] && break
    if (( SECONDS - STATE_START >= STATE_TIMEOUT )); then
        CR_MSG="$(kubectl get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" \
            -o jsonpath='{.status.messages}' 2>/dev/null || true)"
        [[ -n "${CR_MSG}" ]] && echo "        operator messages: ${CR_MSG}"
        fail "PXC cluster ${PXC_NAME} state is '${CR_STATE:-unknown}', not ready (waited ${STATE_TIMEOUT} s)"
    fi
    echo "[INFO] PXC cluster state: ${CR_STATE:-unknown} -- waiting for ready"
    sleep 10
done
pass "PXC cluster state: ready"

echo
echo "[4/7] Validating Pods..."

kubectl wait \
    --for=condition=Ready \
    pod \
    -l app.kubernetes.io/component=pxc \
    -l app.kubernetes.io/instance="${PXC_NAME}" \
    -n "${MYSQL_NAMESPACE}" \
    --timeout=300s >/dev/null \
    || fail "PXC pods not Ready"

pass "PXC pods Ready"

echo
echo "[5/7] Validating Services..."

for svc in \
    "${PXC_NAME}-pxc" \
    "${PXC_NAME}-haproxy"
do
    kubectl get svc "${svc}" \
        -n "${MYSQL_NAMESPACE}" \
        --request-timeout="${REQUEST_TIMEOUT}" >/dev/null 2>&1 \
        || fail "Missing service ${svc}"
done

pass "Services validated"

echo
echo "[6/7] Validating Storage..."

kubectl get pvc \
    -n "${MYSQL_NAMESPACE}" \
    --request-timeout="${REQUEST_TIMEOUT}" >/dev/null 2>&1 \
    || fail "No PVCs found"

BOUND="$(
    kubectl get pvc \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{range .items[*]}{.status.phase}{" "}{end}' \
        --request-timeout="${REQUEST_TIMEOUT}"
)"

echo "${BOUND}" | grep -q Bound \
    || fail "PVCs not Bound"

pass "Storage validated"

echo
echo "[7/7] Evidence"

echo
echo "PXC Cluster"
kubectl get pxc -n "${MYSQL_NAMESPACE}"

echo
echo "Pods"
kubectl get pods -n "${MYSQL_NAMESPACE}"

echo
echo "PVCs"
kubectl get pvc -n "${MYSQL_NAMESPACE}"

echo
echo "Services"
kubectl get svc -n "${MYSQL_NAMESPACE}"

echo
echo "======================================"
echo " MYSQL PLATFORM VALIDATION PASSED"
echo "======================================"
