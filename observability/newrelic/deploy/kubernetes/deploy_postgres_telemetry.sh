#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# PostgreSQL -> New Relic Telemetry
#
# Purpose:
#   Converge the New Relic PostgreSQL integration against the currently
#   deployed PostgreSQL platform.
#
# Source of truth:
#   1. PostgreSQL runtime state.env
#      - deployment identity
#      - namespace
#      - CNPG cluster
#      - application secret
#
#   2. shared/env/postgres.env
#      - canonical PostgreSQL database identity
#      - canonical PostgreSQL platform configuration
#
# Runtime truth:
#   Kubernetes/CNPG is used to verify that the deployment described by
#   state.env actually exists and is healthy before telemetry is configured.
#
# This script is intentionally idempotent.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

###############################################################################
# Paths
###############################################################################

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
POSTGRES_ENV="${ROOT_DIR}/shared/env/postgres.env"
POSTGRES_STATE="${ROOT_DIR}/db-platform/postgres/runtime/state.env"

[[ -f "${PLATFORM_ENV}" ]] || {
    echo "[ERROR] Missing platform environment: ${PLATFORM_ENV}"
    exit 1
}

[[ -f "${POSTGRES_ENV}" ]] || {
    echo "[ERROR] Missing PostgreSQL environment: ${POSTGRES_ENV}"
    exit 1
}

[[ -f "${POSTGRES_STATE}" ]] || {
    echo "[ERROR] PostgreSQL runtime state is missing:"
    echo "        ${POSTGRES_STATE}"
    echo "[ERROR] PostgreSQL must be successfully deployed before telemetry."
    exit 1
}

source "${PLATFORM_ENV}"
source "${POSTGRES_ENV}"
source "${POSTGRES_STATE}"

###############################################################################
# New Relic configuration
###############################################################################

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"

NR_CONFIGMAP="${NR_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"

NR_DAEMONSET="${NR_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

NEWRELIC_POSTGRES_SECRET="${NEWRELIC_POSTGRES_SECRET:-newrelic-postgres-secret}"

###############################################################################
# Resolve PostgreSQL runtime identity from state.env
###############################################################################

POSTGRES_NAMESPACE="${POSTGRES_NAMESPACE:-}"
CNPG_CLUSTER_NAME="${CNPG_CLUSTER_NAME:-}"
POSTGRES_SECRET_NAME="${POSTGRES_SECRET_NAME:-}"

POSTGRES_SECRET_USERNAME_KEY="${POSTGRES_SECRET_USERNAME_KEY:-username}"
POSTGRES_SECRET_PASSWORD_KEY="${POSTGRES_SECRET_PASSWORD_KEY:-password}"

DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-}"
CLOUD_PROVIDER="${CLOUD_PROVIDER:-}"

###############################################################################
# Resolve canonical database identity
###############################################################################

POSTGRES_DATABASE="${POSTGRES_DATABASE:-}"

if [[ -z "${POSTGRES_DATABASE}" ]]; then
    echo "[ERROR] PostgreSQL database name is empty."
    echo "[ERROR] POSTGRES_DATABASE must be defined by shared/env/postgres.env."
    exit 1
fi

###############################################################################
# Validate required runtime state
###############################################################################

[[ -n "${POSTGRES_NAMESPACE}" ]] || {
    echo "[ERROR] POSTGRES_NAMESPACE is missing from PostgreSQL runtime state."
    exit 1
}

[[ -n "${CNPG_CLUSTER_NAME}" ]] || {
    echo "[ERROR] CNPG_CLUSTER_NAME is missing from PostgreSQL runtime state."
    exit 1
}

[[ -n "${POSTGRES_SECRET_NAME}" ]] || {
    echo "[ERROR] POSTGRES_SECRET_NAME is missing from PostgreSQL runtime state."
    exit 1
}

if [[ "${DEPLOYMENT_TARGET}" != "kubernetes" ]]; then
    echo "[ERROR] PostgreSQL runtime state is not a Kubernetes deployment."
    echo "[ERROR] DEPLOYMENT_TARGET=${DEPLOYMENT_TARGET:-<empty>}"
    exit 1
fi

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " POSTGRESQL TELEMETRY DEPLOYMENT"
echo "=================================================="
echo
echo "[INFO] Repository Root : ${ROOT_DIR}"
echo "[INFO] PostgreSQL NS   : ${POSTGRES_NAMESPACE}"
echo "[INFO] CNPG Cluster    : ${CNPG_CLUSTER_NAME}"
echo "[INFO] Database        : ${POSTGRES_DATABASE}"
echo "[INFO] App Secret      : ${POSTGRES_SECRET_NAME}"
echo "[INFO] New Relic NS    : ${NEWRELIC_NAMESPACE}"
echo

###############################################################################
# STEP 1 — Validate New Relic namespace
###############################################################################

echo "[STEP 1] Validate New Relic namespace"
echo

kubectl get namespace "${NEWRELIC_NAMESPACE}" >/dev/null

echo "[OK] New Relic namespace exists"

###############################################################################
# STEP 2 — Validate PostgreSQL runtime from state
###############################################################################

echo
echo "[STEP 2] Validate PostgreSQL runtime"
echo

kubectl get cluster.postgresql.cnpg.io \
    "${CNPG_CLUSTER_NAME}" \
    -n "${POSTGRES_NAMESPACE}" \
    >/dev/null

echo "[OK] PostgreSQL cluster detected"

CLUSTER_STATUS="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CNPG_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

READY_INSTANCES="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CNPG_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.readyInstances}'
)"

EXPECTED_INSTANCES="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CNPG_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.spec.instances}'
)"

PRIMARY_POD="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CNPG_CLUSTER_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
)"

echo "[INFO] Cluster phase    : ${CLUSTER_STATUS}"
echo "[INFO] Expected instances: ${EXPECTED_INSTANCES}"
echo "[INFO] Ready instances  : ${READY_INSTANCES}"
echo "[INFO] CNPG primary     : ${PRIMARY_POD}"

[[ "${CLUSTER_STATUS}" == "Cluster in healthy state" ]] || {
    echo "[ERROR] PostgreSQL cluster is not healthy."
    exit 1
}

[[ -n "${PRIMARY_POD}" ]] || {
    echo "[ERROR] CNPG primary is not available."
    exit 1
}

[[ "${READY_INSTANCES}" == "${EXPECTED_INSTANCES}" ]] || {
    echo "[ERROR] PostgreSQL cluster is not fully Ready."
    exit 1
}

echo "[OK] PostgreSQL cluster is healthy and fully Ready"

###############################################################################
# STEP 3 — Validate PostgreSQL application secret
###############################################################################

echo
echo "[STEP 3] Validate PostgreSQL application secret"
echo

kubectl get secret \
    "${POSTGRES_SECRET_NAME}" \
    -n "${POSTGRES_NAMESPACE}" \
    >/dev/null

echo "[OK] PostgreSQL application secret exists"

###############################################################################
# STEP 4 — Extract PostgreSQL credentials
###############################################################################

echo
echo "[STEP 4] Extract PostgreSQL credentials"
echo

PG_USER="$(
    kubectl get secret \
        "${POSTGRES_SECRET_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o "jsonpath={.data.${POSTGRES_SECRET_USERNAME_KEY}}" |
    base64 --decode
)"

PG_PASSWORD="$(
    kubectl get secret \
        "${POSTGRES_SECRET_NAME}" \
        -n "${POSTGRES_NAMESPACE}" \
        -o "jsonpath={.data.${POSTGRES_SECRET_PASSWORD_KEY}}" |
    base64 --decode
)"

[[ -n "${PG_USER}" ]] || {
    echo "[ERROR] PostgreSQL username extracted from secret is empty."
    exit 1
}

[[ -n "${PG_PASSWORD}" ]] || {
    echo "[ERROR] PostgreSQL password extracted from secret is empty."
    exit 1
}

PG_HOST="${CNPG_CLUSTER_NAME}-rw.${POSTGRES_NAMESPACE}.svc.cluster.local"
PG_PORT="${POSTGRES_DEFAULT_PORT:-5432}"

echo "[OK] PostgreSQL credentials extracted"
echo "[INFO] Database : ${POSTGRES_DATABASE}"
echo "[INFO] User     : ${PG_USER}"
echo "[INFO] Host     : ${PG_HOST}"
echo "[INFO] Port     : ${PG_PORT}"

###############################################################################
# STEP 5 — Validate PostgreSQL connectivity
###############################################################################

echo
echo "[STEP 5] Validate PostgreSQL connectivity"
echo

kubectl exec \
    -n "${POSTGRES_NAMESPACE}" \
    "${PRIMARY_POD}" \
    -- \
    env \
        PGPASSWORD="${PG_PASSWORD}" \
        psql \
            -h 127.0.0.1 \
            -U "${PG_USER}" \
            -d "${POSTGRES_DATABASE}" \
            -Atqc 'SELECT 1;' |
    grep -qx '1'

echo "[OK] PostgreSQL monitoring credentials can connect to ${POSTGRES_DATABASE}"

###############################################################################
# STEP 6 — Converge New Relic PostgreSQL telemetry secret
###############################################################################

echo
echo "[STEP 6] Create PostgreSQL telemetry secret"
echo

kubectl create secret generic \
    "${NEWRELIC_POSTGRES_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --from-literal=username="${PG_USER}" \
    --from-literal=password="${PG_PASSWORD}" \
    --from-literal=database="${POSTGRES_DATABASE}" \
    --from-literal=host="${PG_HOST}" \
    --from-literal=port="${PG_PORT}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] PostgreSQL telemetry secret ready"

###############################################################################
# STEP 7 — Configure nri-postgresql
###############################################################################

echo
echo "[STEP 7] Configure New Relic PostgreSQL integration"
echo

CONFIG_YAML="$(cat <<EOF
integrations:
  - name: nri-postgresql
    env:
      HOSTNAME: ${PG_HOST}
      PORT: ${PG_PORT}
      USERNAME: ${PG_USER}
      PASSWORD: ${PG_PASSWORD}
      DATABASE: ${POSTGRES_DATABASE}
      ENABLE_SSL: false
      COLLECTION_LIST: '["${POSTGRES_DATABASE}"]'
    interval: 15s
EOF
)"

kubectl patch configmap \
    "${NR_CONFIGMAP}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --type merge \
    -p "$(python3 -c 'import json,sys; print(json.dumps({"data":{"postgres-config.yml":sys.stdin.read()}}))' <<< "${CONFIG_YAML}")"

echo "[OK] PostgreSQL integration ConfigMap updated"

###############################################################################
# STEP 8 — Validate generated configuration BEFORE restart
###############################################################################

echo
echo "[STEP 8] Validate generated PostgreSQL integration configuration"
echo

CONFIG="$(
    kubectl get configmap \
        "${NR_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.data.postgres-config\.yml}'
)"

[[ -n "${CONFIG}" ]] || {
    echo "[ERROR] PostgreSQL integration configuration is empty."
    exit 1
}

grep -q 'name: nri-postgresql' <<< "${CONFIG}" || {
    echo "[ERROR] nri-postgresql integration is missing."
    exit 1
}

grep -q "HOSTNAME: ${PG_HOST}" <<< "${CONFIG}" || {
    echo "[ERROR] PostgreSQL host is missing from integration configuration."
    exit 1
}

grep -q "DATABASE: ${POSTGRES_DATABASE}" <<< "${CONFIG}" || {
    echo "[ERROR] PostgreSQL database is missing from integration configuration."
    exit 1
}

grep -q "COLLECTION_LIST: '\\[\"${POSTGRES_DATABASE}\"\\]'" <<< "${CONFIG}" || {
    echo "[ERROR] PostgreSQL collection list is incorrect."
    exit 1
}

echo "[OK] nri-postgresql configuration validated"
echo "[OK] Database target: ${POSTGRES_DATABASE}"
echo "[OK] Collection target: ${POSTGRES_DATABASE}"

###############################################################################
# STEP 9 — Restart New Relic agents
###############################################################################

echo
echo "[STEP 9] Restart New Relic agents"
echo

kubectl rollout restart \
    daemonset/"${NR_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}"

kubectl rollout status \
    daemonset/"${NR_DAEMONSET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    --timeout=900s

echo "[OK] New Relic agents restarted"

###############################################################################
# STEP 10 — Validate final agent state
###############################################################################

echo
echo "[STEP 10] Validate New Relic agent state"
echo

DESIRED="$(
    kubectl get daemonset \
        "${NR_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.status.desiredNumberScheduled}'
)"

READY="$(
    kubectl get daemonset \
        "${NR_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.status.numberReady}'
)"

[[ -n "${DESIRED}" && "${DESIRED}" != "0" ]] || {
    echo "[ERROR] New Relic DaemonSet desired count is invalid."
    exit 1
}

[[ "${READY}" == "${DESIRED}" ]] || {
    echo "[ERROR] New Relic agents are not all Ready."
    echo "[ERROR] Desired=${DESIRED} Ready=${READY}"
    exit 1
}

echo "[OK] New Relic agents Ready: ${READY}/${DESIRED}"

###############################################################################
# Final configuration display
###############################################################################

echo
echo "=================================================="
echo " POSTGRESQL NEW RELIC TELEMETRY READY"
echo "=================================================="
echo
echo "[INFO] PostgreSQL cluster : ${CNPG_CLUSTER_NAME}"
echo "[INFO] PostgreSQL database: ${POSTGRES_DATABASE}"
echo "[INFO] PostgreSQL endpoint: ${PG_HOST}:${PG_PORT}"
echo "[INFO] New Relic secret   : ${NEWRELIC_POSTGRES_SECRET}"
echo "[INFO] New Relic ConfigMap : ${NR_CONFIGMAP}"
echo
echo "[PASS] PostgreSQL telemetry configuration converged."
echo "[PASS] PostgreSQL database target is ${POSTGRES_DATABASE}."
echo "[PASS] New Relic agents are Ready."
echo
