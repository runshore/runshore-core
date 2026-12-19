#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"
_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"  # portable repository root

set -Eeuo pipefail

ROOT_DIR="${_REPO_ROOT}"

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/secrets.env"

echo "=================================================="
echo " PREPARE NEW RELIC OBSERVABILITY"
echo "=================================================="

NAMESPACE="newrelic"

############################################
# LOAD EXISTING SECRETS
############################################

if [[ -f "${SECRETS_ENV}" ]]
then
    # shellcheck disable=SC1090
    source "${SECRETS_ENV}"
fi

############################################
# LOAD EXISTING LICENSE SECRET
############################################

if kubectl get secret newrelic-license \
    -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo
    echo "[INFO] Existing New Relic license secret found"

    NEW_RELIC_LICENSE_KEY=$(
        kubectl get secret newrelic-license \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.license}' \
        | base64 -d
    )

    echo "[OK] Reusing existing license secret"

############################################
# PROMPT ONLY IF STILL MISSING
############################################

elif [[ -z "${NEW_RELIC_LICENSE_KEY:-}" ]]
then
    echo
    echo "[INFO] NEW_RELIC_LICENSE_KEY not found"
    echo

    read -rsp "Enter New Relic license key: " NEW_RELIC_LICENSE_KEY
    echo

    if [[ -z "${NEW_RELIC_LICENSE_KEY}" ]]
    then
        echo
        echo "[ERROR] License key cannot be empty"
        exit 1
    fi

    echo
    read -rp "Persist key to secrets.env? [y/N]: " SAVE_SECRET

    if [[ "${SAVE_SECRET:-N}" =~ ^[Yy]$ ]]
    then
        mkdir -p "$(dirname "${SECRETS_ENV}")"

        touch "${SECRETS_ENV}"

        if grep -q "^export NEW_RELIC_LICENSE_KEY=" "${SECRETS_ENV}" 2>/dev/null
        then
            sed -i.bak \
                "s|^export NEW_RELIC_LICENSE_KEY=.*|export NEW_RELIC_LICENSE_KEY=\"${NEW_RELIC_LICENSE_KEY}\"|" \
                "${SECRETS_ENV}"
        else
            echo "" >> "${SECRETS_ENV}"
            echo "export NEW_RELIC_LICENSE_KEY=\"${NEW_RELIC_LICENSE_KEY}\"" >> "${SECRETS_ENV}"
        fi

        echo
        echo "[OK] License key persisted"
    fi
fi

############################################
# CLUSTER NAME
############################################

CLUSTER_NAME="${CLUSTER_NAME:-platform-orchestration-next}"

echo
echo "[OK] License key available"

############################################
# STEP 1 — Validate Kubernetes API
############################################

echo
echo "[STEP 1] Validate Kubernetes API"
echo

kubectl cluster-info >/dev/null

echo "[OK] Kubernetes API reachable"

############################################
# STEP 2 — Create namespace
############################################

echo
echo "[STEP 2] Create namespace"
echo

kubectl create namespace "${NAMESPACE}" \
    --dry-run=client -o yaml | kubectl apply -f -

echo "[OK] Namespace ready"

############################################
# STEP 3 — Create New Relic license secret
############################################

echo
echo "[STEP 3] Create New Relic license secret"
echo

kubectl create secret generic newrelic-license \
    -n "${NAMESPACE}" \
    --from-literal=license="${NEW_RELIC_LICENSE_KEY}" \
    --dry-run=client -o yaml | kubectl apply -f -

echo "[OK] License secret ready"

############################################
# STEP 4 — Add Helm repository
############################################

echo
echo "[STEP 4] Add New Relic Helm repository"
echo

if helm repo list | grep -q "^newrelic"
then
    echo "[INFO] New Relic repo already exists"
else
    helm repo add newrelic \
        https://helm-charts.newrelic.com
fi

helm repo update

echo
echo "[OK] Helm repositories updated"

############################################
# STEP 5 — Deploy New Relic bundle
############################################

echo
echo "[STEP 5] Deploy New Relic bundle"
echo

helm upgrade --install newrelic-bundle \
    newrelic/nri-bundle \
    -n "${NAMESPACE}" \
    --set global.licenseKey="${NEW_RELIC_LICENSE_KEY}" \
    --set global.cluster="${CLUSTER_NAME}" \
    --set kube-state-metrics.enabled=true \
    --set newrelic-infrastructure.enabled=true \
    --set nri-metadata-injection.enabled=true \
    --set newrelic-logging.enabled=true \
    --set newrelic-pixie.enabled=false \
    --set nri-prometheus.enabled=false

############################################
# STEP 6 — Wait for deployments
############################################

echo
echo "[STEP 6] Wait for deployments"
echo

kubectl rollout status \
    deployment/newrelic-bundle-kube-state-metrics \
    -n "${NAMESPACE}" \
    --timeout=300s

kubectl rollout status \
    deployment/newrelic-bundle-nri-metadata-injection \
    -n "${NAMESPACE}" \
    --timeout=300s

echo
echo "[OK] Deployments ready"

############################################
# STEP 7 — Validate pods
############################################

echo
echo "[STEP 7] Validate pods"
echo

kubectl get pods -n "${NAMESPACE}" -o wide

############################################
# STEP 8 — Validate daemonsets
############################################

echo
echo "[STEP 8] Validate daemonsets"
echo

kubectl get daemonsets -n "${NAMESPACE}"

############################################
# STEP 9 — Validate Metrics API
############################################

echo
echo "[STEP 9] Validate Metrics API"
echo

if kubectl get apiservice v1beta1.metrics.k8s.io >/dev/null 2>&1
then
    echo "[OK] Metrics APIService found"

    if kubectl top nodes >/dev/null 2>&1
    then
        echo
        kubectl top nodes
    else
        echo "[WARN] Metrics API registered but not ready"
    fi
else
    echo "[WARN] metrics-server not installed"
    echo "[WARN] kubectl top unavailable"
fi

echo
echo "=================================================="
echo " NEW RELIC OBSERVABILITY READY"
echo "=================================================="
