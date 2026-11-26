#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# PostgreSQL CNPG Kubernetes — Replication Test Teardown
#
# Purpose:
#   Remove the disposable replication validation artefact created by
#   run_replication.sh.
#
# IMPORTANT:
#   PostgreSQL replication is native CNPG WAL streaming between the existing
#   three-instance cluster members.
#
#   This script therefore does NOT:
#     - remove a CNPG instance
#     - stop WAL streaming
#     - promote/demote a member
#     - modify synchronous/asynchronous replication configuration
#     - destroy the PostgreSQL cluster
#
# STOP REPLICATION means cleanup of the platform replication test state.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

NAMESPACE="${POSTGRES_NAMESPACE}"
CLUSTER_NAME="${POSTGRES_CLUSTER_NAME}"
DATABASE="${POSTGRES_DATABASE}"
APP_SECRET="${POSTGRES_APP_SECRET}"

log() {
    printf '%s\n' "$*"
}

fail() {
    log "[FAIL] $*"
    exit 1
}

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is unavailable."

# dbplat-idempotent-teardown: no namespace means no replication test to remove.
if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
    log "[OK] PostgreSQL namespace ${NAMESPACE} not present -- no replication test to tear down."
    exit 0
fi

kubectl get cluster.postgresql.cnpg.io \
    "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "CNPG cluster does not exist: ${CLUSTER_NAME}"

PG_PASSWORD="$(
    kubectl get secret "${APP_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.password}' 2>/dev/null |
        base64 --decode || true
)"

PG_USER="$(
    kubectl get secret "${APP_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.username}' 2>/dev/null |
        base64 --decode || true
)"

[[ -n "${PG_PASSWORD}" ]] ||
    fail "PostgreSQL password is unavailable from ${APP_SECRET}."

[[ -n "${PG_USER}" ]] ||
    fail "PostgreSQL username is unavailable from ${APP_SECRET}."

PRIMARY_POD="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
)"

[[ -n "${PRIMARY_POD}" ]] ||
    fail "CNPG did not report a current primary."

log ""
log "=================================================="
log " POSTGRESQL — REPLICATION TEST TEARDOWN"
log "=================================================="
log ""
log "Namespace : ${NAMESPACE}"
log "Cluster   : ${CLUSTER_NAME}"
log "Database  : ${DATABASE}"
log "Primary   : ${PRIMARY_POD}"
log ""

log "[STEP 1] Remove replication validation table"

kubectl exec \
    -n "${NAMESPACE}" \
    "${PRIMARY_POD}" \
    -c postgres \
    -- env PGPASSWORD="${PG_PASSWORD}" \
    psql \
        -h 127.0.0.1 \
        -U "${PG_USER}" \
        -d "${DATABASE}" \
        -v ON_ERROR_STOP=1 \
        -c "DROP TABLE IF EXISTS replication_test;"

log "[OK] Replication validation table removed."

log ""
log "[STEP 2] Verify native CNPG replication remains intact"

READY_INSTANCES="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.readyInstances}'
)"

[[ "${READY_INSTANCES}" == "3" ]] ||
    fail "Expected 3 ready CNPG instances after teardown; found ${READY_INSTANCES}."

log "[OK] CNPG remains at ${READY_INSTANCES}/3 ready instances."

log ""
log "[OK] POSTGRESQL REPLICATION TEST STOPPED"
log "[OK] Native CNPG replication was not modified."
