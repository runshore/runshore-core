#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

###############################################################################
# REPOSITORY ROOT DISCOVERY
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

while [[ ! -f "${SCRIPT_DIR}/.gitignore" && "${SCRIPT_DIR}" != "/" ]]
do
    SCRIPT_DIR="$(dirname "${SCRIPT_DIR}")"
done

ROOT_DIR="${SCRIPT_DIR}"

if [[ ! -f "${ROOT_DIR}/.gitignore" ]]
then
    echo "[ERROR] Unable to determine repository root"
    exit 1
fi

###############################################################################
# LOGGING
###############################################################################

LOG_DIR="${ROOT_DIR}/runtime/logs/newrelic"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/deploy_newrelic_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

###############################################################################
# CONFIGURATION
###############################################################################

NR_NAMESPACE="newrelic"

PG_NAMESPACE="postgres"
PG_SECRET="platform-postgres-app"

NR_SECRET="newrelic-license"
NR_CLUSTER_NAME="platform-dev"

###############################################################################
# HEADER
###############################################################################

echo "=================================================="
echo " DEPLOY NEW RELIC OBSERVABILITY"
echo "=================================================="

echo "[INFO] Repository Root : ${ROOT_DIR}"
echo "[INFO] Log File        : ${LOG_FILE}"

###############################################################################
# STEP 1 — VALIDATE KUBERNETES
###############################################################################

echo
echo "[STEP 1] Validate Kubernetes cluster"
echo

kubectl cluster-info >/dev/null

kubectl get nodes

echo "[OK] Kubernetes reachable"

###############################################################################
# STEP 2 — VALIDATE POSTGRESQL
###############################################################################

echo
echo "[STEP 2] Validate PostgreSQL cluster"
echo

kubectl get cluster platform-postgres \
    -n "${PG_NAMESPACE}"

echo "[OK] PostgreSQL cluster detected"

###############################################################################
# STEP 3 — CREATE NAMESPACE
###############################################################################

echo
echo "[STEP 3] Create New Relic namespace"
echo

kubectl create namespace "${NR_NAMESPACE}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] Namespace ready"

###############################################################################
# STEP 4 — LOAD LICENSE KEY
###############################################################################

echo
echo "[STEP 4] Load New Relic license key"
echo

if kubectl get secret "${NR_SECRET}" \
    -n "${NR_NAMESPACE}" >/dev/null 2>&1
then
    echo "[INFO] Existing New Relic secret detected"

    NEW_RELIC_LICENSE_KEY="$(
        kubectl get secret "${NR_SECRET}" \
            -n "${NR_NAMESPACE}" \
            -o jsonpath='{.data.license}' |
        base64 -d
    )"
else
    read -rsp "Enter New Relic License Key: " NEW_RELIC_LICENSE_KEY
    echo

    kubectl create secret generic "${NR_SECRET}" \
        -n "${NR_NAMESPACE}" \
        --from-literal=license="${NEW_RELIC_LICENSE_KEY}"
fi

[[ -n "${NEW_RELIC_LICENSE_KEY}" ]] || {
    echo "[ERROR] New Relic license key is empty"
    exit 1
}

echo "[OK] License key ready"

###############################################################################
# STEP 5 — LOAD POSTGRESQL VALUES
###############################################################################

echo
echo "[STEP 5] Load PostgreSQL credentials"
echo

PG_USER="$(
    kubectl get secret "${PG_SECRET}" \
        -n "${PG_NAMESPACE}" \
        -o jsonpath='{.data.username}' |
    base64 -d
)"

PG_PASSWORD="$(
    kubectl get secret "${PG_SECRET}" \
        -n "${PG_NAMESPACE}" \
        -o jsonpath='{.data.password}' |
    base64 -d
)"

PG_DATABASE="$(
    kubectl get secret "${PG_SECRET}" \
        -n "${PG_NAMESPACE}" \
        -o jsonpath='{.data.dbname}' |
    base64 -d
)"

PG_HOST="platform-postgres-rw.postgres.svc.cluster.local"
PG_PORT="5432"

[[ -n "${PG_USER}" ]] || {
    echo "[ERROR] PostgreSQL username unavailable"
    exit 1
}

[[ -n "${PG_PASSWORD}" ]] || {
    echo "[ERROR] PostgreSQL password unavailable"
    exit 1
}

[[ -n "${PG_DATABASE}" ]] || {
    echo "[ERROR] PostgreSQL database unavailable"
    exit 1
}

echo "[OK] PostgreSQL credentials loaded"

###############################################################################
# STEP 6 — CONFIGURE HELM
###############################################################################

echo
echo "[STEP 6] Configure Helm repository"
echo

helm repo add newrelic \
    https://helm-charts.newrelic.com \
    >/dev/null 2>&1 || true

helm repo update

echo "[OK] Helm repositories updated"

###############################################################################
# STEP 7 — GENERATE VALUES FILE
###############################################################################

echo
echo "[STEP 7] Generate Helm values"
echo

VALUES_FILE="/tmp/newrelic-values.yaml"

cat > "${VALUES_FILE}" <<VALUES
global:
  cluster: "${NR_CLUSTER_NAME}"
  customSecretName: "${NR_SECRET}"
  customSecretLicenseKey: license

newrelic-infrastructure:
  enabled: true

  integrations_config:
    - name: postgres-config.yml
      data:
        integrations:
          - name: nri-postgresql
            command: all_data
            env:
              HOSTNAME: ${PG_HOST}
              PORT: ${PG_PORT}
              USERNAME: ${PG_USER}
              PASSWORD: ${PG_PASSWORD}
              DATABASE: ${PG_DATABASE}
              SSL_MODE: disable
              COLLECTION_LIST: '["postgres"]'
            interval: 15s

kube-state-metrics:
  enabled: true

nri-metadata-injection:
  enabled: true

newrelic-logging:
  enabled: true

newrelic-pixie:
  enabled: false

nri-prometheus:
  enabled: true
  config:
    scrape_enabled_label: "newrelic.com/scrape"
    require_scrape_enabled_label_for_nodes: true
    scrape_services: true
    scrape_endpoints: false
    scrape_duration: "30s"
    scrape_timeout: "5s"
    verbose: false
    audit: false
VALUES

echo "[OK] Values file created"

###############################################################################
# STEP 8 — DEPLOY NEW RELIC
###############################################################################

echo
echo "[STEP 8] Deploy New Relic bundle"
echo

helm upgrade --install \
    newrelic-bundle \
    newrelic/nri-bundle \
    --namespace "${NR_NAMESPACE}" \
    --create-namespace \
    -f "${VALUES_FILE}" \
    --wait \
    --timeout=1800s

echo "[OK] New Relic deployed"

###############################################################################
# STEP 9 — VALIDATE PODS
###############################################################################

echo
echo "[STEP 9] Validate New Relic pods"
echo

kubectl get pods -n "${NR_NAMESPACE}"

kubectl wait \
    --for=condition=Ready \
    pods \
    --all \
    -n "${NR_NAMESPACE}" \
    --timeout=1800s

echo "[OK] All New Relic pods Ready"

###############################################################################
# STEP 10 — VALIDATE POSTGRESQL INTEGRATION
###############################################################################

echo
echo "[STEP 10] Validate PostgreSQL integration"
echo

POD="$(
    kubectl get pod \
        -n "${NR_NAMESPACE}" \
        -l app.kubernetes.io/component=kubelet \
        -o jsonpath='{.items[0].metadata.name}'
)"

kubectl exec \
    -n "${NR_NAMESPACE}" \
    "${POD}" \
    -c agent \
    -- cat /etc/newrelic-infra/integrations.d/postgres-config.yml

echo
echo "[OK] PostgreSQL integration configuration detected"

###############################################################################
# STEP 11 — VALIDATE PROMETHEUS INTEGRATION
###############################################################################

echo
echo "[STEP 11] Validate Prometheus integration"
echo

PROMETHEUS_POD="$(
    kubectl get pod \
        -n "${NR_NAMESPACE}" \
        -l app.kubernetes.io/name=nri-prometheus \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${PROMETHEUS_POD}" ]]
then
    echo "[ERROR] nri-prometheus pod was not discovered"
    kubectl get pods -n "${NR_NAMESPACE}"
    exit 1
fi

echo "[OK] nri-prometheus pod: ${PROMETHEUS_POD}"

###############################################################################
# STEP 12 — VALIDATE NEW RELIC RUNTIME
###############################################################################

echo
echo "[STEP 12] Validate New Relic runtime"
echo

kubectl logs \
    -n "${NR_NAMESPACE}" \
    "${POD}" \
    -c agent \
    --tail=200 |
grep -Ei \
    'postgres|nri-postgresql|metric|inventory|sample|error' \
    || true

echo
echo "[INFO] nri-prometheus logs:"
echo

kubectl logs \
    -n "${NR_NAMESPACE}" \
    "${PROMETHEUS_POD}" \
    --tail=100 |
grep -Ei \
    'mongodb|scrape|target|metric|error|failed' \
    || true

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " NEW RELIC OBSERVABILITY READY"
echo "=================================================="

echo
echo "[INFO] PostgreSQL telemetry may take several minutes"
echo "[INFO] Prometheus telemetry is restricted to newrelic.com/scrape=true"
echo "[INFO] Generate workload to accelerate metric discovery"

echo
echo "[INFO] Log file: ${LOG_FILE}"
