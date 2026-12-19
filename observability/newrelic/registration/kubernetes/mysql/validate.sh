#!/usr/bin/env bash
#
# Read-only validation of the New Relic MySQL registration (kubernetes).
# Called by the RunShore UI: VALIDATE (registration.go). Changes nothing.
# Checks the resources mysql/register.sh creates and leaves in place.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
MYSQL_NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
PXC_NAME="${PXC_NAME:-pxc-db}"
NR_CONFIGMAP="${NEWRELIC_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NR_DAEMONSET="${NEWRELIC_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"
MYSQL_MONITOR_SECRET="${MYSQL_MONITOR_SECRET:-newrelic-mysql-secret}"
STATE_FILE="${STATE_DIR}/mysql-kubernetes.json"
MYSQL_SERVICE="${PXC_NAME}-haproxy"

echo
echo "=================================================="
echo " VALIDATE MYSQL NEW RELIC REGISTRATION"
echo "=================================================="

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    printf "%-30s %-45s PASS\n" "$1" "$2"
    PASS_COUNT=$((PASS_COUNT + 1))
}

fail() {
    printf "%-30s %-45s FAIL\n" "$1" "$2"
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

echo
printf "%-30s %-45s %s\n" "CHECK" "DETAIL" "RESULT"
printf "%-30s %-45s %s\n" "------------------------------" "---------------------------------------------" "------"

###############################################################################
# Kubernetes API
###############################################################################

if kubectl get --raw='/readyz' >/dev/null 2>&1; then
    pass "Kubernetes API" "reachable"
else
    fail "Kubernetes API" "unreachable"
fi

###############################################################################
# PXC cluster
###############################################################################

PXC_STATE="$(kubectl get pxc "${PXC_NAME}" -n "${MYSQL_NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || true)"
if [[ "${PXC_STATE}" == "ready" ]]; then
    pass "PXC cluster" "${MYSQL_NAMESPACE}/${PXC_NAME} ready"
else
    fail "PXC cluster" "${MYSQL_NAMESPACE}/${PXC_NAME} state '${PXC_STATE:-absent}'"
fi

if kubectl get service "${MYSQL_SERVICE}" -n "${MYSQL_NAMESPACE}" >/dev/null 2>&1; then
    pass "MySQL endpoint" "${MYSQL_SERVICE}"
else
    fail "MySQL endpoint" "${MYSQL_SERVICE} absent"
fi

###############################################################################
# New Relic telemetry secret
###############################################################################

if kubectl get secret "${MYSQL_MONITOR_SECRET}" -n "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1; then
    pass "New Relic secret" "${NEWRELIC_NAMESPACE}/${MYSQL_MONITOR_SECRET}"
else
    fail "New Relic secret" "secret absent"
fi

###############################################################################
# Integration config (key and endpoint only; the password is never printed)
###############################################################################

LIVE_CONFIG="$(kubectl get configmap "${NR_CONFIGMAP}" -n "${NEWRELIC_NAMESPACE}" -o jsonpath='{.data.mysql-config\.yml}' 2>/dev/null || true)"
if [[ -n "${LIVE_CONFIG}" ]]; then
    pass "Integration config" "mysql-config.yml present"
else
    fail "Integration config" "mysql-config.yml absent"
fi
if grep -q 'name: nri-mysql' <<< "${LIVE_CONFIG}"; then
    pass "Integration type" "nri-mysql"
else
    fail "Integration type" "nri-mysql absent"
fi
if grep -q "HOSTNAME: ${MYSQL_SERVICE}\." <<< "${LIVE_CONFIG}"; then
    pass "Configured endpoint" "${MYSQL_SERVICE}"
else
    fail "Configured endpoint" "${MYSQL_SERVICE} absent from config"
fi
LIVE_CONFIG=""

###############################################################################
# New Relic agents
###############################################################################

DESIRED="$(kubectl get daemonset "${NR_DAEMONSET}" -n "${NEWRELIC_NAMESPACE}" -o jsonpath='{.status.desiredNumberScheduled}' 2>/dev/null || true)"
READY="$(kubectl get daemonset "${NR_DAEMONSET}" -n "${NEWRELIC_NAMESPACE}" -o jsonpath='{.status.numberReady}' 2>/dev/null || true)"
if [[ -n "${DESIRED}" && "${DESIRED}" != "0" && "${READY}" == "${DESIRED}" ]]; then
    pass "New Relic agents" "${READY}/${DESIRED} ready"
else
    fail "New Relic agents" "${READY:-0}/${DESIRED:-0} ready"
fi

###############################################################################
# Registration marker (written by register.sh only after it succeeds)
###############################################################################

if [[ -f "${STATE_FILE}" ]] && grep -q '"status": *"REGISTERED"' "${STATE_FILE}"; then
    pass "Registration marker" "mysql-kubernetes.json REGISTERED"
else
    fail "Registration marker" "mysql-kubernetes.json absent or not REGISTERED"
fi

###############################################################################
# Summary
###############################################################################

echo
echo "=================================================="
echo " VALIDATION SUMMARY"
echo "=================================================="
echo
echo "PASS : ${PASS_COUNT}"
echo "FAIL : ${FAIL_COUNT}"

if [[ "${FAIL_COUNT}" -ne 0 ]]; then
    echo
    echo "[ERROR] MySQL New Relic registration validation failed"
    exit 1
fi

echo
echo "[OK] MySQL New Relic registration validated"
echo
