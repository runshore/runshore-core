#!/usr/bin/env bash

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of postgres are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db postgres --caller $$ --keep-workload || true   # dbplat-keep-workload: runs under load
fi

###############################################################################
# PostgreSQL CloudNativePG Kubernetes — Asynchronous Replication Test
#
# Purpose:
#   Prove that the CNPG PRIMARY asynchronously replicates committed
#   PostgreSQL transactions to a CNPG REPLICA through WAL streaming.
#
# This is replication validation, not HA/failover:
#   - no primary termination
#   - no promotion
#   - no backup restore
#   - no PITR
#   - no cluster destruction
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

NAMESPACE="${POSTGRES_NAMESPACE}"
CLUSTER_NAME="${POSTGRES_CLUSTER_NAME}"
DATABASE="${POSTGRES_DATABASE}"
APP_SECRET="${POSTGRES_APP_SECRET}"

RUNTIME_ROOT="${RUNTIME_ROOT:-${ROOT_DIR}/runtime}"
REPLICATION_RUNTIME_ROOT="${RUNTIME_ROOT}/replication/postgres/kubernetes"

TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
EVIDENCE_DIR="${REPLICATION_RUNTIME_ROOT}/replication_${TIMESTAMP}"
EVIDENCE_FILE="${EVIDENCE_DIR}/result.txt"

REPLICATION_TIMEOUT_SECONDS="${REPLICATION_TIMEOUT_SECONDS:-120}"

mkdir -p "${EVIDENCE_DIR}"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" |
        tee -a "${EVIDENCE_FILE}"
}

fail() {
    echo "[ERROR] $*" |
        tee -a "${EVIDENCE_FILE}" >&2
    exit 1
}

get_primary_pod() {
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER_NAME},role=primary" \
        -o jsonpath='{.items[0].metadata.name}'
}

get_replica_pod() {
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER_NAME},role=replica" \
        -o jsonpath='{.items[0].metadata.name}'
}

get_credentials() {
    PG_USER="$(
        kubectl get secret "${APP_SECRET}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.username}' |
            base64 -d
    )"

    PG_PASSWORD="$(
        kubectl get secret "${APP_SECRET}" \
            -n "${NAMESPACE}" \
            -o jsonpath='{.data.password}' |
            base64 -d
    )"

    [[ -n "${PG_USER}" ]] ||
        fail "Secret ${APP_SECRET} contains no username"

    [[ -n "${PG_PASSWORD}" ]] ||
        fail "Secret ${APP_SECRET} contains no password"
}

primary_psql() {
    local sql="$1"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY_POD}" \
        -c postgres \
        -- env PGPASSWORD="${PG_PASSWORD}" \
        psql \
            -h 127.0.0.1 \
            -U "${PG_USER}" \
            -d "${DATABASE}" \
            -tAc "${sql}"
}

replica_psql() {
    local sql="$1"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${REPLICA_POD}" \
        -c postgres \
        -- env PGPASSWORD="${PG_PASSWORD}" \
        psql \
            -h 127.0.0.1 \
            -U "${PG_USER}" \
            -d "${DATABASE}" \
            -tAc "${sql}"
}

primary_psql_display() {
    local sql="$1"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY_POD}" \
        -c postgres \
        -- env PGPASSWORD="${PG_PASSWORD}" \
        psql \
            -h 127.0.0.1 \
            -U "${PG_USER}" \
            -d "${DATABASE}" \
            -P pager=off \
            -c "${sql}"
}

replica_psql_display() {
    local sql="$1"

    kubectl exec \
        -n "${NAMESPACE}" \
        "${REPLICA_POD}" \
        -c postgres \
        -- env PGPASSWORD="${PG_PASSWORD}" \
        psql \
            -h 127.0.0.1 \
            -U "${PG_USER}" \
            -d "${DATABASE}" \
            -P pager=off \
            -c "${sql}"
}

###############################################################################
# PREREQUISITES
###############################################################################

command -v kubectl >/dev/null 2>&1 ||
    fail "kubectl is unavailable"

kubectl get --raw='/readyz' --request-timeout=10s >/dev/null ||
    fail "Kubernetes API is not ready"

kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "PostgreSQL namespace does not exist: ${NAMESPACE}"

kubectl get cluster.postgresql.cnpg.io \
    "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null 2>&1 ||
    fail "CNPG cluster does not exist: ${CLUSTER_NAME}"

###############################################################################
# HEADER
###############################################################################

log ""
log "=================================================="
log " POSTGRESQL CNPG KUBERNETES — ASYNC REPLICATION"
log "=================================================="
log ""
log "Namespace : ${NAMESPACE}"
log "Cluster   : ${CLUSTER_NAME}"
log "Database  : ${DATABASE}"
log ""

###############################################################################
# STEP 1 — Verify CNPG replication topology
###############################################################################

log "[STEP 1] Verify three-instance CNPG replication topology"

SPEC_INSTANCES="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.spec.instances}'
)"

READY_INSTANCES="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.readyInstances}'
)"

CLUSTER_PHASE="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.phase}'
)"

CURRENT_PRIMARY="$(
    kubectl get cluster.postgresql.cnpg.io \
        "${CLUSTER_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.currentPrimary}'
)"

PRIMARY_POD="$(get_primary_pod)"
REPLICA_POD="$(get_replica_pod)"

log "[INFO] Requested instances : ${SPEC_INSTANCES}"
log "[INFO] Ready instances     : ${READY_INSTANCES}"
log "[INFO] Cluster phase       : ${CLUSTER_PHASE}"
log "[INFO] CNPG current primary : ${CURRENT_PRIMARY}"
log "[INFO] Primary pod         : ${PRIMARY_POD}"
log "[INFO] Replica pod         : ${REPLICA_POD}"

[[ "${SPEC_INSTANCES}" == "3" ]] ||
    fail "Expected 3 CNPG instances; found ${SPEC_INSTANCES}"

[[ "${READY_INSTANCES}" == "3" ]] ||
    fail "Expected 3 ready CNPG instances; found ${READY_INSTANCES}"

[[ -n "${CURRENT_PRIMARY}" ]] ||
    fail "CNPG did not report a current primary"

[[ -n "${PRIMARY_POD}" ]] ||
    fail "Unable to identify CNPG primary pod"

[[ -n "${REPLICA_POD}" ]] ||
    fail "Unable to identify CNPG replica pod"

[[ "${PRIMARY_POD}" != "${REPLICA_POD}" ]] ||
    fail "Primary and replica resolved to the same pod"

log "[OK] Three-instance CNPG topology is healthy"
log "[OK] PRIMARY: ${PRIMARY_POD}"
log "[OK] REPLICA: ${REPLICA_POD}"

###############################################################################
# STEP 2 — Verify connectivity
###############################################################################

log ""
log "[STEP 2] Verify PostgreSQL connectivity"

get_credentials

PRIMARY_CONNECTIVITY="$(
    primary_psql "SELECT 1;" |
    xargs
)"

REPLICA_CONNECTIVITY="$(
    replica_psql "SELECT 1;" |
    xargs
)"

[[ "${PRIMARY_CONNECTIVITY}" == "1" ]] ||
    fail "Primary PostgreSQL connectivity failed"

[[ "${REPLICA_CONNECTIVITY}" == "1" ]] ||
    fail "Replica PostgreSQL connectivity failed"

log "[OK] PRIMARY connectivity verified"
log "[OK] REPLICA connectivity verified"

###############################################################################
# STEP 3 — Verify REPLICA is in recovery
###############################################################################

log ""
log "[STEP 3] Verify replica recovery state"

REPLICA_RECOVERY="$(
    replica_psql "SELECT pg_is_in_recovery();" |
    xargs
)"

printf '%s\n' "${REPLICA_RECOVERY}" \
    > "${EVIDENCE_DIR}/replica_recovery.txt"

[[ "${REPLICA_RECOVERY}" == "t" ]] ||
    fail "Replica is not in PostgreSQL recovery mode"

log "[OK] Replica is in recovery mode"

###############################################################################
# STEP 4 — Capture replication state before marker
###############################################################################

log ""
log "[STEP 4] Capture WAL replication state before test transaction"

PRIMARY_LSN_BEFORE="$(
    primary_psql "SELECT pg_current_wal_lsn();" |
    xargs
)"

REPLICA_LSN_BEFORE="$(
    replica_psql "SELECT pg_last_wal_replay_lsn();" |
    xargs
)"

printf '%s\n' "${PRIMARY_LSN_BEFORE}" \
    > "${EVIDENCE_DIR}/primary_lsn_before.txt"

printf '%s\n' "${REPLICA_LSN_BEFORE}" \
    > "${EVIDENCE_DIR}/replica_lsn_before.txt"

kubectl exec \
    -n "${NAMESPACE}" \
    "${PRIMARY_POD}" \
    -c postgres \
    -- env PGPASSWORD="${PG_PASSWORD}" \
    psql \
        -h 127.0.0.1 \
        -U "${PG_USER}" \
        -d postgres \
        -c "
SELECT
    application_name,
    client_addr,
    state,
    sync_state,
    sent_lsn,
    write_lsn,
    flush_lsn,
    replay_lsn
FROM pg_stat_replication;
" \
    > "${EVIDENCE_DIR}/primary_replication_state_before.txt"

log "[INFO] Primary WAL LSN  : ${PRIMARY_LSN_BEFORE}"
log "[INFO] Replica replay LSN: ${REPLICA_LSN_BEFORE}"

###############################################################################
# STEP 5 — Create replication test table and marker
###############################################################################

log ""
log "[STEP 5] SELECT from replication_test on PRIMARY before INSERT"

TEST_VALUE="postgres-replication-$(date '+%Y%m%d_%H%M%S')"

primary_psql "DROP TABLE IF EXISTS replication_test;"
primary_psql "CREATE TABLE replication_test (id BIGSERIAL PRIMARY KEY, created_at TIMESTAMP DEFAULT now(), test_value TEXT);"

primary_psql_display "SELECT * FROM replication_test;" \
    | tee "${EVIDENCE_DIR}/table_before_insert.txt"

log "[STEP 5] INSERT replication row on PRIMARY"
primary_psql "INSERT INTO replication_test (test_value) VALUES ('${TEST_VALUE}');"

primary_psql_display "SELECT * FROM replication_test;" \
    | tee "${EVIDENCE_DIR}/table_after_insert_primary.txt"

log "[OK] Replication marker committed on PRIMARY"
log "[INFO] Marker: ${TEST_VALUE}"

###############################################################################
# STEP 6 — Wait for marker on REPLICA
###############################################################################

log ""
log "[STEP 6] Wait for WAL replay on REPLICA"

MARKER_FOUND="0"
REPL_WAIT_START="${SECONDS}"

MAX_ATTEMPTS=$((REPLICATION_TIMEOUT_SECONDS / 2))

for ((i=1; i<=MAX_ATTEMPTS; i++)); do

    MARKER_RESULT="$(
        replica_psql "
            SELECT count(*)
            FROM replication_test
            WHERE test_value = '${TEST_VALUE}';
        " 2>/dev/null |
        xargs || true
    )"

    if [[ "${MARKER_RESULT}" == "1" ]]; then
        MARKER_FOUND="1"
        break
    fi

    sleep 2
done

[[ "${MARKER_FOUND}" == "1" ]] ||
    fail "Replication marker did not reach REPLICA within ${REPLICATION_TIMEOUT_SECONDS}s"

REPL_SECONDS="$((SECONDS - REPL_WAIT_START))"
log "[OK] Replication marker reached REPLICA"

###############################################################################
# STEP 7 — Validate replicated data
###############################################################################

log ""
log "[STEP 7] Validate replicated data"

replica_psql_display "SELECT * FROM replication_test;" \
    | tee "${EVIDENCE_DIR}/table_after_replication_replica.txt"

PRIMARY_ROW="$(
    primary_psql "
        SELECT
            id || '|' || test_value
        FROM replication_test
        WHERE test_value = '${TEST_VALUE}'
        ORDER BY id DESC
        LIMIT 1;
    " |
    xargs
)"

REPLICA_ROW="$(
    replica_psql "
        SELECT
            id || '|' || test_value
        FROM replication_test
        WHERE test_value = '${TEST_VALUE}'
        ORDER BY id DESC
        LIMIT 1;
    " |
    xargs
)"

printf '%s\n' "${PRIMARY_ROW}" \
    > "${EVIDENCE_DIR}/primary_marker.txt"

printf '%s\n' "${REPLICA_ROW}" \
    > "${EVIDENCE_DIR}/replica_marker.txt"

[[ -n "${PRIMARY_ROW}" ]] ||
    fail "Replication marker is missing from PRIMARY"

[[ -n "${REPLICA_ROW}" ]] ||
    fail "Replication marker is missing from REPLICA"

[[ "${PRIMARY_ROW}" == "${REPLICA_ROW}" ]] ||
    fail "PRIMARY and REPLICA marker rows do not match"

log "[OK] PRIMARY marker: ${PRIMARY_ROW}"
log "[OK] REPLICA marker: ${REPLICA_ROW}"
log "[OK] Replicated data matches"

###############################################################################
# STEP 8 — Capture final replication state
###############################################################################

log ""
log "[STEP 8] Capture final replication state"

PRIMARY_LSN_AFTER="$(
    primary_psql "SELECT pg_current_wal_lsn();" |
    xargs
)"

REPLICA_LSN_AFTER="$(
    replica_psql "SELECT pg_last_wal_replay_lsn();" |
    xargs
)"

REPLICA_DELAY="$(
    replica_psql "
        SELECT COALESCE(
            now() - pg_last_xact_replay_timestamp(),
            interval '0'
        );
    " |
    xargs
)"

FINAL_REPLICA_RECOVERY="$(
    replica_psql "SELECT pg_is_in_recovery();" |
    xargs
)"

printf '%s\n' "${PRIMARY_LSN_AFTER}" \
    > "${EVIDENCE_DIR}/primary_lsn_after.txt"

printf '%s\n' "${REPLICA_LSN_AFTER}" \
    > "${EVIDENCE_DIR}/replica_lsn_after.txt"

printf '%s\n' "${REPLICA_DELAY}" \
    > "${EVIDENCE_DIR}/replication_delay.txt"

printf '%s\n' "${FINAL_REPLICA_RECOVERY}" \
    > "${EVIDENCE_DIR}/replica_recovery_final.txt"

kubectl exec \
    -n "${NAMESPACE}" \
    "${PRIMARY_POD}" \
    -c postgres \
    -- env PGPASSWORD="${PG_PASSWORD}" \
    psql \
        -h 127.0.0.1 \
        -U "${PG_USER}" \
        -d postgres \
        -c "
SELECT
    application_name,
    client_addr,
    state,
    sync_state,
    sent_lsn,
    write_lsn,
    flush_lsn,
    replay_lsn
FROM pg_stat_replication;
" \
    > "${EVIDENCE_DIR}/primary_replication_state_final.txt"

kubectl exec \
    -n "${NAMESPACE}" \
    "${REPLICA_POD}" \
    -c postgres \
    -- env PGPASSWORD="${PG_PASSWORD}" \
    psql \
        -h 127.0.0.1 \
        -U "${PG_USER}" \
        -d postgres \
        -c "
SELECT
    status,
    sender_host,
    sender_port,
    slot_name,
    latest_end_lsn,
    latest_end_time
FROM pg_stat_wal_receiver;
" \
    > "${EVIDENCE_DIR}/replica_wal_receiver.txt"

kubectl get pods \
    -n "${NAMESPACE}" \
    -l "cnpg.io/cluster=${CLUSTER_NAME}" \
    -o wide \
    > "${EVIDENCE_DIR}/pods.txt"

kubectl get cluster.postgresql.cnpg.io \
    "${CLUSTER_NAME}" \
    -n "${NAMESPACE}" \
    -o wide \
    > "${EVIDENCE_DIR}/cluster.txt"

log "[INFO] Primary WAL LSN after marker  : ${PRIMARY_LSN_AFTER}"
log "[INFO] Replica replay LSN after marker: ${REPLICA_LSN_AFTER}"
log "[INFO] Replay delay                   : ${REPLICA_DELAY}"

[[ "${FINAL_REPLICA_RECOVERY}" == "t" ]] ||
    fail "Replica left recovery mode unexpectedly"

###############################################################################
# STEP 9 — Write final evidence
###############################################################################

log ""
log "[STEP 9] Write assessment evidence"

{
    printf '%s\n' "PostgreSQL CNPG Asynchronous Replication"
    printf 'Timestamp: %s\n' "${TIMESTAMP}"
    printf '\n'

    printf '%s\n' "SOURCE"
    printf '  Cluster: %s\n' "${CLUSTER_NAME}"
    printf '  Primary: %s\n' "${PRIMARY_POD}"
    printf '  Database: %s\n' "${DATABASE}"
    printf '\n'

    printf '%s\n' "REPLICA"
    printf '  Replica: %s\n' "${REPLICA_POD}"
    printf '\n'

    printf '%s\n' "REPLICATION"
    printf '  Mechanism: PostgreSQL WAL streaming\n'
    printf '  Replica recovery state: %s\n' "${FINAL_REPLICA_RECOVERY}"
    printf '  Primary WAL before: %s\n' "${PRIMARY_LSN_BEFORE}"
    printf '  Primary WAL after: %s\n' "${PRIMARY_LSN_AFTER}"
    printf '  Replica replay LSN before: %s\n' "${REPLICA_LSN_BEFORE}"
    printf '  Replica replay LSN after: %s\n' "${REPLICA_LSN_AFTER}"
    printf '  Replay delay: %s\n' "${REPLICA_DELAY}"
    printf '\n'

    printf '%s\n' "TABLE INSERT VERIFICATION"
    printf '  Marker: %s\n' "${TEST_VALUE}"
    printf '  SELECT before INSERT: %s\n' "${EVIDENCE_DIR}/table_before_insert.txt"
    printf '  SELECT after INSERT on PRIMARY: %s\n' "${EVIDENCE_DIR}/table_after_insert_primary.txt"
    printf '  SELECT after replication on REPLICA: %s\n' "${EVIDENCE_DIR}/table_after_replication_replica.txt"
    printf '  Result: PASS\n'
    printf '\n'

    printf '%s\n' "DATA VALIDATION"
    printf '  Marker: %s\n' "${TEST_VALUE}"
    printf '  Primary row: %s\n' "${PRIMARY_ROW}"
    printf '  Replica row: %s\n' "${REPLICA_ROW}"
    printf '  Result: PASS\n'
    printf '\n'

    printf '%s\n' "HA SEPARATION"
    printf '  Primary terminated: NO\n'
    printf '  Promotion performed: NO\n'
    printf '  Backup restore performed: NO\n'
    printf '  PITR performed: NO\n'
    printf '\n'

    printf '%s\n' "RESULT"
    printf '%s\n' "  POSTGRESQL REPLICATION: PASS"
    printf '\n'

    printf '%s\n' "Evidence:"
    printf '%s\n' "${EVIDENCE_DIR}"
} > "${EVIDENCE_FILE}"

log "[OK] WAL replication verified"
log "[OK] Replica recovery state verified"
log "[OK] Replication marker reached replica"
log "[OK] Replicated data matches"
log "[OK] POSTGRESQL ASYNC REPLICATION: PASS"
log "[OK] Evidence: ${EVIDENCE_FILE}"

# REPLICATION SCORECARD (display only -- subshell + "|| true": it can never
# change the test result)
(
    source "${ROOT_DIR}/shared/lib/replication_scorecard.sh"
    E="${EVIDENCE_DIR}"
    replication_scorecard "PostgreSQL (CNPG primary -> streaming replica)" "${EVIDENCE_FILE}" \
        "Test row before insert|$(rs_present "${E}/table_before_insert.txt" "${TEST_VALUE:-}")|-|PASS" \
        "Test row after insert|$(rs_present "${E}/table_after_insert_primary.txt" "${TEST_VALUE:-}")|$(rs_present "${E}/table_after_replication_replica.txt" "${TEST_VALUE:-}")|PASS" \
        "Rows identical|${PRIMARY_ROW:+yes}|${REPLICA_ROW:+yes}|$([[ -n "${PRIMARY_ROW:-}" && "${PRIMARY_ROW:-}" == "${REPLICA_ROW:-}" ]] && echo PASS || echo FAIL)" \
        "Seen on replica after|-|${REPL_SECONDS:-?}s|PASS" \
        "Replica read-only (recovery)|-|$([[ "${FINAL_REPLICA_RECOVERY:-}" == t ]] && echo yes || echo no)|$([[ "${FINAL_REPLICA_RECOVERY:-}" == t ]] && echo PASS || echo FAIL)"
) || true
