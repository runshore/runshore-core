#!/usr/bin/env bash
#
# check_mysql_replication.sh
#
# Idempotent, standalone Galera cluster verification for the live PXC
# (Percona XtraDB Cluster) deployment. Auto-discovers pod names rather
# than hardcoding them -- safe to re-run any time.
#
# Galera is multi-primary, not primary/replica like Postgres -- every
# node accepts writes and synchronously certifies them cluster-wide.
# The meaningful signals are wsrep_cluster_size (all nodes present) and
# wsrep_local_state_comment (each node genuinely Synced, not just
# connected). Also proves data actually propagates: writes a uniquely-
# named row on one node, confirms it appears on another, then cleans up
# via trap regardless of outcome.

set -Eeuo pipefail

NAMESPACE="${MYSQL_NAMESPACE:-mysql}"
CLUSTER_NAME="${PXC_CLUSTER_NAME:-pxc-db}"
SECRET_NAME="${PXC_SECRET_NAME:-pxc-db-secrets}"

echo "=================================================="
echo " MYSQL (PXC/GALERA) REPLICATION CHECK"
echo "=================================================="
echo

if ! kubectl get pxc "${CLUSTER_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] PXC cluster ${CLUSTER_NAME} not found in namespace ${NAMESPACE}."
    exit 1
fi

echo "[STEP 1] Discover PXC pods"

PXC_PODS=($(kubectl get pods -n "${NAMESPACE}" \
    -l "app.kubernetes.io/component=pxc" \
    -o jsonpath='{.items[*].metadata.name}'))

if [[ "${#PXC_PODS[@]}" -lt 2 ]]; then
    echo "[ERROR] Need at least 2 PXC pods to verify replication, found: ${#PXC_PODS[@]}"
    exit 1
fi

NODE_A="${PXC_PODS[0]}"
NODE_B="${PXC_PODS[1]}"

echo "[OK] Found ${#PXC_PODS[@]} PXC pods: ${PXC_PODS[*]}"
echo "[OK] Using ${NODE_A} (write) and ${NODE_B} (read) for verification"

ROOT_PASSWORD="$(kubectl get secret "${SECRET_NAME}" -n "${NAMESPACE}" -o jsonpath='{.data.root}' | base64 -d)"

mysql_exec() {
    local pod="$1"
    local query="$2"
    kubectl exec -n "${NAMESPACE}" "${pod}" -c pxc -- \
        mysql -uroot -p"${ROOT_PASSWORD}" -N -e "${query}" 2>/dev/null
}

echo
echo "[STEP 2] Check Galera cluster status (all nodes)"
echo

for pod in "${PXC_PODS[@]}"; do
    echo "--- ${pod} ---"
    kubectl exec -n "${NAMESPACE}" "${pod}" -c pxc -- \
        mysql -uroot -p"${ROOT_PASSWORD}" -e \
        "SHOW STATUS LIKE 'wsrep_cluster_size'; SHOW STATUS LIKE 'wsrep_local_state_comment';" \
        2>/dev/null
    echo
done

echo "[STEP 3] Verify data actually propagates (write on ${NODE_A}, read from ${NODE_B})"
echo

TEST_DB="replcheck_$(date +%s)"
TEST_VALUE="check-$(date +%s)-$$"

cleanup_test_db() {
    mysql_exec "${NODE_A}" "DROP DATABASE IF EXISTS ${TEST_DB};" >/dev/null 2>&1 || true
}
trap cleanup_test_db EXIT

echo "[INFO] Writing test row on ${NODE_A} (database: ${TEST_DB})"
mysql_exec "${NODE_A}" "CREATE DATABASE ${TEST_DB}; CREATE TABLE ${TEST_DB}.t (id INT, note VARCHAR(64)); INSERT INTO ${TEST_DB}.t VALUES (1, '${TEST_VALUE}');" >/dev/null

echo "[INFO] Waiting for Galera certification to propagate"
sleep 3

echo "[INFO] Reading back from ${NODE_B}"
NODE_B_READ="$(mysql_exec "${NODE_B}" "SELECT note FROM ${TEST_DB}.t WHERE note = '${TEST_VALUE}';" || echo "")"

echo
if [[ "$(echo "${NODE_B_READ}" | tr -d '[:space:]')" == "${TEST_VALUE}" ]]; then
    echo "=================================================="
    echo " RESULT: PASS"
    echo "=================================================="
    echo "Row written on ${NODE_A} confirmed present on ${NODE_B}."
    exit 0
else
    echo "=================================================="
    echo " RESULT: FAIL"
    echo "=================================================="
    echo "Row written on ${NODE_A} was NOT found on ${NODE_B}."
    exit 1
fi
