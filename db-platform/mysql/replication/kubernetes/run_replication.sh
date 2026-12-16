#!/usr/bin/env bash

set -euo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mysql are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mysql --caller $$ --keep-workload || true   # dbplat-keep-workload: runs under load
fi

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../../" && pwd
)"

source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
REPLICA_NAME="mysql-async-replica"
REPLICA_SERVICE="${REPLICA_NAME}"
REPLICA_IMAGE="percona/percona-server:8.4.7-7.1" # was 8.0.35-27.1; matches the PXC 8.4 source
REPLICA_SERVER_ID="9001"

SOURCE_HOST="${PXC_CLUSTER_NAME}-haproxy.${NAMESPACE}.svc.cluster.local"
SOURCE_PORT="3306"
SOURCE_USER="replication"

# PXC's own root@% or similar accounts almost certainly already use
# caching_sha2_password, which the async replica's plain (non-SSL)
# connection cannot authenticate with -- confirmed live via
# Last_IO_Error: "Authentication plugin 'caching_sha2_password' reported
# error: Authentication requires secure connection." Rather than every
# replica-provisioning run silently failing on this, the replication
# account is idempotently pinned to mysql_native_password below, before
# the replica ever attempts to connect.
#
# REPLICA_IMAGE (above): was mysql:8.0 (stock community MySQL). Switched
# to percona/percona-server:8.0 -- confirmed live that PXC's binlog
# contains a CREATE FUNCTION ... SONAME 'binlog_utils_udf.so' statement (a
# Percona-specific UDF plugin) as its very first transaction. Stock
# community MySQL does not ship this plugin, so any replica running it
# fails on the first transaction with "Can't open shared library
# 'binlog_utils_udf.so'" -- a structural incompatibility, not a config
# issue. Percona Server for MySQL is Percona's own documented,
# wire-/SQL-compatible drop-in replacement for community MySQL for
# exactly this topology (replicating out of PXC/Percona Server), and
# ships the plugins PXC's binlog assumes exist.
PXC_PRIMARY_POD="${PXC_CLUSTER_NAME}-pxc-0"

RUNTIME_DIR="${RUNTIME_ROOT}/replication/mysql/kubernetes"
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
EVIDENCE_DIR="${RUNTIME_DIR}/replication_${TIMESTAMP}"

mkdir -p "${EVIDENCE_DIR}"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

sql_escape() {
    printf "%s" "$1" | sed "s/'/''/g"
}

log "Waiting for PXC to become ready..."

for i in {1..60}; do
    PXC_STATUS="$(
        kubectl get pxc "${PXC_CLUSTER_NAME}"             -n "${NAMESPACE}"             -o jsonpath='{.status.state}' 2>/dev/null || true

    )"

    if [[ "${PXC_STATUS}" == "ready" ]]; then
        break
    fi

    if [[ "${i}" -eq 60 ]]; then
        fail "PXC did not become ready within 5 minutes. Current status: ${PXC_STATUS:-unknown}"
    fi

    sleep 5
done

log "PXC is ready."

log "Checking existing PXC..."

kubectl get pxc "${PXC_CLUSTER_NAME}" \
    -n "${NAMESPACE}" >/dev/null

PXC_ROOT_PASSWORD="$(
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' |
        base64 -d
)"

SOURCE_PASSWORD="$(
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.replication}' |
        base64 -d
)"

log "Ensuring replication account uses mysql_native_password..."

# Idempotent: ALTER USER ... IDENTIFIED WITH ... is safe to run on every
# invocation, whether the account already uses this plugin or not. Run
# against a single PXC node directly (not through HAProxy) -- Galera
# replicates ALTER USER/GRANT statements cluster-wide via Total Order
# Isolation, so this does not need to be repeated per-node.
SOURCE_PASSWORD_SQL_NATIVE="$(sql_escape "${SOURCE_PASSWORD}")"

kubectl exec -i \
    -n "${NAMESPACE}" \
    "${PXC_PRIMARY_POD}" \
    -c pxc \
    -- mysql \
        -uroot \
        -p"${PXC_ROOT_PASSWORD}" \
        <<SQL
ALTER USER '${SOURCE_USER}'@'%' IDENTIFIED WITH mysql_native_password BY '${SOURCE_PASSWORD_SQL_NATIVE}';
FLUSH PRIVILEGES;
SQL

log "Replication account plugin converged."

# Clean start: remove any replica left by an earlier run (crashed, stopped
# mid-way, older manifest) -- the same teardown the test runs when it ends.
# Kubernetes will not replace a crash-looping StatefulSet pod by itself.
log "Clean start: remove any replica left by an earlier run..."
bash "${SCRIPT_DIR}/teardown_replication.sh"

log "Creating replica credentials..."

if ! kubectl get secret "${REPLICA_NAME}-secret" \
    -n "${NAMESPACE}" >/dev/null 2>&1; then

    REPLICA_ROOT_PASSWORD="$(openssl rand -base64 32)"

    kubectl create secret generic "${REPLICA_NAME}-secret" \
        -n "${NAMESPACE}" \
        --from-literal=MYSQL_ROOT_PASSWORD="${REPLICA_ROOT_PASSWORD}"
fi

REPLICA_ROOT_PASSWORD="$(
    kubectl get secret "${REPLICA_NAME}-secret" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.MYSQL_ROOT_PASSWORD}' |
        base64 -d
)"

# Replication is a TEST: remove the throw-away replica when the test ends
# (pass or fail) -- PostgreSQL/MongoDB test their existing replicas and
# leave nothing behind either. The test's own exit code is kept.
trap 'rc=$?; log "Removing the test replica..."; bash "${SCRIPT_DIR}/teardown_replication.sh" || log "WARNING: replica removal failed -- run ${SCRIPT_DIR}/teardown_replication.sh"; exit ${rc}' EXIT

log "Creating standalone MySQL replica..."

cat <<MANIFEST | kubectl apply -f -
apiVersion: v1
kind: Service
metadata:
  name: ${REPLICA_SERVICE}
  namespace: ${NAMESPACE}
spec:
  clusterIP: None
  selector:
    app: ${REPLICA_NAME}
  ports:
    - name: mysql
      port: 3306
      targetPort: 3306
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: ${REPLICA_NAME}
  namespace: ${NAMESPACE}
spec:
  serviceName: ${REPLICA_SERVICE}
  replicas: 1
  selector:
    matchLabels:
      app: ${REPLICA_NAME}
  template:
    metadata:
      labels:
        app: ${REPLICA_NAME}
    spec:
      # percona/percona-server runs MySQL as uid 1001; cloud disks are
      # root-owned -> let Kubernetes give the disk to group 1001.
      securityContext:
        fsGroup: 1001
        fsGroupChangePolicy: OnRootMismatch
      containers:
        - name: mysql
          image: ${REPLICA_IMAGE}
          args:
            - --server-id=${REPLICA_SERVER_ID}
            - --log-bin=mysql-bin
            - --binlog-format=ROW
            - --gtid-mode=ON
            - --enforce-gtid-consistency=ON
          env:
            - name: MYSQL_ROOT_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: ${REPLICA_NAME}-secret
                  key: MYSQL_ROOT_PASSWORD
          ports:
            - containerPort: 3306
              name: mysql
          volumeMounts:
            - name: mysql-data
              mountPath: /var/lib/mysql
  volumeClaimTemplates:
    - metadata:
        name: mysql-data
      spec:
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: 20Gi
MANIFEST

log "Waiting for replica pod..."

kubectl rollout status \
    statefulset/"${REPLICA_NAME}" \
    -n "${NAMESPACE}" \
    --timeout=300s

REPLICA_POD="${REPLICA_NAME}-0"

log "Waiting for MySQL inside replica..."

# The official mysql:8.0 entrypoint starts mysqld TWICE on first
# initialization: a temporary instance with --skip-networking (bound only
# to the local Unix socket, port 0) to run bootstrap tasks such as setting
# the root password, then shuts it down and starts the real, permanent
# server (bound to port 3306). Both instances briefly log "ready for
# connections". A single successful `mysqladmin ping` can therefore catch
# the transient first instance right as it's shutting down, moments before
# the real server's user/password state is fully settled -- confirmed live
# via container logs showing both "ready for connections" lines roughly a
# second apart. Requiring several CONSECUTIVE successful pings, spaced
# apart, gives a stable window well clear of that transition before
# proceeding, without weakening the authentication check itself.
CONSECUTIVE_REQUIRED=3
consecutive=0

for i in {1..60}; do
    if kubectl exec \
        -n "${NAMESPACE}" \
        "${REPLICA_POD}" \
        -- mysqladmin \
            -uroot \
            -p"${REPLICA_ROOT_PASSWORD}" \
            ping >/dev/null 2>&1; then
        consecutive=$((consecutive + 1))
        if [[ "${consecutive}" -ge "${CONSECUTIVE_REQUIRED}" ]]; then
            break
        fi
    else
        consecutive=0
    fi

    if [[ "${i}" -eq 60 ]]; then
        fail "Replica MySQL did not become ready."
    fi

    sleep 5
done

log "Ensuring assessmentdb exists on PXC..."

ASSESSMENT_DIR="${ROOT_DIR}/db-platform/common/assessments/customer-order-assessment"
MYSQL_SCHEMA_FILE="${ASSESSMENT_DIR}/mysql/schema.sql"
MYSQL_SEED_FILE="${ASSESSMENT_DIR}/mysql/seed.sql"

[[ -f "${MYSQL_SCHEMA_FILE}" ]] ||
    fail "MySQL assessment schema not found: ${MYSQL_SCHEMA_FILE}"

[[ -f "${MYSQL_SEED_FILE}" ]] ||
    fail "MySQL assessment seed not found: ${MYSQL_SEED_FILE}"

kubectl exec -i \
    -n "${NAMESPACE}" \
    "${PXC_PRIMARY_POD}" \
    -c pxc \
    -- env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
    mysql -uroot <<SQL
CREATE DATABASE IF NOT EXISTS assessmentdb;
SQL

ASSESSMENT_EXISTS="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${PXC_PRIMARY_POD}" \
        -c pxc \
        -- env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
        mysql -uroot -Nse \
        "SELECT COUNT(*)
         FROM assessmentdb.customer_orders;"
    2>/dev/null || true
)"

if [[ "${ASSESSMENT_EXISTS}" != "3" ]]; then
    log "Initializing customer_orders assessment data on PXC..."

    kubectl exec -i \
        -n "${NAMESPACE}" \
        "${PXC_PRIMARY_POD}" \
        -c pxc \
        -- env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
        mysql -uroot assessmentdb \
        < "${MYSQL_SCHEMA_FILE}"

    kubectl exec -i \
        -n "${NAMESPACE}" \
        "${PXC_PRIMARY_POD}" \
        -c pxc \
        -- env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
        mysql -uroot assessmentdb \
        < "${MYSQL_SEED_FILE}"
else
    log "assessmentdb customer_orders already contains the expected assessment rows."
fi

log "Assessment database ready."

log "Pre-seeding PXC-internal accounts referenced by the binlog..."

# PXC/the PXC Operator creates and manages some accounts directly on the
# source cluster as part of its own internal reconciliation. Statements
# referencing those accounts can appear in the binlog and therefore must
# have a corresponding account on the standalone replica.
PXC_INTERNAL_ACCOUNTS=(
    "operator"
    "monitor"
    "xtrabackup"
    "replication"
)

log "Seeding replica with existing assessmentdb data..."

kubectl exec -n "${NAMESPACE}" "${PXC_PRIMARY_POD}" -c pxc -- \
    env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
    mysqldump -uroot \
        --single-transaction \
        --set-gtid-purged=ON \
        --databases assessmentdb |
kubectl exec -i -n "${NAMESPACE}" "${REPLICA_POD}" -- \
    env MYSQL_PWD="${REPLICA_ROOT_PASSWORD}" \
    mysql -uroot

log "assessmentdb seeded."
for account in "${PXC_INTERNAL_ACCOUNTS[@]}"; do
    kubectl exec -i \
        -n "${NAMESPACE}" \
        "${REPLICA_POD}" \
        -- mysql \
            -uroot \
            -p"${REPLICA_ROOT_PASSWORD}" \
            <<SQL
CREATE USER IF NOT EXISTS '${account}'@'%' IDENTIFIED BY '$(openssl rand -base64 32)';
SQL
done

log "PXC-internal accounts pre-seeded."

log "Configuring asynchronous replication..."

SOURCE_PASSWORD_SQL="$(sql_escape "${SOURCE_PASSWORD}")"
SOURCE_HOST_SQL="$(sql_escape "${SOURCE_HOST}")"
SOURCE_USER_SQL="$(sql_escape "${SOURCE_USER}")"

# NOTE: kubectl exec does not forward local stdin to the remote process
# unless -i is passed. Without it, this heredoc's SQL never reaches the
# remote `mysql` process -- it receives empty stdin, exits 0 with no
# output, and silently configures nothing. Confirmed live: the block
# below previously "succeeded" (exit 0, no error) while SHOW REPLICA
# STATUS remained completely empty afterward. -i is required here.
kubectl exec -i \
    -n "${NAMESPACE}" \
    "${REPLICA_POD}" \
    -- mysql \
        -uroot \
        -p"${REPLICA_ROOT_PASSWORD}" \
        <<SQL
STOP REPLICA;
RESET REPLICA ALL;

CHANGE REPLICATION SOURCE TO
    SOURCE_HOST = '${SOURCE_HOST_SQL}',
    SOURCE_PORT = ${SOURCE_PORT},
    SOURCE_USER = '${SOURCE_USER_SQL}',
    SOURCE_PASSWORD = '${SOURCE_PASSWORD_SQL}',
    SOURCE_AUTO_POSITION = 1;

START REPLICA;
COMMIT;
SQL

log "Checking replication configuration..."

REPLICA_STATUS="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${REPLICA_POD}" \
        -- mysql \
            -uroot \
            -p"${REPLICA_ROOT_PASSWORD}" \
            -e "SHOW REPLICA STATUS\G"
)"

printf '%s\n' "${REPLICA_STATUS}" \
    > "${EVIDENCE_DIR}/replica_status.txt"

IO_RUNNING="$(
    printf '%s\n' "${REPLICA_STATUS}" |
        awk -F': ' '/Replica_IO_Running:/ {print $2}'
)"

SQL_RUNNING="$(
    printf '%s\n' "${REPLICA_STATUS}" |
        awk -F': ' '/Replica_SQL_Running:/ {print $2}'
)"

if [[ "${IO_RUNNING}" != "Yes" || "${SQL_RUNNING}" != "Yes" ]]; then
    fail "Replication is not healthy. IO=${IO_RUNNING:-unknown} SQL=${SQL_RUNNING:-unknown}"
fi

log "Validating table replication with visible SELECT before/after INSERT..."

TEST_VALUE="mysql-replication-$(date '+%Y%m%d_%H%M%S')"

log "[STEP] SELECT from replication_test on PRIMARY before INSERT"
kubectl exec -n "${NAMESPACE}" "${PXC_PRIMARY_POD}" -c pxc -- \
    env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
    mysql -uroot -e "\
DROP TABLE IF EXISTS assessmentdb.replication_test; \
CREATE TABLE assessmentdb.replication_test (\
    marker VARCHAR(128) PRIMARY KEY,\
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP\
); \
SELECT marker, created_at FROM assessmentdb.replication_test;" \
    | tee "${EVIDENCE_DIR}/table_before_insert.txt"

log "[STEP] INSERT replication row on PRIMARY"
kubectl exec -n "${NAMESPACE}" "${PXC_PRIMARY_POD}" -c pxc -- \
    env MYSQL_PWD="${PXC_ROOT_PASSWORD}" \
    mysql -uroot -e "\
INSERT INTO assessmentdb.replication_test (marker) VALUES ('${TEST_VALUE}'); \
SELECT marker, created_at FROM assessmentdb.replication_test;" \
    | tee "${EVIDENCE_DIR}/table_after_insert_primary.txt"

log "[STEP] Wait for replication row on REPLICA"
REPL_WAIT_START="${SECONDS}"
REPLICATION_ROW_FOUND="0"
for i in {1..60}; do
    COUNT="$(kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
        env MYSQL_PWD="${REPLICA_ROOT_PASSWORD}" \
        mysql -uroot -Nse "SELECT COUNT(*) FROM assessmentdb.replication_test WHERE marker='${TEST_VALUE}';" 2>/dev/null || true)"

    if [[ "${COUNT}" == "1" ]]; then
        REPLICATION_ROW_FOUND="1"
        break
    fi
    sleep 2
done

[[ "${REPLICATION_ROW_FOUND}" == "1" ]] ||
    fail "Replication test row did not reach REPLICA within 120 seconds."
REPL_SECONDS="$((SECONDS - REPL_WAIT_START))"

log "[STEP] SELECT from replication_test on REPLICA after binlog replication"
kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
    env MYSQL_PWD="${REPLICA_ROOT_PASSWORD}" \
    mysql -uroot -e "SELECT marker, created_at FROM assessmentdb.replication_test;" \
    | tee "${EVIDENCE_DIR}/table_after_replication_replica.txt"

kubectl exec \
    -n "${NAMESPACE}" \
    "${REPLICA_POD}" \
    -- mysql \
        -uroot \
        -p"${REPLICA_ROOT_PASSWORD}" \
        -e "SELECT order_id, customer_name, order_total FROM assessmentdb.customer_orders ORDER BY order_id;" \
    > "${EVIDENCE_DIR}/assessment_rows.txt"

kubectl exec \
    -n "${NAMESPACE}" \
    "${REPLICA_POD}" \
    -- mysql \
        -uroot \
        -p"${REPLICA_ROOT_PASSWORD}" \
        -e "SELECT @@hostname AS replica_host, @@server_id AS server_id, @@gtid_mode AS gtid_mode, @@read_only AS read_only, @@super_read_only AS super_read_only;" \
    > "${EVIDENCE_DIR}/replica_identity.txt"

kubectl get pod \
    "${REPLICA_POD}" \
    -n "${NAMESPACE}" \
    -o wide \
    > "${EVIDENCE_DIR}/pod.txt"

kubectl get statefulset \
    "${REPLICA_NAME}" \
    -n "${NAMESPACE}" \
    > "${EVIDENCE_DIR}/statefulset.txt"

if grep -q "5001" "${EVIDENCE_DIR}/assessment_rows.txt" &&
   grep -q "5002" "${EVIDENCE_DIR}/assessment_rows.txt" &&
   grep -q "5003" "${EVIDENCE_DIR}/assessment_rows.txt"; then

    DATA_RESULT="PASS"
else
    DATA_RESULT="FAIL"
fi

cat > "${EVIDENCE_DIR}/result.txt" <<RESULT
MySQL Asynchronous Replication
Timestamp: ${TIMESTAMP}

SOURCE
  Cluster: ${PXC_CLUSTER_NAME}
  Endpoint: ${SOURCE_HOST}:${SOURCE_PORT}
  User: ${SOURCE_USER}

REPLICA
  StatefulSet: ${REPLICA_NAME}
  Pod: ${REPLICA_POD}
  Server ID: ${REPLICA_SERVER_ID}

REPLICATION
  Mode: asynchronous
  Transport: MySQL binary log
  Positioning: GTID auto-position
  Replica IO: ${IO_RUNNING}
  Replica SQL: ${SQL_RUNNING}

TABLE INSERT VERIFICATION
  Marker: ${TEST_VALUE}
  SELECT before INSERT: ${EVIDENCE_DIR}/table_before_insert.txt
  SELECT after INSERT on PRIMARY: ${EVIDENCE_DIR}/table_after_insert_primary.txt
  SELECT after replication on REPLICA: ${EVIDENCE_DIR}/table_after_replication_replica.txt
  Result: PASS

ASSESSMENT DATA
  Replicated rows: ${DATA_RESULT}

Evidence:
${EVIDENCE_DIR}
RESULT

if [[ "${DATA_RESULT}" != "PASS" ]]; then
    fail "Replication threads are healthy but assessment data validation failed."
fi

log "ASYNC MYSQL REPLICATION: PASS"
log "Evidence: ${EVIDENCE_DIR}/result.txt"

# REPLICATION SCORECARD (display only -- subshell + "|| true": it can never
# change the test result; the end-of-test teardown still runs)
(
    source "${ROOT_DIR}/shared/lib/replication_scorecard.sh"
    E="${EVIDENCE_DIR}"
    replication_scorecard "MySQL (PXC -> async replica)" "${E}/result.txt" \
        "Test row before insert|$(rs_present "${E}/table_before_insert.txt" "${TEST_VALUE:-}")|-|PASS" \
        "Test row after insert|$(rs_present "${E}/table_after_insert_primary.txt" "${TEST_VALUE:-}")|$(rs_present "${E}/table_after_replication_replica.txt" "${TEST_VALUE:-}")|PASS" \
        "Seen on replica after|-|${REPL_SECONDS:-?}s|PASS" \
        "Replication threads IO/SQL|-|${IO_RUNNING:-?}/${SQL_RUNNING:-?}|PASS" \
        "Assessment orders 5001-5003|-|$([[ "${DATA_RESULT:-}" == PASS ]] && echo present || echo missing)|${DATA_RESULT:-?}"
) || true
