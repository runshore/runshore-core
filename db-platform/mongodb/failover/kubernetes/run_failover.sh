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
# MongoDB Kubernetes HA / Failover Demonstration
#
# Purpose:
#   Demonstrate native MongoDB replica-set HA by intentionally terminating
#   the current PRIMARY and proving that:
#
#     1. MongoDB elects a different PRIMARY.
#     2. The new PRIMARY accepts writes.
#     3. The replica set returns to three healthy members.
#     4. Assessment data remains available.
#
# This is an HA test.
# It is NOT a PITR/backup/DR test.
#
# Authentication:
#   Credentials are read from the existing Kubernetes Secret at runtime.
#   No credentials are written to the repository or evidence.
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
EVIDENCE_DIR="${RUNTIME_ROOT}/failover/mongodb/kubernetes/failover_${TIMESTAMP}"
RESULT_FILE="${EVIDENCE_DIR}/result.txt"

mkdir -p "${EVIDENCE_DIR}"

log() {
    printf '%s\n' "$*"
}

fail() {
    # dbplat-failover-evidence: what the cluster did, in this run's own log
    bash "${ROOT_DIR}/platform/lib/failover_evidence.sh" mongodb "${NAMESPACE}" "${CLUSTER_NAME}" 2>&1 || true
    log "[FAIL] $*"
    log "MONGODB KUBERNETES — FAILOVER TEST FAILED"
    log "Evidence: ${RESULT_FILE}"
    exit 1
}

wait_for_condition() {
    local description="$1"
    local timeout="$2"
    local interval="$3"
    shift 3

    local start
    start="$(date +%s)"

    while true; do
        if "$@"; then
            return 0
        fi

        if (( "$(date +%s)" - start >= timeout )); then
            return 1
        fi

        sleep "${interval}"
    done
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

get_member_state() {
    local member="$1"

    get_cluster_json |
        python3 -c '
import json, sys

member_name = sys.argv[1]
data = json.load(sys.stdin)

members = (
    data.get("status", {})
        .get("replsets", {})
        .get("'"${REPLICA_SET}"'", {})
        .get("members", {})
)

member = members.get(member_name, {})
print(member.get("stateStr", "UNKNOWN"))
' "${member}"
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

validate_primary() {
    local pod="$1"

    mongo_cluster_eval_on_pod "${pod}" \
        'if (!db.hello().isWritablePrimary) { quit(1); }'
}

capture_replica_state() {
    local label="$1"

    {
        printf '%s\n' "===== ${label} ====="
        printf 'timestamp=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        printf 'cluster=%s\n' "${CLUSTER_NAME}"
        printf 'replica_set=%s\n' "${REPLICA_SET}"
        printf 'cluster_state=%s\n' "$(get_cluster_state)"
        printf 'ready_members=%s\n' "$(get_ready_count)"
        printf 'primary=%s\n' "$(get_primary_from_status || true)"

        printf '%s\n' "members:"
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
    state = member.get("stateStr", "UNKNOWN")
    print(f"  {name} state={state}")
'
    } >> "${RESULT_FILE}"
}

write_test_marker() {
    local pod="$1"
    local marker="$2"

    mongo_database_eval_on_pod "${pod}" \
        "db.getSiblingDB('${DATABASE}').getCollection('ha_failover_validation').updateOne(
            {_id: '${marker}'},
            {\$set: {
                test: 'mongodb-kubernetes-ha',
                marker: '${marker}',
                updatedAt: new Date()
            }},
            {upsert: true}
        )"
}

verify_test_marker() {
    local pod="$1"
    local marker="$2"

    mongo_database_eval_on_pod "${pod}" \
        "if (
            db.getSiblingDB('${DATABASE}')
              .getCollection('ha_failover_validation')
              .countDocuments({_id: '${marker}'}) !== 1
        ) {
            quit(1);
        }"
}

###############################################################################
# STEP 1 — Kubernetes / PSMDB readiness
###############################################################################

log ""
log "============================================================"
log " MONGODB KUBERNETES HA / FAILOVER DEMONSTRATION"
log "============================================================"
log ""

log "[STEP 1] Validate PSMDB cluster readiness"

kubectl cluster-info >/dev/null 2>&1 ||
    fail "Kubernetes API is unavailable."

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "MongoDB namespace '${NAMESPACE}' does not exist."

kubectl get perconaservermongodb "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "PSMDB resource '${CLUSTER_NAME}' does not exist."

CLUSTER_STATE="$(get_cluster_state)"
READY_MEMBERS="$(get_ready_count)"

[[ "${CLUSTER_STATE}" == "ready" ]] ||
    fail "PSMDB cluster state is '${CLUSTER_STATE}', expected 'ready'."

[[ "${READY_MEMBERS}" == "3" ]] ||
    fail "PSMDB ready members are ${READY_MEMBERS}, expected 3."

log "[OK] PSMDB cluster is ready."
log "[OK] Replica set: ${REPLICA_SET}"
log "[OK] Ready members: ${READY_MEMBERS}/3"

###############################################################################
# STEP 2 — Authentication
###############################################################################

log ""
log "[STEP 2] Load cluster-admin credentials from Kubernetes Secret"

get_credentials

log "[OK] Cluster-admin credentials loaded from Kubernetes Secret."
log "[OK] Credentials are not written to evidence."

###############################################################################
# STEP 3 — Discover current PRIMARY
###############################################################################

log ""
log "[STEP 3] Discover current MongoDB PRIMARY"

INITIAL_PRIMARY="$(get_primary_from_status)"

[[ -n "${INITIAL_PRIMARY}" ]] ||
    fail "Unable to discover current PRIMARY from PSMDB status."

log "[OK] Current PRIMARY: ${INITIAL_PRIMARY}"

validate_primary "${INITIAL_PRIMARY}" ||
    fail "Current PRIMARY '${INITIAL_PRIMARY}' is not writable."

log "[OK] Current PRIMARY is writable."

capture_replica_state "INITIAL REPLICA SET STATE"

###############################################################################
# STEP 4 — Write validation marker
###############################################################################

log ""
log "[STEP 4] Write HA validation marker"

MARKER="ha-${TIMESTAMP}"

write_test_marker "${INITIAL_PRIMARY}" "${MARKER}" ||
    fail "Unable to write HA validation marker."

verify_test_marker "${INITIAL_PRIMARY}" "${MARKER}" ||
    fail "Unable to verify HA validation marker on PRIMARY."

log "[OK] Validation marker written."
log "[OK] Marker: ${MARKER}"

###############################################################################
# STEP 5 — Deliberately terminate PRIMARY
###############################################################################

log ""
log "[STEP 5] Terminate current PRIMARY"
log "[WARNING] This is a deliberate destructive HA test."
log "[INFO] Failure target: ${INITIAL_PRIMARY}"

INITIAL_PRIMARY_UID="$(
    kubectl get pod "${INITIAL_PRIMARY}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.metadata.uid}'
)"

[[ -n "${INITIAL_PRIMARY_UID}" ]] ||
    fail "Unable to capture Pod UID for PRIMARY '${INITIAL_PRIMARY}'."

log "[INFO] Initial PRIMARY Pod UID: ${INITIAL_PRIMARY_UID}"

kubectl delete pod "${INITIAL_PRIMARY}" \
    -n "${NAMESPACE}" \
    --grace-period=0 \
    --force \
    --wait=false >/dev/null 2>&1 ||
    fail "Unable to terminate PRIMARY pod '${INITIAL_PRIMARY}'."

log "[OK] PRIMARY termination requested."

###############################################################################
# STEP 6 — Verify failed PRIMARY is down
###############################################################################

log ""
log "[STEP 6] Verify failed PRIMARY is down"

failed_primary_down() {
    local current_uid

    current_uid="$(
        kubectl get pod "${INITIAL_PRIMARY}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.metadata.uid}' \
            2>/dev/null || true
    )"

    # The original Pod object has disappeared.
    if [[ -z "${current_uid}" ]]; then
        return 0
    fi

    # The StatefulSet/operator recreated the member with the same name.
    # A new UID proves the original failed Pod object was terminated.
    if [[ "${current_uid}" != "${INITIAL_PRIMARY_UID}" ]]; then
        return 0
    fi

    return 1
}

wait_for_condition     "Failed PRIMARY termination"     60     3     failed_primary_down ||
    fail "Failed PRIMARY '${INITIAL_PRIMARY}' is still present after termination request."

log "[OK] Failed PRIMARY is no longer present: ${INITIAL_PRIMARY}"

{
    printf '%s\n' "===== FAILURE TARGET DOWN ====="
    printf 'timestamp=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'failed_primary=%s\n' "${INITIAL_PRIMARY}"
    printf '%s\n' "pod_status=NOT_PRESENT"
} >> "${RESULT_FILE}"

###############################################################################
# STEP 7 — Wait for MongoDB election
###############################################################################

log ""
log "[STEP 7] Wait for MongoDB replica-set election"

NEW_PRIMARY=""

election_check() {
    local candidate

    candidate="$(get_primary_from_status || true)"

    if [[ -n "${candidate}" && "${candidate}" != "${INITIAL_PRIMARY}" ]]; then
        if [[ "$(get_member_state "${candidate}")" == "PRIMARY" ]]; then
            NEW_PRIMARY="${candidate}"
            return 0
        fi
    fi

    return 1
}

wait_for_condition \
    "MongoDB primary election" \
    180 \
    3 \
    election_check ||
    fail "MongoDB did not elect a new PRIMARY within 180 seconds."

log "[OK] New PRIMARY elected: ${NEW_PRIMARY}"

###############################################################################
# STEP 8 — Validate new PRIMARY
###############################################################################

log ""
log "[STEP 7] Validate new PRIMARY"

validate_primary "${NEW_PRIMARY}" ||
    fail "New PRIMARY '${NEW_PRIMARY}' is not writable."

log "[OK] New PRIMARY is writable."

verify_test_marker "${NEW_PRIMARY}" "${MARKER}" ||
    fail "HA validation marker is not visible on the new PRIMARY."

log "[OK] HA validation marker survived failover."

capture_replica_state "POST-ELECTION STATE"

###############################################################################
# STEP 9 — Wait for three healthy members
###############################################################################

log ""
log "[STEP 8] Wait for MongoDB replica set to recover to 3 healthy members"

recovery_check() {
    local ready
    local state
    local primary
    local member_state

    ready="$(get_ready_count)"
    state="$(get_cluster_state)"
    primary="$(get_primary_from_status || true)"
    member_state="$(get_member_state "${NEW_PRIMARY}" || true)"

    [[ "${ready}" == "3" ]] &&
        [[ "${state}" == "ready" ]] &&
        [[ "${primary}" == "${NEW_PRIMARY}" ]] &&
        [[ "${member_state}" == "PRIMARY" ]]
}

wait_for_condition \
    "MongoDB three-member recovery" \
    300 \
    5 \
    recovery_check ||
    fail "MongoDB did not recover to 3 healthy members within 300 seconds."

log "[OK] MongoDB replica set recovered to 3/3 ready members."
log "[OK] PRIMARY remains: ${NEW_PRIMARY}"

###############################################################################
# STEP 10 — Final validation
###############################################################################

log ""
log "[STEP 9] Final HA validation"

validate_primary "${NEW_PRIMARY}" ||
    fail "Final PRIMARY validation failed."

verify_test_marker "${NEW_PRIMARY}" "${MARKER}" ||
    fail "Final data validation failed."

FINAL_READY="$(get_ready_count)"
FINAL_PRIMARY="$(get_primary_from_status)"

[[ "${FINAL_READY}" == "3" ]] ||
    fail "Final ready member count is ${FINAL_READY}, expected 3."

[[ "${FINAL_PRIMARY}" == "${NEW_PRIMARY}" ]] ||
    fail "Final PRIMARY changed unexpectedly."

capture_replica_state "FINAL REPLICA SET STATE"

###############################################################################
# PASS
###############################################################################

{
    printf '%s\n' "============================================================"
    printf '%s\n' "MONGODB KUBERNETES — FAILOVER TEST PASSED"
    printf '%s\n' "============================================================"
    printf 'Failure target : %s\n' "${INITIAL_PRIMARY}"
    printf 'New PRIMARY    : %s\n' "${NEW_PRIMARY}"
    printf 'Replica set    : %s\n' "${REPLICA_SET}"
    printf 'Final members  : %s/3\n' "${FINAL_READY}"
    printf 'Recovery       : automatic MongoDB replica-set election\n'
    printf 'Data validation: PASS\n'
    printf 'Evidence       : %s\n' "${RESULT_FILE}"
} | tee -a "${RESULT_FILE}"

log ""
log "[PASS] MongoDB Kubernetes HA demonstration complete."
log "[PASS] Evidence: ${RESULT_FILE}"
