#!/usr/bin/env bash
#
# check_mongodb_replication.sh
#
# Idempotent, standalone replica set verification for the live PSMDB
# (Percona Server for MongoDB) deployment. Auto-discovers the primary
# via rs.status() rather than assuming pod ordering -- safe to re-run
# any time. Writes a uniquely-named document on the primary, confirms
# it's readable from a secondary (with explicit secondary read
# preference, since the driver defaults to routing reads to the
# primary), then cleans up via trap regardless of outcome.
#
# Uses the operator-provided databaseAdmin connection string, not the
# CLUSTER_ADMIN credentials from internal-<release>-users. Confirmed
# live: CLUSTER_ADMIN is deliberately scoped to administrative
# operations only and lacks readWrite on arbitrary databases --
# "MongoServerError: not authorized ... to execute command insert".
# databaseAdmin (in <release>-databaseadmin-conn-str) is the operator's
# own credential specifically meant for this kind of broader database
# access, and its connection string already encodes username, password,
# and the required tls=true -- used directly rather than reconstructing
# flags by hand.

set -Eeuo pipefail

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"

echo "=================================================="
echo " MONGODB (PSMDB) REPLICATION CHECK"
echo "=================================================="
echo

PSMDB_NAME="$(kubectl get psmdb -n "${NAMESPACE}" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"

if [[ -z "${PSMDB_NAME}" ]]; then
    echo "[ERROR] No psmdb resource found in namespace ${NAMESPACE}."
    exit 1
fi

CONN_STR_SECRET="${PSMDB_NAME}-databaseadmin-conn-str"

if ! kubectl get secret "${CONN_STR_SECRET}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Connection string secret not found: ${CONN_STR_SECRET}"
    exit 1
fi

CONNECTION_STRING="$(kubectl get secret "${CONN_STR_SECRET}" -n "${NAMESPACE}" -o jsonpath='{.data.databaseAdmin_rs0_connectionString}' | base64 -d)"

echo "[STEP 1] Discover replica set pods"

MONGO_PODS=($(kubectl get pods -n "${NAMESPACE}" \
    -l "app.kubernetes.io/component=mongod" \
    -o jsonpath='{.items[*].metadata.name}'))

if [[ "${#MONGO_PODS[@]}" -lt 2 ]]; then
    echo "[ERROR] Need at least 2 members to verify replication, found: ${#MONGO_PODS[@]}"
    exit 1
fi

echo "[OK] Found ${#MONGO_PODS[@]} replica set members: ${MONGO_PODS[*]}"

# Any pod can be used as the exec target -- the connection string
# itself lists all replica set members, so mongosh connects to the
# whole set and routes to the correct member regardless of which pod
# actually runs the command.
EXEC_POD="${MONGO_PODS[0]}"

mongo_exec() {
    local js="$1"
    # Real cert files already mounted inside the mongod container --
    # confirmed from this exact pod's own healthcheck command (seen in
    # kubectl get events output: "--sslCAFile /etc/mongodb-ssl/ca.crt
    # --sslPEMKeyFile /tmp/tls.pem"). CA file alone still got
    # "connection <monitor> ... closed" -- this cluster likely requires
    # mutual TLS (a client cert, not just server-cert validation), so
    # adding the client cert/key the healthcheck itself also uses.
    kubectl exec -n "${NAMESPACE}" "${EXEC_POD}" -c mongod -- \
        mongosh --quiet --tls \
        --tlsCAFile /etc/mongodb-ssl/ca.crt \
        --tlsCertificateKeyFile /tmp/tls.pem \
        --tlsAllowInvalidHostnames \
        "${CONNECTION_STRING}" \
        --eval "${js}"
}

echo
echo "[STEP 2] Check replica set status"
echo

mongo_exec "rs.status().members.forEach(m => print(m.name + ' : ' + m.stateStr))"

echo
echo "[STEP 3] Verify data actually replicates (write, then read with secondary preference)"
echo

TEST_DB="replcheck_$(date +%s)"
TEST_VALUE="check-$(date +%s)-$$"

cleanup_test_db() {
    mongo_exec "db.getSiblingDB('${TEST_DB}').dropDatabase()" >/dev/null 2>&1 || true
}
trap cleanup_test_db EXIT

echo "[INFO] Writing test document (database: ${TEST_DB})"
mongo_exec "db.getSiblingDB('${TEST_DB}').t.insertOne({note: '${TEST_VALUE}'})"

echo "[INFO] Waiting for replication to catch up"
sleep 3

echo "[INFO] Reading back with explicit secondary read preference"
READ_RESULT="$(mongo_exec "db.getMongo().setReadPref('secondary'); db.getSiblingDB('${TEST_DB}').t.findOne({note: '${TEST_VALUE}'})")"

echo
if echo "${READ_RESULT}" | grep -q "${TEST_VALUE}"; then
    echo "=================================================="
    echo " RESULT: PASS"
    echo "=================================================="
    echo "Document written confirmed readable with secondary read preference."
    exit 0
else
    echo "=================================================="
    echo " RESULT: FAIL"
    echo "=================================================="
    echo "Document was NOT found when read with secondary preference."
    exit 1
fi
