#!/usr/bin/env bash
set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mongodb are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mongodb --caller $$ --keep-workload || true   # dbplat-keep-workload: runs under load
fi

###############################################################################
# MongoDB Kubernetes — Replica Set Replication Validation
#
# Purpose:
#   Prove that a committed MongoDB transaction written to the current PRIMARY
#   is replicated to a SECONDARY through the native replica-set mechanism.
#
# This is replication validation.
#
# It is NOT:
#   - HA/failover
#   - PITR
#   - backup/restore
#   - replica-set reconfiguration
#   - cluster destruction
#
# No MongoDB member is terminated or promoted by this script.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
CLUSTER_NAME="${PSMDB_CLUSTER_NAME:-mongodb-psmdb-db}"
REPLICA_SET="${MONGODB_REPLICA_SET:?MONGODB_REPLICA_SET must be defined}"
SECRET_NAME="${MONGODB_CLUSTER_SECRET_NAME:-mongodb-psmdb-db-secrets}"
DATABASE="${MONGODB_DATABASE:?MONGODB_DATABASE must be defined}"

RUNTIME_ROOT="${RUNTIME_ROOT:-${ROOT_DIR}/runtime}"
TIMESTAMP="$(date -u +%Y%m%d_%H%M%S)"
EVIDENCE_DIR="${RUNTIME_ROOT}/replication/mongodb/kubernetes/replication_${TIMESTAMP}"
RESULT_FILE="${EVIDENCE_DIR}/result.txt"

REPLICATION_TIMEOUT_SECONDS="${REPLICATION_TIMEOUT_SECONDS:-120}"

mkdir -p "${EVIDENCE_DIR}"

log() {
    printf '%s\n' "$*" | tee -a "${RESULT_FILE}"
}

fail() {
    log "[FAIL] $*"
    log "MONGODB KUBERNETES — REPLICATION TEST FAILED"
    log "Evidence: ${RESULT_FILE}"
    exit 1
}

get_cluster_json() {
    kubectl get perconaservermongodb "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o json
}

get_primary_from_status() {
    get_cluster_json |
        python3 -c '
import json, sys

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
}

get_secondary_from_status() {
    get_cluster_json |
        python3 -c '
import json, sys

data = json.load(sys.stdin)
members = (
    data.get("status", {})
        .get("replsets", {})
        .get("'"${REPLICA_SET}"'", {})
        .get("members", {})
)

for name, member in members.items():
    if member.get("stateStr") == "SECONDARY":
        print(name)
        break
'
}

get_ready_count() {
    get_cluster_json |
        python3 -c '
import json, sys

data = json.load(sys.stdin)
print(
    data.get("status", {})
        .get("replsets", {})
        .get("'"${REPLICA_SET}"'", {})
        .get("ready", 0)
)
'
}

get_cluster_state() {
    get_cluster_json |
        python3 -c '
import json, sys
data = json.load(sys.stdin)
print(data.get("status", {}).get("state", "unknown"))
'
}

get_credentials() {
    MONGODB_CLUSTER_ADMIN_USER="$(
        kubectl get secret "${SECRET_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.MONGODB_CLUSTER_ADMIN_USER}' |
            base64 --decode
    )"

    MONGODB_CLUSTER_ADMIN_PASSWORD="$(
        kubectl get secret "${SECRET_NAME}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.MONGODB_CLUSTER_ADMIN_PASSWORD}' |
            base64 --decode
    )"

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

    [[ -n "${MONGODB_CLUSTER_ADMIN_USER}" ]] ||
        fail "Cluster-admin username is absent from ${SECRET_NAME}."

    [[ -n "${MONGODB_CLUSTER_ADMIN_PASSWORD}" ]] ||
        fail "Cluster-admin password is absent from ${SECRET_NAME}."

    [[ -n "${MONGODB_DATABASE_ADMIN_USER}" ]] ||
        fail "Database-admin username is absent from ${SECRET_NAME}."

    [[ -n "${MONGODB_DATABASE_ADMIN_PASSWORD}" ]] ||
        fail "Database-admin password is absent from ${SECRET_NAME}."
}

mongo_cluster_eval_on_pod() {
    local pod="$1"
    local expression="$2"

    kubectl exec -n "${NAMESPACE}" "${pod}" -c mongod -- \
        mongosh --quiet \
        --username "${MONGODB_CLUSTER_ADMIN_USER}" \
        --password "${MONGODB_CLUSTER_ADMIN_PASSWORD}" \
        --authenticationDatabase admin \
        --eval "${expression}"
}

mongo_database_eval_on_pod() {
    local pod="$1"
    local expression="$2"

    kubectl exec -n "${NAMESPACE}" "${pod}" -c mongod -- \
        mongosh --quiet \
        --username "${MONGODB_DATABASE_ADMIN_USER}" \
        --password "${MONGODB_DATABASE_ADMIN_PASSWORD}" \
        --authenticationDatabase admin \
        --eval "${expression}"
}

wait_for_marker() {
    local pod="$1"
    local marker="$2"

    local attempts=$((REPLICATION_TIMEOUT_SECONDS / 2))

    for ((i=1; i<=attempts; i++)); do
        if mongo_database_eval_on_pod "${pod}" \
            "if (
                db.getSiblingDB('${DATABASE}')
                  .getCollection('replication_test')
                  .countDocuments({_id: '${marker}'}) === 1
            ) {
                quit(0);
            }
            quit(1);" >/dev/null 2>&1; then
            return 0
        fi

        sleep 2
    done

    return 1
}

###############################################################################
# PREREQUISITES
###############################################################################

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is unavailable."

command -v python3 >/dev/null 2>&1 ||
    fail "python3 is unavailable."

kubectl cluster-info >/dev/null 2>&1 ||
    fail "Kubernetes API is unavailable."

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "MongoDB namespace '${NAMESPACE}' does not exist."

kubectl get perconaservermongodb "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "PSMDB resource '${CLUSTER_NAME}' does not exist."

get_credentials

###############################################################################
# HEADER
###############################################################################

log ""
log "============================================================"
log " MONGODB KUBERNETES — REPLICA SET REPLICATION"
log "============================================================"
log ""
log "Namespace   : ${NAMESPACE}"
log "Cluster     : ${CLUSTER_NAME}"
log "Replica set : ${REPLICA_SET}"
log "Database    : ${DATABASE}"
log ""

###############################################################################
# STEP 1 — Verify topology
###############################################################################

log "[STEP 1] Verify MongoDB replica-set topology"

CLUSTER_STATE="$(get_cluster_state)"
READY_MEMBERS="$(get_ready_count)"
PRIMARY_POD="$(get_primary_from_status)"
SECONDARY_POD="$(get_secondary_from_status)"

log "[INFO] Cluster state : ${CLUSTER_STATE}"
log "[INFO] Ready members : ${READY_MEMBERS}/3"
log "[INFO] PRIMARY       : ${PRIMARY_POD}"
log "[INFO] SECONDARY     : ${SECONDARY_POD}"

[[ "${CLUSTER_STATE}" == "ready" ]] ||
    fail "PSMDB cluster state is '${CLUSTER_STATE}', expected 'ready'."

[[ "${READY_MEMBERS}" == "3" ]] ||
    fail "Expected 3 ready members; found ${READY_MEMBERS}."

[[ -n "${PRIMARY_POD}" ]] ||
    fail "Unable to identify MongoDB PRIMARY."

[[ -n "${SECONDARY_POD}" ]] ||
    fail "Unable to identify MongoDB SECONDARY."

[[ "${PRIMARY_POD}" != "${SECONDARY_POD}" ]] ||
    fail "PRIMARY and SECONDARY resolved to the same pod."

log "[OK] Three-member replica-set topology verified."

###############################################################################
# STEP 2 — Verify PRIMARY / SECONDARY states
###############################################################################

log ""
log "[STEP 2] Verify PRIMARY and SECONDARY states"

PRIMARY_HELLO="$(
    mongo_cluster_eval_on_pod "${PRIMARY_POD}" \
        'JSON.stringify(db.hello())'
)"

SECONDARY_HELLO="$(
    mongo_cluster_eval_on_pod "${SECONDARY_POD}" \
        'JSON.stringify(db.hello())'
)"

printf '%s\n' "${PRIMARY_HELLO}" \
    > "${EVIDENCE_DIR}/primary_hello.json"

printf '%s\n' "${SECONDARY_HELLO}" \
    > "${EVIDENCE_DIR}/secondary_hello.json"

PRIMARY_WRITABLE="$(
    printf '%s\n' "${PRIMARY_HELLO}" |
        python3 -c '
import json, sys
data=json.load(sys.stdin)
print("true" if data.get("isWritablePrimary") else "false")
'
)"

SECONDARY_STATE="$(
    printf '%s\n' "${SECONDARY_HELLO}" |
        python3 -c '
import json, sys
data=json.load(sys.stdin)
print(data.get("secondary", False))
'
)"

[[ "${PRIMARY_WRITABLE}" == "true" ]] ||
    fail "Current PRIMARY does not report isWritablePrimary=true."

[[ "${SECONDARY_STATE}" == "True" ]] ||
    fail "Selected SECONDARY does not report secondary=true."

log "[OK] PRIMARY is writable."
log "[OK] SECONDARY is in secondary state."

###############################################################################
# STEP 3 — Capture initial replica-set state
###############################################################################

log ""
log "[STEP 3] Capture initial replica-set replication state"

mongo_cluster_eval_on_pod "${PRIMARY_POD}" \
    "JSON.stringify(db.adminCommand({replSetGetStatus: 1}))" \
    > "${EVIDENCE_DIR}/replset_status_before.json"

mongo_cluster_eval_on_pod "${PRIMARY_POD}" \
    "JSON.stringify(db.getSiblingDB('local').oplog.rs.find().sort({ts:-1}).limit(1).next())" \
    > "${EVIDENCE_DIR}/oplog_latest_before.json"

log "[OK] Initial replica-set state captured."

###############################################################################
# STEP 4 — SELECT before INSERT and write unique marker on PRIMARY
###############################################################################

log ""
log "[STEP 4] SELECT from replication_test on PRIMARY before INSERT"

MARKER="mongodb-replication-${TIMESTAMP}"

mongo_database_eval_on_pod "${PRIMARY_POD}" \
    "db.getSiblingDB('${DATABASE}').getCollection('replication_test').deleteMany({}); JSON.stringify(db.getSiblingDB('${DATABASE}').getCollection('replication_test').find().sort({_id: 1}).toArray())" \
    | tee "${EVIDENCE_DIR}/table_before_insert.json"

log "[STEP 4] INSERT replication document on PRIMARY"
mongo_database_eval_on_pod "${PRIMARY_POD}" \
    "db.getSiblingDB('${DATABASE}').getCollection('replication_test').insertOne({_id: '${MARKER}', test: 'mongodb-kubernetes-replication', marker: '${MARKER}', updatedAt: new Date()}); JSON.stringify(db.getSiblingDB('${DATABASE}').getCollection('replication_test').find().sort({_id: 1}).toArray())" \
    | tee "${EVIDENCE_DIR}/table_after_insert_primary.json"

log "[OK] Marker committed on PRIMARY."
log "[INFO] Marker: ${MARKER}"

###############################################################################
# STEP 5 — Wait for marker on SECONDARY
###############################################################################

log ""
log "[STEP 5] Wait for replication marker on SECONDARY"

REPL_WAIT_START="${SECONDS}"
if wait_for_marker "${SECONDARY_POD}" "${MARKER}"; then
    REPL_SECONDS="$((SECONDS - REPL_WAIT_START))"
    log "[OK] Replication marker reached SECONDARY."
else
    fail "Replication marker did not reach SECONDARY within ${REPLICATION_TIMEOUT_SECONDS}s."
fi

###############################################################################
# STEP 6 — Validate replicated document
###############################################################################

log ""
log "[STEP 6] Validate replicated document"

mongo_database_eval_on_pod "${SECONDARY_POD}" \
    "JSON.stringify(db.getSiblingDB('${DATABASE}').getCollection('replication_test').find().sort({_id: 1}).toArray())" \
    | tee "${EVIDENCE_DIR}/table_after_replication_secondary.json"

PRIMARY_DOCUMENT="$(
    mongo_database_eval_on_pod "${PRIMARY_POD}" \
        "JSON.stringify(
            db.getSiblingDB('${DATABASE}')
              .getCollection('replication_test')
              .findOne({_id: '${MARKER}'})
        )"
)"

SECONDARY_DOCUMENT="$(
    mongo_database_eval_on_pod "${SECONDARY_POD}" \
        "JSON.stringify(
            db.getSiblingDB('${DATABASE}')
              .getCollection('replication_test')
              .findOne({_id: '${MARKER}'})
        )"
)"

printf '%s\n' "${PRIMARY_DOCUMENT}" \
    > "${EVIDENCE_DIR}/primary_marker.json"

printf '%s\n' "${SECONDARY_DOCUMENT}" \
    > "${EVIDENCE_DIR}/secondary_marker.json"

[[ -n "${PRIMARY_DOCUMENT}" ]] ||
    fail "Replication marker is missing from PRIMARY."

[[ -n "${SECONDARY_DOCUMENT}" ]] ||
    fail "Replication marker is missing from SECONDARY."

PRIMARY_MARKER="$(
    printf '%s\n' "${PRIMARY_DOCUMENT}" |
        python3 -c '
import json, sys
data=json.load(sys.stdin)
print(data.get("marker", ""))
'
)"

SECONDARY_MARKER="$(
    printf '%s\n' "${SECONDARY_DOCUMENT}" |
        python3 -c '
import json, sys
data=json.load(sys.stdin)
print(data.get("marker", ""))
'
)"

[[ "${PRIMARY_MARKER}" == "${MARKER}" ]] ||
    fail "PRIMARY marker value does not match expected marker."

[[ "${SECONDARY_MARKER}" == "${MARKER}" ]] ||
    fail "SECONDARY marker value does not match expected marker."

log "[OK] PRIMARY marker verified: ${PRIMARY_MARKER}"
log "[OK] SECONDARY marker verified: ${SECONDARY_MARKER}"
log "[OK] Replicated document matches expected marker."

###############################################################################
# STEP 7 — Capture final replica-set state
###############################################################################

log ""
log "[STEP 7] Capture final replica-set replication state"

mongo_cluster_eval_on_pod "${PRIMARY_POD}" \
    "JSON.stringify(db.adminCommand({replSetGetStatus: 1}))" \
    > "${EVIDENCE_DIR}/replset_status_after.json"

mongo_cluster_eval_on_pod "${PRIMARY_POD}" \
    "JSON.stringify(db.getSiblingDB('local').oplog.rs.find().sort({ts:-1}).limit(1).next())" \
    > "${EVIDENCE_DIR}/oplog_latest_after.json"

kubectl get perconaservermongodb "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" \
    -o wide \
    > "${EVIDENCE_DIR}/cluster.txt"

kubectl get pods \
    -n "${NAMESPACE}" \
    -l "app.kubernetes.io/instance=${CLUSTER_NAME}" \
    -o wide \
    > "${EVIDENCE_DIR}/pods.txt" 2>&1 || true

log "[OK] Final replica-set state captured."

###############################################################################
# STEP 8 — Final evidence
###############################################################################

log ""
log "[STEP 8] Write replication assessment evidence"

{
    printf '%s\n' "MongoDB Kubernetes Replica Set Replication"
    printf 'Timestamp: %s\n' "${TIMESTAMP}"
    printf '\n'

    printf '%s\n' "TOPOLOGY"
    printf '  Cluster: %s\n' "${CLUSTER_NAME}"
    printf '  Replica set: %s\n' "${REPLICA_SET}"
    printf '  Ready members: %s/3\n' "${READY_MEMBERS}"
    printf '  Primary: %s\n' "${PRIMARY_POD}"
    printf '  Secondary: %s\n' "${SECONDARY_POD}"
    printf '\n'

    printf '%s\n' "TABLE INSERT VERIFICATION"
    printf '  Marker: %s\n' "${MARKER}"
    printf '  QUERY before INSERT: %s\n' "${EVIDENCE_DIR}/table_before_insert.json"
    printf '  QUERY after INSERT on PRIMARY: %s\n' "${EVIDENCE_DIR}/table_after_insert_primary.json"
    printf '  QUERY after replication on SECONDARY: %s\n' "${EVIDENCE_DIR}/table_after_replication_secondary.json"
    printf '  Result: PASS\n'
    printf '\n'

    printf '%s\n' "REPLICATION"
    printf '  Mechanism: MongoDB native replica-set replication\n'
    printf '  Marker: %s\n' "${MARKER}"
    printf '  Primary marker: %s\n' "${PRIMARY_MARKER}"
    printf '  Secondary marker: %s\n' "${SECONDARY_MARKER}"
    printf '  Marker replicated: PASS\n'
    printf '  Data validation: PASS\n'
    printf '\n'

    printf '%s\n' "RESULT"
    printf '%s\n' "  MONGODB REPLICATION: PASS"
} >> "${RESULT_FILE}"

log "[OK] MongoDB replica-set replication verified."
log "[OK] Replication marker reached SECONDARY."
log "[OK] Replicated data matches."
log "[OK] MONGODB REPLICATION: PASS"
log "[OK] Evidence: ${RESULT_FILE}"

# REPLICATION SCORECARD (display only -- subshell + "|| true": it can never
# change the test result)
(
    source "${ROOT_DIR}/shared/lib/replication_scorecard.sh"
    E="${EVIDENCE_DIR}"
    replication_scorecard "MongoDB (PSMDB replica set: primary -> secondary)" "${RESULT_FILE}" \
        "Test document before insert|$(rs_present "${E}/table_before_insert.json" "${MARKER:-}")|-|PASS" \
        "Test document after insert|$(rs_present "${E}/table_after_insert_primary.json" "${MARKER:-}")|$(rs_present "${E}/table_after_replication_secondary.json" "${MARKER:-}")|PASS" \
        "Documents identical|${PRIMARY_MARKER:+yes}|${SECONDARY_MARKER:+yes}|$([[ -n "${PRIMARY_MARKER:-}" && "${PRIMARY_MARKER:-}" == "${SECONDARY_MARKER:-}" ]] && echo PASS || echo FAIL)" \
        "Seen on replica after|-|${REPL_SECONDS:-?}s|PASS" \
        "Replica-set members ready|-|${READY_MEMBERS:-?}/3|$([[ "${READY_MEMBERS:-}" == 3 ]] && echo PASS || echo CHECK)"
) || true
