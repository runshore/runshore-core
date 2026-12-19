#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
PXC_NAME="${PXC_CLUSTER_NAME}"

log() {
    echo "[INFO] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

log "=================================================="
log " MYSQL PXC KUBERNETES VALIDATION"
log "=================================================="
log "Namespace : ${NAMESPACE}"
log "Cluster   : ${PXC_NAME}"
log ""

###############################################################################
# Kubernetes
###############################################################################

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is not installed"

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "Namespace '${NAMESPACE}' does not exist"

log "[OK] Namespace exists"

###############################################################################
# PXC CR
###############################################################################

kubectl get pxc "${PXC_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "PXC '${PXC_NAME}' does not exist"

log "[OK] PXC resource exists"

###############################################################################
# Operator
###############################################################################

OPERATOR_DEPLOYMENT="$(
    kubectl get deployments \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/name=percona-xtradb-cluster-operator" \
        -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true
)"

if [[ -z "${OPERATOR_DEPLOYMENT}" ]]; then
    OPERATOR_DEPLOYMENT="$(
        kubectl get deployments \
            -n "${NAMESPACE}" \
            -o name 2>/dev/null |
        grep 'percona-xtradb-cluster-operator' |
        head -n 1 |
        sed 's#deployment.apps/##' || true
    )"
fi

[[ -n "${OPERATOR_DEPLOYMENT}" ]] ||
    fail "PXC Operator deployment not found"

log "[OK] PXC Operator found: ${OPERATOR_DEPLOYMENT}"

OPERATOR_READY="$(
    kubectl get deployment \
        "${OPERATOR_DEPLOYMENT}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo 0
)"

OPERATOR_READY="${OPERATOR_READY:-0}"

[[ "${OPERATOR_READY}" -ge 1 ]] ||
    fail "PXC Operator is not ready"

log "[OK] PXC Operator is ready"

###############################################################################
# PXC readiness
###############################################################################

log ""
log "[INFO] Checking PXC readiness"

PXC_STATE="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.state}' 2>/dev/null || true
)"

if [[ "${PXC_STATE}" != "ready" ]]; then
    log "[WARN] PXC state: ${PXC_STATE:-unknown}"
fi

###############################################################################
# PXC pods
###############################################################################

log ""
log "[INFO] Checking PXC pods"

PXC_PODS="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc,app.kubernetes.io/instance=${PXC_NAME}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.phase}{" "}{.status.containerStatuses[0].ready}{"\n"}{end}' |
    sed '/^$/d'
)"

[[ -n "${PXC_PODS}" ]] ||
    fail "No PXC pods found"

printf '%s\n' "${PXC_PODS}"

PXC_READY_COUNT="$(
    printf '%s\n' "${PXC_PODS}" |
    awk '$2 == "Running" && $3 == "true" {count++} END {print count+0}'
)"

EXPECTED_PXC_SIZE="${PXC_SIZE:-3}"

[[ "${PXC_READY_COUNT}" -eq "${EXPECTED_PXC_SIZE}" ]] ||
    fail "Expected ${EXPECTED_PXC_SIZE} ready PXC pods, found ${PXC_READY_COUNT}"

log "[OK] ${PXC_READY_COUNT}/${EXPECTED_PXC_SIZE} PXC pods ready"

###############################################################################
# HAProxy
###############################################################################

log ""
log "[INFO] Checking HAProxy"

HAPROXY_PODS="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/component=haproxy,app.kubernetes.io/instance=${PXC_NAME}" \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.phase}{" "}{.status.containerStatuses[0].ready}{"\n"}{end}' |
    sed '/^$/d'
)"

[[ -n "${HAPROXY_PODS}" ]] ||
    fail "No HAProxy pods found"

printf '%s\n' "${HAPROXY_PODS}"

HAPROXY_READY_COUNT="$(
    printf '%s\n' "${HAPROXY_PODS}" |
    awk '$2 == "Running" && $3 == "true" {count++} END {print count+0}'
)"

EXPECTED_HAPROXY_SIZE="${HAPROXY_SIZE:-2}"

[[ "${HAPROXY_READY_COUNT}" -eq "${EXPECTED_HAPROXY_SIZE}" ]] ||
    fail "Expected ${EXPECTED_HAPROXY_SIZE} ready HAProxy pods, found ${HAPROXY_READY_COUNT}"

log "[OK] ${HAPROXY_READY_COUNT}/${EXPECTED_HAPROXY_SIZE} HAProxy pods ready"

###############################################################################
# Services
###############################################################################

log ""
log "[INFO] Checking PXC services"

kubectl get service \
    "${PXC_NAME}-haproxy" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "HAProxy service '${PXC_NAME}-haproxy' does not exist"

log "[OK] HAProxy service exists"

###############################################################################
# PVCs
###############################################################################

log ""
log "[INFO] Checking PXC PVCs"

PXC_PVC_COUNT="$(
    kubectl get pvc \
        -n "${NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc,app.kubernetes.io/instance=${PXC_NAME}" \
        --no-headers 2>/dev/null |
    wc -l |
    tr -d ' '
)"

PXC_PVC_COUNT="${PXC_PVC_COUNT:-0}"

[[ "${PXC_PVC_COUNT}" -ge "${EXPECTED_PXC_SIZE}" ]] ||
    fail "Expected at least ${EXPECTED_PXC_SIZE} PXC PVCs, found ${PXC_PVC_COUNT}"

log "[OK] PXC PVCs present: ${PXC_PVC_COUNT}"

###############################################################################
# Final state
###############################################################################

log ""
log "=================================================="
log " MYSQL PXC KUBERNETES VALIDATION PASSED"
log "=================================================="
log ""
log "PXC members : ${PXC_READY_COUNT}/${EXPECTED_PXC_SIZE}"
log "HAProxy     : ${HAPROXY_READY_COUNT}/${EXPECTED_HAPROXY_SIZE}"
log "PVCs        : ${PXC_PVC_COUNT}"
log "Operator    : READY"
log ""
