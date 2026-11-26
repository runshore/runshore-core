#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT

###############################################################################
# Environment
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"

if [[ -f "${ROOT_DIR}/shared/env/newrelic.env" ]]; then
    source "${ROOT_DIR}/shared/env/newrelic.env"
fi

###############################################################################
# Configuration
###############################################################################

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
NEWRELIC_CONFIGMAP="${NEWRELIC_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NEWRELIC_DAEMONSET="${NEWRELIC_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

MONGODB_CONFIG_KEY="mongodb-config.yml"
MONGODB_SECRET_NAME="newrelic-mongodb-secret"

ROLLOUT_TIMEOUT="${NEWRELIC_ROLLOUT_TIMEOUT:-180s}"

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " UNREGISTER MONGODB FROM NEW RELIC"
echo "=================================================="

###############################################################################
# Step 1 - Validate tooling
###############################################################################

echo
echo "[STEP 1] Validate tooling and Kubernetes API"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

echo "[OK] Kubernetes API reachable"

###############################################################################
# Step 2 - Validate New Relic namespace
###############################################################################

echo
echo "[STEP 1b] Remove the MongoDB exporter"
# dbplat-mongo-nr-status: the app reads this marker; remove it first
rm -f "${ROOT_DIR}/runtime/state/newrelic-registration/mongodb-kubernetes.json"
echo "[OK] MongoDB New Relic registration state removed"
# dbplat-mongo-nr-label-scrape: REGISTER creates it next to MongoDB; remove it
# wherever it is (any namespace), so UNREGISTER really unregisters.
EXPORTERS="$(kubectl get deployment,service -A -l app.kubernetes.io/name=mongodb-newrelic-exporter \
    -o jsonpath='{range .items[*]}{.kind}/{.metadata.name} -n {.metadata.namespace}{"\n"}{end}' 2>/dev/null || true)"
if [[ -z "${EXPORTERS}" ]]; then
    echo "[OK] MongoDB exporter already absent"
else
    while read -r obj _ ns; do
        [[ -n "${obj}" ]] || continue
        kubectl delete "${obj}" -n "${ns}" --ignore-not-found --wait=true >/dev/null
        echo "[OK] Removed ${obj} (namespace ${ns})"
    done <<< "${EXPORTERS}"
fi

echo
echo "[STEP 2] Validate New Relic namespace"

if ! kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1
then
    echo "[INFO] New Relic namespace already absent"
    echo "[OK] MongoDB is not registered into this New Relic deployment"

    echo
    echo "=================================================="
    echo " MONGODB REGISTRATION ABSENT FROM NEW RELIC"
    echo "=================================================="
    echo

    exit 0
fi

echo "[OK] New Relic namespace available: ${NEWRELIC_NAMESPACE}"

###############################################################################
# Step 3 - Inspect MongoDB integration configuration
###############################################################################

echo
echo "[STEP 3] Inspect MongoDB integration configuration"

CONFIGMAP_EXISTS=false
CONFIG_EXISTS=false

if kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    CONFIGMAP_EXISTS=true

    CURRENT_CONFIG="$(
        kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
            -n "${NEWRELIC_NAMESPACE}" \
            -o jsonpath="{.data.mongodb-config\\.yml}" \
            2>/dev/null || true
    )"

    if [[ -n "${CURRENT_CONFIG}" ]]; then
        CONFIG_EXISTS=true
        echo "[INFO] MongoDB integration configuration found"
    else
        echo "[INFO] MongoDB integration configuration already absent"
    fi
else
    echo "[INFO] New Relic integrations ConfigMap absent"
fi

###############################################################################
# Step 4 - Remove only MongoDB ConfigMap entry
###############################################################################

echo
echo "[STEP 4] Remove MongoDB integration configuration"

if [[ "${CONFIGMAP_EXISTS}" == "true" ]] &&
   [[ "${CONFIG_EXISTS}" == "true" ]]
then
    kubectl patch configmap "${NEWRELIC_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --type=json \
        -p='[
          {
            "op": "remove",
            "path": "/data/mongodb-config.yml"
          }
        ]'

    echo "[OK] Removed ${MONGODB_CONFIG_KEY}"
else
    echo "[OK] ${MONGODB_CONFIG_KEY} already absent"
fi

###############################################################################
# Step 5 - Remove MongoDB credential secret
###############################################################################

echo
echo "[STEP 5] Remove MongoDB New Relic credential secret"

if kubectl get secret "${MONGODB_SECRET_NAME}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl delete secret "${MONGODB_SECRET_NAME}" \
        -n "${NEWRELIC_NAMESPACE}" \
        --wait=true

    echo "[OK] Removed ${MONGODB_SECRET_NAME}"
else
    echo "[OK] ${MONGODB_SECRET_NAME} already absent"
fi

###############################################################################
# Step 6 - Restart New Relic agents
###############################################################################

echo
echo "[STEP 6] Refresh New Relic kubelet agents"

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

    echo "[OK] New Relic kubelet agents refreshed"
else
    echo "[INFO] New Relic kubelet DaemonSet absent"
    echo "[INFO] No agent restart required"
fi

###############################################################################
# Step 7 - Validate configuration removal
###############################################################################

echo
echo "[STEP 7] Validate MongoDB integration removal"

if kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    REMAINING_CONFIG="$(
        kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
            -n "${NEWRELIC_NAMESPACE}" \
            -o jsonpath="{.data.mongodb-config\\.yml}" \
            2>/dev/null || true
    )"

    if [[ -n "${REMAINING_CONFIG}" ]]; then
        echo "[ERROR] ${MONGODB_CONFIG_KEY} still exists"
        exit 1
    fi

    echo "[OK] ${MONGODB_CONFIG_KEY} absent"
else
    echo "[OK] Integrations ConfigMap absent"
fi

###############################################################################
# Step 8 - Validate secret removal
###############################################################################

echo
echo "[STEP 8] Validate MongoDB credential removal"

if kubectl get secret "${MONGODB_SECRET_NAME}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[ERROR] ${MONGODB_SECRET_NAME} still exists"
    exit 1
fi

echo "[OK] ${MONGODB_SECRET_NAME} absent"

###############################################################################
# Step 9 - Show remaining integrations
###############################################################################

echo
echo "[STEP 9] Show remaining New Relic integrations"

if kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    kubectl get configmap "${NEWRELIC_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o json |
    python3 -c '
import json
import sys

obj = json.load(sys.stdin)
data = obj.get("data", {})

if not data:
    print("  (none)")
else:
    for key in sorted(data):
        print("  - " + key)
'
else
    echo "  (integrations ConfigMap absent)"
fi

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " MONGODB REGISTRATION REMOVED FROM NEW RELIC"
echo "=================================================="
echo
