#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

###############################################################################
# Environment
###############################################################################

source "${ROOT_DIR}/shared/env/platform.env"

POSTGRES_NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
POSTGRES_CLUSTER="${POSTGRES_CLUSTER:-platform-postgres}"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"

POSTGRES_MONITOR_SECRET="${POSTGRES_MONITOR_SECRET:-postgres-monitoring}"
NEWRELIC_POSTGRES_SECRET="${NEWRELIC_POSTGRES_SECRET:-newrelic-postgres-secret}"

NR_CONFIGMAP="${NR_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NR_DAEMONSET="${NR_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

MONITOR_USER_SCRIPT="${ROOT_DIR}/db-platform/postgres/deploy/kubernetes/create_newrelic_monitoring_user.sh"

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " REGISTER POSTGRESQL (CNPG) INTO NEW RELIC"
echo "=================================================="

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

kubectl get namespace "${POSTGRES_NAMESPACE}" >/dev/null

kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null

kubectl get cluster.postgresql.cnpg.io \
    "${POSTGRES_CLUSTER}" \
    -n "${POSTGRES_NAMESPACE}" \
    >/dev/null

kubectl get configmap \
    "${NR_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null

kubectl get daemonset \
    "${NR_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null

[[ -x "${MONITOR_USER_SCRIPT}" ]] || {
    echo "[ERROR] Monitoring user script unavailable:"
    echo "        ${MONITOR_USER_SCRIPT}"
    exit 1
}

echo "[OK] Kubernetes, PostgreSQL and New Relic available"

###############################################################################
# STEP 2 — Converge PostgreSQL monitoring account
###############################################################################

echo
echo "[STEP 2] Converge PostgreSQL monitoring account"

bash "${MONITOR_USER_SCRIPT}"

echo "[OK] PostgreSQL monitoring account ready"

###############################################################################
# STEP 3 — Read dedicated monitoring credentials
###############################################################################

echo
echo "[STEP 3] Read PostgreSQL monitoring credentials"

decode_secret() {
    local key="$1"

    kubectl get secret \
        "${POSTGRES_MONITOR_SECRET}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o "jsonpath={.data.${key}}" |
    base64 --decode
}

PG_USER="$(decode_secret username)"
PG_PASSWORD="$(decode_secret password)"
PG_DATABASE="$(decode_secret database)"

PG_HOST="$(
    kubectl get svc \
        -n "${POSTGRES_NAMESPACE}" \
        -l "cnpg.io/cluster=${POSTGRES_CLUSTER},cnpg.io/serviceRole=rw" \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -z "${PG_HOST}" ]]; then
    PG_HOST="${POSTGRES_CLUSTER}-rw"
fi

PG_HOST="${PG_HOST}.${POSTGRES_NAMESPACE}.svc.cluster.local"
PG_PORT="5432"

[[ -n "${PG_USER}" ]] || {
    echo "[ERROR] Monitoring username empty"
    exit 1
}

[[ -n "${PG_PASSWORD}" ]] || {
    echo "[ERROR] Monitoring password empty"
    exit 1
}

[[ -n "${PG_DATABASE}" ]] || {
    echo "[ERROR] Monitoring database empty"
    exit 1
}

echo "[OK] Monitoring credentials loaded"
echo "[INFO] User     : ${PG_USER}"
echo "[INFO] Database : ${PG_DATABASE}"
echo "[INFO] Host     : ${PG_HOST}"
echo "[INFO] Port     : ${PG_PORT}"

###############################################################################
# STEP 4 — Validate database connectivity
###############################################################################

echo
echo "[STEP 4] Validate monitoring account connectivity"

PRIMARY_POD="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${POSTGRES_CLUSTER}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}' \
        2>/dev/null || true
)"

[[ -n "${PRIMARY_POD}" ]] || {
    echo "[ERROR] Unable to discover CNPG primary"
    exit 1
}

kubectl exec \
    -n "${POSTGRES_NAMESPACE}" \
    "${PRIMARY_POD}" -- \
    env PGPASSWORD="${PG_PASSWORD}" \
    psql \
        -h 127.0.0.1 \
        -U "${PG_USER}" \
        -d "${PG_DATABASE}" \
        -Atqc 'SELECT 1;' \
    | grep -qx '1'

echo "[OK] Monitoring account can connect to PostgreSQL"

###############################################################################
# STEP 5 — Converge New Relic telemetry secret
###############################################################################

echo
echo "[STEP 5] Converge New Relic PostgreSQL telemetry secret"

kubectl create secret generic \
    "${NEWRELIC_POSTGRES_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --from-literal=username="${PG_USER}" \
    --from-literal=password="${PG_PASSWORD}" \
    --from-literal=database="${PG_DATABASE}" \
    --from-literal=host="${PG_HOST}" \
    --from-literal=port="${PG_PORT}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] ${NEWRELIC_POSTGRES_SECRET} ready"

###############################################################################
# STEP 6 — Configure nri-postgresql
###############################################################################

echo
echo "[STEP 6] Configure New Relic PostgreSQL integration"

kubectl patch configmap \
    "${NR_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --type merge \
    -p "{
  \"data\": {
    \"postgres-config.yml\": \"integrations:\n  - name: nri-postgresql\n    env:\n      HOSTNAME: ${PG_HOST}\n      PORT: ${PG_PORT}\n      USERNAME: ${PG_USER}\n      PASSWORD: ${PG_PASSWORD}\n      DATABASE: ${PG_DATABASE}\n      ENABLE_SSL: false\n      COLLECTION_LIST: '[\\\"${PG_DATABASE}\\\"]'\n    interval: 15s\n\"
  }
}"

echo "[OK] postgres-config.yml installed"

###############################################################################
# STEP 7 — Restart New Relic agents
###############################################################################

echo
echo "[STEP 7] Restart New Relic agents"

kubectl rollout restart \
    daemonset/"${NR_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}"

kubectl rollout status \
    daemonset/"${NR_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --timeout=900s

echo "[OK] New Relic agents refreshed"

###############################################################################
# STEP 8 — Validate resulting configuration
###############################################################################

echo
echo "[STEP 8] Validate registration"

CONFIG="$(
    kubectl get configmap \
        "${NR_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.data.postgres-config\.yml}'
)"

grep -q 'nri-postgresql' <<< "${CONFIG}" || {
    echo "[ERROR] nri-postgresql missing from integration configuration"
    exit 1
}

grep -q "${PG_HOST}" <<< "${CONFIG}" || {
    echo "[ERROR] PostgreSQL host missing from integration configuration"
    exit 1
}

grep -q "${PG_USER}" <<< "${CONFIG}" || {
    echo "[ERROR] PostgreSQL monitoring user missing from integration configuration"
    exit 1
}

kubectl get secret \
    "${NEWRELIC_POSTGRES_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null

echo "[OK] nri-postgresql configuration present"
echo "[OK] PostgreSQL telemetry secret present"

echo
echo "=================================================="
echo " POSTGRESQL REGISTERED INTO NEW RELIC"
echo "=================================================="
echo
