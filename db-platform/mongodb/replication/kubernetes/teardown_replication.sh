#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Kubernetes — Replica Set Replication Test Teardown
#
# Purpose:
#   Remove the disposable replication validation collection created by
#   run_replication.sh.
#
# IMPORTANT:
#   MongoDB replication is native PSMDB replica-set replication.
#
#   This script deliberately does NOT:
#     - remove a replica-set member
#     - reconfigure rs0
#     - stop replication
#     - destroy the PSMDB cluster
#     - alter MongoDB HA/failover configuration
#
# STOP REPLICATION means cleanup of the platform replication test state.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
CLUSTER_NAME="${PSMDB_CLUSTER_NAME:-mongodb-psmdb-db}"
SECRET_NAME="${MONGODB_CLUSTER_SECRET_NAME:-mongodb-psmdb-db-secrets}"
DATABASE="${MONGODB_DATABASE:?MONGODB_DATABASE must be defined}"
REPLICA_SET="${MONGODB_REPLICA_SET:?MONGODB_REPLICA_SET must be defined}"

log() {
    printf '%s\n' "$*"
}

fail() {
    log "[FAIL] $*"
    exit 1
}

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is unavailable."

command -v python3 >/dev/null 2>&1 ||
    fail "python3 is unavailable."

kubectl cluster-info >/dev/null 2>&1 ||
    fail "Kubernetes API is unavailable."

# dbplat-idempotent-teardown: no namespace means no replication test to remove.
if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
    log "[OK] MongoDB namespace ${NAMESPACE} not present -- no replication test to tear down."
    exit 0
fi

kubectl get perconaservermongodb "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "PSMDB resource does not exist: ${CLUSTER_NAME}"

MONGODB_DATABASE_ADMIN_USER="$(
    kubectl get secret "${SECRET_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.MONGODB_DATABASE_ADMIN_USER}' |
        base64 --decode
)"

MONGODB_DATABASE_ADMIN_PASSWORD="$(
    kubectl get secret "${SECRET_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.MONGODB_DATABASE_ADMIN_PASSWORD}' |
        base64 --decode
)"

[[ -n "${MONGODB_DATABASE_ADMIN_USER}" ]] ||
    fail "Cluster-admin username is unavailable."

[[ -n "${MONGODB_DATABASE_ADMIN_PASSWORD}" ]] ||
    fail "Cluster-admin password is unavailable."

CLUSTER_JSON="$(
    kubectl get perconaservermongodb "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o json
)"

PRIMARY_POD="$(
    printf '%s\n' "${CLUSTER_JSON}" |
        python3 -c '
import json
import sys

data = json.load(sys.stdin)
members = (
    data.get("status", {})
        .get("replsets", {})
        .get("'"${REPLICA_SET}"'", {})
        .get("members", {})
)

for name, member in members.items():
    if member.get("stateStr") == "PRIMARY":
        print(name)
        break
'
)"

[[ -n "${PRIMARY_POD}" ]] ||
    fail "Unable to identify MongoDB PRIMARY."

mongo_eval() {
    local expression="$1"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY_POD}" \
        -c mongod \
        -- mongosh --quiet \
            --username "${MONGODB_DATABASE_ADMIN_USER}" \
            --password "${MONGODB_DATABASE_ADMIN_PASSWORD}" \
            --authenticationDatabase admin \
            --eval "${expression}"
}

log ""
log "============================================================"
log " MONGODB — REPLICATION TEST TEARDOWN"
log "============================================================"
log ""
log "Namespace   : ${NAMESPACE}"
log "Cluster     : ${CLUSTER_NAME}"
log "Replica set : ${REPLICA_SET}"
log "Database    : ${DATABASE}"
log "Primary     : ${PRIMARY_POD}"
log ""

log "[STEP 1] Remove replication validation collection"

if ! mongo_eval \
    "const r = db.getSiblingDB('${DATABASE}').runCommand({drop: 'replication_test'}); if (r.ok !== 1) { printjson(r); quit(1); } printjson(r);"; then
    fail "Could not remove ${DATABASE}.replication_test. Check the MongoDB user's dropCollection permission."
fi

log "[OK] Replication validation collection removed."

log ""
log "[STEP 2] Verify PSMDB replica-set topology remains intact"

READY_MEMBERS="$(
    printf '%s\n' "${CLUSTER_JSON}" |
        python3 -c '
import json
import sys

data = json.load(sys.stdin)
print(
    data.get("status", {})
        .get("replsets", {})
        .get("'"${REPLICA_SET}"'", {})
        .get("ready", 0)
)
'
)"

[[ "${READY_MEMBERS}" == "3" ]] ||
    fail "Expected 3 ready PSMDB members after teardown; found ${READY_MEMBERS}."

log "[OK] PSMDB remains at ${READY_MEMBERS}/3 ready members."

log ""
log "[OK] MONGODB REPLICATION TEST STOPPED"
log "[OK] Native PSMDB replica-set replication was not modified."
