#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"

NR_CONFIGMAP="${NR_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NR_DAEMONSET="${NR_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

NEWRELIC_POSTGRES_SECRET="${NEWRELIC_POSTGRES_SECRET:-newrelic-postgres-secret}"

echo
echo "=================================================="
echo " UNREGISTER POSTGRESQL FROM NEW RELIC"
echo "=================================================="

###############################################################################
# STEP 1 — Validate tooling
###############################################################################

echo
echo "[STEP 1] Validate Kubernetes API"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Kubernetes API reachable"

###############################################################################
# STEP 2 — Remove PostgreSQL integration configuration
###############################################################################

echo
echo "[STEP 2] Remove PostgreSQL integration configuration"

if kubectl get configmap \
    "${NR_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl patch configmap \
        "${NR_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --type=json \
        -p='[
          {
            "op": "remove",
            "path": "/data/postgres-config.yml"
          }
        ]' \
        2>/dev/null || true

    echo "[OK] PostgreSQL integration configuration absent"
else
    echo "[INFO] New Relic integrations ConfigMap already absent"
fi

###############################################################################
# STEP 3 — Remove New Relic-side PostgreSQL secret
###############################################################################

echo
echo "[STEP 3] Remove New Relic PostgreSQL telemetry secret"

kubectl delete secret \
    "${NEWRELIC_POSTGRES_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --ignore-not-found=true

echo "[OK] New Relic PostgreSQL telemetry secret absent"

###############################################################################
# STEP 4 — Restart New Relic agents
###############################################################################

echo
echo "[STEP 4] Restart New Relic agents"

if kubectl get daemonset \
    "${NR_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl rollout restart \
        daemonset/"${NR_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}"

    kubectl rollout status \
        daemonset/"${NR_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --timeout=900s

    echo "[OK] New Relic agents refreshed"
else
    echo "[INFO] New Relic DaemonSet absent"
fi

###############################################################################
# STEP 5 — Validate removal
###############################################################################

echo
echo "[STEP 5] Validate PostgreSQL registration removal"

CONFIG="$(
    kubectl get configmap \
        "${NR_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.data.postgres-config\.yml}' \
        2>/dev/null || true
)"

if [[ -n "${CONFIG}" ]]; then
    echo "[ERROR] postgres-config.yml still exists"
    exit 1
fi

if kubectl get secret \
    "${NEWRELIC_POSTGRES_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[ERROR] ${NEWRELIC_POSTGRES_SECRET} still exists"
    exit 1
fi

echo "[OK] postgres-config.yml absent"
echo "[OK] ${NEWRELIC_POSTGRES_SECRET} absent"

echo
echo "=================================================="
echo " POSTGRESQL REGISTRATION REMOVED FROM NEW RELIC"
echo "=================================================="
echo
