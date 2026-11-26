#!/usr/bin/env bash
#
# check_postgres_replication.sh
#
# Idempotent, standalone replication verification for the live
# platform-postgres CNPG cluster. Auto-discovers primary/replica pods
# from the Cluster CRD rather than hardcoding pod names -- safe to
# re-run any time. Writes a uniquely-named test row on the primary,
# confirms it appears on a replica, then cleans up via trap regardless
# of outcome, so a failed run never leaves test data behind.
#
# Same logic already proven inside
# db-platform/postgres/assessment/kubernetes/run_assessment.sh's own
# STEP 5 -- extracted here as a reusable, standalone check.

set -Eeuo pipefail

NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
CLUSTER_NAME="${CNPG_CLUSTER_NAME:-platform-postgres}"

echo "=================================================="
echo " POSTGRES REPLICATION CHECK"
echo "=================================================="
echo

if ! kubectl get cluster "${CLUSTER_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER_NAME} not found in namespace ${NAMESPACE}."
    exit 1
fi

echo "[STEP 1] Discover primary and replica"

PRIMARY_POD="$(kubectl get cluster "${CLUSTER_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.currentPrimary}')"

REPLICA_PODS=($(kubectl get pods -n "${NAMESPACE}" \
    -l "cnpg.io/cluster=${CLUSTER_NAME}" \
    -o jsonpath='{.items[*].metadata.name}'))

REPLICA_POD=""
for pod in "${REPLICA_PODS[@]}"; do
    if [[ "${pod}" != "${PRIMARY_POD}" ]]; then
        REPLICA_POD="${pod}"
        break
    fi
done

if [[ -z "${PRIMARY_POD}" || -z "${REPLICA_POD}" ]]; then
    echo "[ERROR] Could not identify a primary and at least one replica pod."
    exit 1
fi

echo "[OK] Primary : ${PRIMARY_POD}"
echo "[OK] Replica : ${REPLICA_POD}"

echo
echo "[STEP 2] Check pg_stat_replication (all replicas)"
echo

kubectl exec -n "${NAMESPACE}" "${PRIMARY_POD}" -c postgres -- \
    psql -U postgres -c "SELECT application_name, state, sync_state, replay_lsn FROM pg_stat_replication;"

echo
echo "[STEP 3] Verify data actually replicates (write on primary, read from replica)"
echo

TEST_TABLE="replication_check_$(date +%s)"
TEST_VALUE="check-$(date +%s)-$$"

cleanup_test_table() {
    kubectl exec -n "${NAMESPACE}" "${PRIMARY_POD}" -c postgres -- \
        psql -U postgres -c "DROP TABLE IF EXISTS ${TEST_TABLE};" \
        >/dev/null 2>&1 || true
}
trap cleanup_test_table EXIT

echo "[INFO] Writing test row on primary (table: ${TEST_TABLE})"
kubectl exec -n "${NAMESPACE}" "${PRIMARY_POD}" -c postgres -- \
    psql -U postgres -c \
    "CREATE TABLE ${TEST_TABLE} (id serial, note text); INSERT INTO ${TEST_TABLE} (note) VALUES ('${TEST_VALUE}');" \
    >/dev/null

echo "[INFO] Waiting for replication to catch up"
sleep 3

echo "[INFO] Reading back from replica"
REPLICA_READ="$(kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -c postgres -- \
    psql -U postgres -t -A -c \
    "SELECT note FROM ${TEST_TABLE} WHERE note = '${TEST_VALUE}';" \
    2>/dev/null || echo "")"

echo
if [[ "$(echo "${REPLICA_READ}" | tr -d '[:space:]')" == "${TEST_VALUE}" ]]; then
    echo "=================================================="
    echo " RESULT: PASS"
    echo "=================================================="
    echo "Row written on primary (${PRIMARY_POD}) confirmed present on replica (${REPLICA_POD})."
    exit 0
else
    echo "=================================================="
    echo " RESULT: FAIL"
    echo "=================================================="
    echo "Row written on primary was NOT found on replica ${REPLICA_POD}."
    exit 1
fi
