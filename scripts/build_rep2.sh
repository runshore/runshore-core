cat > db-platform/mysql/replication/kubernetes/run_replication.sh <<'EOF'
#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
PXC_NAME="${PXC_CLUSTER_NAME}"

REPLICA_NAME="mysql-async-replica"
REPLICA_SERVICE="${REPLICA_NAME}"
REPLICA_PORT="3306"
REPLICA_DATABASE="${MYSQL_ASSESSMENT_DATABASE:-assessmentdb}"

REPLICA_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD}"

REPLICA_STORAGE="20Gi"
MYSQL_IMAGE="mysql:8.0"

EVIDENCE_ROOT="${ROOT_DIR}/runtime/failover/mysql/kubernetes"
TIMESTAMP="$(date '+%Y%m%d_%H%M%S')"
EVIDENCE_DIR="${EVIDENCE_ROOT}/async_replication_${TIMESTAMP}"
RESULT_FILE="${EVIDENCE_DIR}/result.txt"

mkdir -p "${EVIDENCE_DIR}"

###############################################################################
# Helpers
###############################################################################

log() {
    echo "[INFO] $*"
}

ok() {
    echo "[OK] $*"
}

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

mysql_pxc_password() {
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' |
        base64 -d
}

mysql_replication_password() {
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.replication}' |
        base64 -d
}

replica_mysql() {
    local password="$1"
    shift

    kubectl exec \
        -n "${NAMESPACE}" \
        "${REPLICA_NAME}-0" \
        -c mysql \
        -- \
        mysql \
        -uroot \
        -p"${password}" \
        "$@"
}

pxc_mysql() {
    local pod="$1"
    local password="$2"
    shift 2

    kubectl exec \
        -n "${NAMESPACE}" \
        "${pod}" \
        -c pxc \
        -- \
        mysql \
        -uroot \
        -p"${password}" \
        "$@"
}

###############################################################################
# STEP 1
###############################################################################

echo
echo "============================================================"
echo " MYSQL ASYNCHRONOUS REPLICATION"
echo "============================================================"
echo "Namespace : ${NAMESPACE}"
echo "PXC       : ${PXC_NAME}"
echo "Replica   : ${REPLICA_NAME}"
echo "Database  : ${REPLICA_DATABASE}"
echo

log "Validate existing PXC"

kubectl get pxc "${PXC_NAME}" \
    -n "${NAMESPACE}" >/dev/null ||
    fail "PXC ${PXC_NAME} does not exist"

PXC_ROOT_PASSWORD="$(mysql_pxc_password)"
REPLICATION_PASSWORD="$(mysql_replication_password)"

[[ -n "${PXC_ROOT_PASSWORD}" ]] ||
    fail "Unable to retrieve PXC root credential"

[[ -n "${REPLICATION_PASSWORD}" ]] ||
    fail "Unable to retrieve PXC replication credential"

ok "PXC credentials available"

###############################################################################
# STEP 2
# Verify PXC replication prerequisites
###############################################################################

echo
echo "[STEP 2] Validate PXC binary-log and GTID configuration"

SOURCE_POD="${PXC_NAME}-pxc-0"

SOURCE_STATE="$(
    pxc_mysql "${SOURCE_POD}" "${PXC_ROOT_PASSWORD}" \
        -N -B \
        -e "
            SELECT
                @@version,
                @@binlog_format,
                @@log_bin,
                @@server_id,
                @@gtid_mode,
                @@enforce_gtid_consistency;
        "
)"

echo "${SOURCE_STATE}"

read -r MYSQL_VERSION BINLOG_FORMAT LOG_BIN SERVER_ID GTID_MODE GTID_CONSISTENCY \
    <<< "${SOURCE_STATE}"

[[ "${LOG_BIN}" == "1" ]] ||
    fail "PXC binary logging is not enabled"

[[ "${BINLOG_FORMAT}" == "ROW" ]] ||
    fail "PXC binlog_format must be ROW"

[[ "${SERVER_ID}" =~ ^[1-9][0-9]*$ ]] ||
    fail "PXC server_id is invalid"

[[ "${GTID_MODE}" == "ON" ]] ||
    fail "PXC GTID mode is not ON"

[[ "${GTID_CONSISTENCY}" == "ON" ]] ||
    fail "PXC GTID consistency is not enabled"

ok "PXC async-replication prerequisites validated"

###############################################################################
# STEP 3
###############################################################################

echo
echo "[STEP 3] Validate PXC replication account"

REPL_GRANTS="$(
    pxc_mysql "${SOURCE_POD}" "${PXC_ROOT_PASSWORD}" \
        -N -B \
        -e "SHOW GRANTS FOR 'replication'@'%';"
)"

echo "${REPL_GRANTS}"

echo "${REPL_GRANTS}" |
    grep -q "REPLICATION SLAVE" ||
    fail "replication@% does not have REPLICATION SLAVE privilege"

ok "Replication account validated"

###############################################################################
# STEP 4
# Create replica Secret
###############################################################################

echo
echo "[STEP 4] Create replica credentials"

kubectl create secret generic "${REPLICA_NAME}-credentials" \
    -n "${NAMESPACE}" \
    --from-literal=MYSQL_ROOT_PASSWORD="${REPLICA_ROOT_PASSWORD}" \
    --from-literal=SOURCE_REPLICATION_PASSWORD="${REPLICATION_PASSWORD}" \
    --dry-run=client \
    -o yaml |
    kubectl apply -f -

ok "Replica credentials configured"

###############################################################################
# STEP 5
# StatefulSet / PVC / Service
###############################################################################

echo
echo "[STEP 5] Deploy standalone MySQL replica"

cat <<EOF2 | kubectl apply -f -
apiVersion: v1
kind: Service
metadata:
  name: ${REPLICA_SERVICE}
  namespace: ${NAMESPACE}
  labels:
    app: ${REPLICA_NAME}
spec:
  clusterIP: None
  selector:
    app: ${REPLICA_NAME}
  ports:
    - name: mysql
      port: ${REPLICA_PORT}
      targetPort: ${REPLICA_PORT}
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
      containers:
        - name: mysql
          image: ${MYSQL_IMAGE}
          args:
            - --server-id=9001
            - --log-bin=mysql-bin
            - --binlog-format=ROW
            - --gtid-mode=ON
            - --enforce-gtid-consistency=ON
            - --read-only=ON
            - --super-read-only=ON
          env:
            - name: MYSQL_ROOT_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: ${REPLICA_NAME}-credentials
                  key: MYSQL_ROOT_PASSWORD
          ports:
            - name: mysql
              containerPort: ${REPLICA_PORT}
          volumeMounts:
            - name: data
              mountPath: /var/lib/mysql
          readinessProbe:
            exec:
              command:
                - sh
                - -c
                - >
                  mysqladmin ping
                  -uroot
                  -p"$MYSQL_ROOT_PASSWORD"
                  --silent
            initialDelaySeconds: 15
            periodSeconds: 5
            timeoutSeconds: 5
            failureThreshold: 12
          livenessProbe:
            exec:
              command:
                - sh
                - -c
                - >
                  mysqladmin ping
                  -uroot
                  -p"$MYSQL_ROOT_PASSWORD"
                  --silent
            initialDelaySeconds: 30
            periodSeconds: 10
            timeoutSeconds: 5
            failureThreshold: 6
          resources:
            requests:
              cpu: 500m
              memory: 1Gi
            limits:
              cpu: 1
              memory: 2Gi
  volumeClaimTemplates:
    - metadata:
        name: data
      spec:
        accessModes:
          - ReadWriteOnce
        resources:
          requests:
            storage: ${REPLICA_STORAGE}
EOF2

ok "Replica StatefulSet applied"

###############################################################################
# STEP 6
###############################################################################

echo
echo "[STEP 6] Wait for replica MySQL"

kubectl rollout status \
    statefulset/"${REPLICA_NAME}" \
    -n "${NAMESPACE}" \
    --timeout=300s

kubectl wait \
    --namespace "${NAMESPACE}" \
    --for=condition=ready \
    pod/"${REPLICA_NAME}-0" \
    --timeout=300s

ok "Replica MySQL is Ready"

###############################################################################
# STEP 7
# Initialize database
###############################################################################

echo
echo "[STEP 7] Initialize replica database"

replica_mysql "${REPLICA_ROOT_PASSWORD}" \
    -e "
        CREATE DATABASE IF NOT EXISTS \`${REPLICA_DATABASE}\`;
    "

ok "Replica database available"

###############################################################################
# STEP 8
# Configure GTID replication
###############################################################################

echo
echo "[STEP 8] Configure GTID asynchronous replication"

PXC_SOURCE_HOST="${PXC_NAME}-haproxy.${NAMESPACE}.svc.cluster.local"

REPL_SETUP_SQL="
STOP REPLICA;

CHANGE REPLICATION SOURCE TO
    SOURCE_HOST='${PXC_SOURCE_HOST}',
    SOURCE_PORT=3306,
    SOURCE_USER='replication',
    SOURCE_PASSWORD='${REPLICATION_PASSWORD}',
    SOURCE_AUTO_POSITION=1,
    GET_SOURCE_PUBLIC_KEY=1;

START REPLICA;
"

replica_mysql "${REPLICA_ROOT_PASSWORD}" \
    -e "${REPL_SETUP_SQL}"

ok "GTID asynchronous replication started"

###############################################################################
# STEP 9
###############################################################################

echo
echo "[STEP 9] Validate replica status"

sleep 5

REPLICA_STATUS="$(
    replica_mysql "${REPLICA_ROOT_PASSWORD}" \
        -e "SHOW REPLICA STATUS\G"
)"

echo "${REPLICA_STATUS}"

IO_RUNNING="$(
    echo "${REPLICA_STATUS}" |
        awk -F': ' '/Replica_IO_Running:/ {print $2; exit}'
)"

SQL_RUNNING="$(
    echo "${REPLICA_STATUS}" |
        awk -F': ' '/Replica_SQL_Running:/ {print $2; exit}'
)"

AUTO_POSITION="$(
    echo "${REPLICA_STATUS}" |
        awk -F': ' '/Auto_Position:/ {print $2; exit}'
)"

SOURCE_HOST_STATUS="$(
    echo "${REPLICA_STATUS}" |
        awk -F': ' '/Source_Host:/ {print $2; exit}'
)"

[[ "${IO_RUNNING}" == "Yes" ]] ||
    fail "Replica IO thread is not running"

[[ "${SQL_RUNNING}" == "Yes" ]] ||
    fail "Replica SQL thread is not running"

[[ "${AUTO_POSITION}" == "1" ]] ||
    fail "GTID auto-positioning is not enabled"

ok "Replica IO and SQL threads are running"
ok "GTID auto-positioning is enabled"

###############################################################################
# STEP 10
# Write test
###############################################################################

echo
echo "[STEP 10] Validate replicated assessment data"

PXC_TEST_COUNT="$(
    pxc_mysql "${SOURCE_POD}" "${PXC_ROOT_PASSWORD}" \
        -N -B \
        -e "
            SELECT COUNT(*)
            FROM \`${REPLICA_DATABASE}\`.customer_orders
            WHERE order_id IN (5001,5002,5003);
        "
)"

echo "[INFO] Source assessment rows: ${PXC_TEST_COUNT}"

if [[ "${PXC_TEST_COUNT}" != "3" ]]; then
    fail "Expected three assessment rows on PXC source"
fi

REPLICA_TEST_COUNT="$(
    replica_mysql "${REPLICA_ROOT_PASSWORD}" \
        -N -B \
        -e "
            SELECT COUNT(*)
            FROM \`${REPLICA_DATABASE}\`.customer_orders
            WHERE order_id IN (5001,5002,5003);
        " 2>/dev/null || true
)"

if [[ "${REPLICA_TEST_COUNT}" != "3" ]]; then
    echo "[INFO] Replica does not yet contain assessment rows."
    echo "[INFO] Waiting for asynchronous replication..."

    for i in $(seq 1 30); do
        REPLICA_TEST_COUNT="$(
            replica_mysql "${REPLICA_ROOT_PASSWORD}" \
                -N -B \
                -e "
                    SELECT COUNT(*)
                    FROM \`${REPLICA_DATABASE}\`.customer_orders
                    WHERE order_id IN (5001,5002,5003);
                " 2>/dev/null || true
        )"

        if [[ "${REPLICA_TEST_COUNT}" == "3" ]]; then
            break
        fi

        sleep 2
    done
fi

[[ "${REPLICA_TEST_COUNT}" == "3" ]] ||
    fail "Assessment data did not replicate to MySQL replica"

ok "Assessment data replicated successfully"

###############################################################################
# STEP 11
###############################################################################

echo
echo "[STEP 11] Capture replication evidence"

{
    echo "MYSQL ASYNCHRONOUS REPLICATION"
    echo
    echo "Timestamp       : ${TIMESTAMP}"
    echo "Namespace       : ${NAMESPACE}"
    echo "PXC             : ${PXC_NAME}"
    echo "Replica         : ${REPLICA_NAME}"
    echo "Replica Image   : ${MYSQL_IMAGE}"
    echo
    echo "SOURCE"
    echo "------"
    echo "Source Host     : ${SOURCE_HOST_STATUS}"
    echo "Source Version  : ${MYSQL_VERSION}"
    echo "Binlog Format   : ${BINLOG_FORMAT}"
    echo "Binary Logging  : ${LOG_BIN}"
    echo "Server ID       : ${SERVER_ID}"
    echo "GTID Mode       : ${GTID_MODE}"
    echo
    echo "REPLICA"
    echo "-------"
    echo "IO Thread       : ${IO_RUNNING}"
    echo "SQL Thread      : ${SQL_RUNNING}"
    echo "Auto Position   : ${AUTO_POSITION}"
    echo
    echo "DATA"
    echo "----"
    echo "Source Rows     : ${PXC_TEST_COUNT}"
    echo "Replica Rows    : ${REPLICA_TEST_COUNT}"
    echo
    echo "RESULT"
    echo "------"
    echo "PASS"
} | tee "${RESULT_FILE}"

ok "Evidence written to:"
echo "     ${RESULT_FILE}"

echo
echo "============================================================"
echo " MYSQL ASYNCHRONOUS REPLICATION — PASSED"
echo "============================================================"

unset PXC_ROOT_PASSWORD
unset REPLICATION_PASSWORD
unset REPLICA_ROOT_PASSWORD
