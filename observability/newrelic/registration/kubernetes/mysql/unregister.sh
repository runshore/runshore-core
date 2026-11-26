#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$({ cd "$(dirname "${BASH_SOURCE[0]}")" && pwd; })"
ROOT_DIR="$({ cd "${SCRIPT_DIR}/../../../../.." && pwd; })"

###############################################################################
# Environment
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
NEWRELIC_CONFIGMAP="${NEWRELIC_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NEWRELIC_DAEMONSET="${NEWRELIC_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

MYSQL_MONITOR_SECRET="${MYSQL_MONITOR_SECRET:-newrelic-mysql-secret}"
MYSQL_CONFIG_KEY="mysql-config.yml"

STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
STATE_FILE="${STATE_DIR}/mysql-kubernetes.json"

ROLLOUT_TIMEOUT="${NEWRELIC_ROLLOUT_TIMEOUT:-180s}"

###############################################################################
# Helpers
###############################################################################

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " UNREGISTER MYSQL FROM NEW RELIC"
echo "=================================================="

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl unavailable"

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null ||
    fail "Kubernetes API unavailable"

# dbplat-obs-destroy-guard: New Relic already destroyed -> nothing of this
# registration is left in the cluster; clear the marker and succeed
if ! kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1
then
    rm -f "${STATE_FILE}"
    echo "[INFO] New Relic namespace already absent: ${NEWRELIC_NAMESPACE}"
    echo "[OK] MySQL registration state cleared"
    echo
    echo "=================================================="
    echo " MYSQL REGISTRATION ABSENT FROM NEW RELIC"
    echo "=================================================="
    echo
    exit 0
fi

echo "[OK] Kubernetes and New Relic available"

###############################################################################
# STEP 2 — Remove registration state marker first
###############################################################################

echo
echo "[STEP 2] Clear MySQL New Relic registration state"

rm -f "${STATE_FILE}"

echo "[OK] MySQL registration state cleared"

###############################################################################
# STEP 3 — Remove MySQL integration configuration
###############################################################################

echo
echo "[STEP 3] Remove MySQL integration configuration"

if kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    CURRENT_CONFIG="$({
        kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
            -n "${NEWRELIC_NAMESPACE}" \
            -o jsonpath='{.data.mysql-config\.yml}' \
            2>/dev/null || true
    })"

    if [[ -n "${CURRENT_CONFIG}" ]]; then
        kubectl patch configmap "${NEWRELIC_CONFIGMAP}" \
            -n "${NEWRELIC_NAMESPACE}" \
            --type=json \
            -p='[{"op":"remove","path":"/data/mysql-config.yml"}]'

        echo "[OK] Removed ${MYSQL_CONFIG_KEY}"
    else
        echo "[OK] ${MYSQL_CONFIG_KEY} already absent"
    fi
else
    echo "[OK] New Relic integrations ConfigMap already absent"
fi

###############################################################################
# STEP 4 — Remove telemetry secret
###############################################################################

echo
echo "[STEP 4] Remove MySQL telemetry secret"

if kubectl get secret "${MYSQL_MONITOR_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl delete secret "${MYSQL_MONITOR_SECRET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --wait=true

    echo "[OK] Removed ${MYSQL_MONITOR_SECRET}"
else
    echo "[OK] ${MYSQL_MONITOR_SECRET} already absent"
fi

###############################################################################
# STEP 5 — Refresh New Relic agents
###############################################################################

echo
echo "[STEP 5] Refresh New Relic agents"

if kubectl get daemonset "${NEWRELIC_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl rollout restart \
        daemonset/"${NEWRELIC_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}"

    kubectl rollout status \
        daemonset/"${NEWRELIC_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --timeout="${ROLLOUT_TIMEOUT}"

    echo "[OK] New Relic agents refreshed"
else
    echo "[INFO] New Relic kubelet DaemonSet absent"
fi

###############################################################################
# STEP 6 — Validate removal
###############################################################################

echo
echo "[STEP 6] Validate MySQL registration removal"

if kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    REMAINING_CONFIG="$({
        kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
            -n "${NEWRELIC_NAMESPACE}" \
            -o jsonpath='{.data.mysql-config\.yml}' \
            2>/dev/null || true
    })"

    [[ -z "${REMAINING_CONFIG}" ]] ||
        fail "${MYSQL_CONFIG_KEY} still exists"

    echo "[OK] ${MYSQL_CONFIG_KEY} absent"
else
    echo "[OK] Integrations ConfigMap absent"
fi

if kubectl get secret "${MYSQL_MONITOR_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    fail "${MYSQL_MONITOR_SECRET} still exists"
fi

echo "[OK] ${MYSQL_MONITOR_SECRET} absent"

[[ ! -f "${STATE_FILE}" ]] ||
    fail "${STATE_FILE} still exists"

echo "[OK] MySQL registration state marker absent"

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " MYSQL UNREGISTERED FROM NEW RELIC"
echo "=================================================="
echo
