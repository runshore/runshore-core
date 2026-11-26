mkdir -p db-platform/mysql/replication/kubernetes && cat > db-platform/mysql/replication/kubernetes/run_replication.sh <<'EOF'
#!/usr/bin/env bash

set -euo pipefail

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
REPLICA_IMAGE="mysql:8.0"
REPLICA_SERVER_ID="9001"
REPLICATION_USER="replication"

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

log "Checking existing PXC..."
kubectl get pxc "${PXC_CLUSTER_NAME}" -n "${NAMESPACE}" >/dev/null

PXC_ROOT_PASSWORD="$(
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.root}' | base64 -d
)"

REPLICATION_PASSWORD="$(
    kubectl get secret pxc-db-secrets \
        -n "${NAMESPACE}" \
        -o jsonpath='{.data.replication}' | base64 -d
)"

SOURCE_HOST="${PXC_CLUSTER_NAME}-haproxy.${NAMESPACE}.svc.cluster.local"
SOURCE_PORT="3306"

log "Creating replica Secret..."

kubectl create secret generic "${REPLICA_NAME}-secret" \
    -n "${NAMESPACE}" \
    --from-literal=MYSQL_ROOT_PASSWORD="${PXC_ROOT_PASSWORD}" \
    --from-literal=SOURCE_PASSWORD="${REPLICATION_PASSWORD}" \
    --dry-run=client -o yaml |
    kubectl apply -f -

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
      containers:
        - name: mysql
          image: ${REPLICA_IMAGE}
          args:
            - --server-id=${REPLICA_SERVER_ID}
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

for i in {1..60}; do
    if kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
        mysqladmin -uroot -p"${PXC_ROOT_PASSWORD}" ping >/dev/null 2>&1; then
        break
    fi

    if [[ "${i}" -eq 60 ]]; then
        fail "Replica MySQL did not become ready."
    fi

    sleep 5
done

log "Configuring asynchronous replication..."

kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
    mysql -uroot -p"${PXC_ROOT_PASSWORD}" <<SQL
STOP REPLICA;
RESET REPLICA ALL;

CHANGE REPLICATION SOURCE TO
    SOURCE_HOST='${SOURCE_HOST}',
    SOURCE_PORT=${SOURCE_PORT},
    SOURCE_USER='${REPLICATION_USER}',
    SOURCE_PASSWORD='${REPLICATION_PASSWORD}',
    SOURCE_AUTO_POSITION=1;

START REPLICA;
SQL

log "Waiting for replication threads..."

for i in {1..60}; do
    STATUS="$(
        kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
            mysql -uroot -p"${PXC_ROOT_PASSWORD}" \
            -e "SHOW REPLICA STATUS\G" 2>/dev/null || true
    )"

    IO_RUNNING="$(printf '%s\n' "${STATUS}" | awk -F': ' '/Replica_IO_Running:/ {print $2}')"
    SQL_RUNNING="$(printf '%s\n' "${STATUS}" | awk -F': ' '/Replica_SQL_Running:/ {print $2}')"

    if [[ "${IO_RUNNING}" == "Yes" && "${SQL_RUNNING}" == "Yes" ]]; then
        break
    fi

    if [[ "${i}" -eq 60 ]]; then
        echo "${STATUS}" > "${EVIDENCE_DIR}/replica_status.txt"
        fail "Replication threads did not become healthy."
    fi

    sleep 5
done

log "Validating replicated assessment data..."

kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
    mysql -uroot -p"${PXC_ROOT_PASSWORD}" \
    -e "SELECT order_id, customer_name, order_total FROM mysql_assessment.customer_orders ORDER BY order_id;" \
    > "${EVIDENCE_DIR}/assessment_rows.txt"

kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
    mysql -uroot -p"${PXC_ROOT_PASSWORD}" \
    -e "SHOW REPLICA STATUS\G" \
    > "${EVIDENCE_DIR}/replica_status.txt"

kubectl exec -n "${NAMESPACE}" "${REPLICA_POD}" -- \
    mysql -uroot -p"${PXC_ROOT_PASSWORD}" \
    -e "SELECT @@hostname AS replica_host, @@server_id AS server_id, @@gtid_mode AS gtid_mode, @@read_only AS read_only, @@super_read_only AS super_read_only;" \
    > "${EVIDENCE_DIR}/replica_identity.txt"

kubectl get pod "${REPLICA_POD}" -n "${NAMESPACE}" \
    -o wide > "${EVIDENCE_DIR}/pod.txt"

kubectl get statefulset "${REPLICA_NAME}" -n "${NAMESPACE}" \
    > "${EVIDENCE_DIR}/statefulset.txt"

cat > "${EVIDENCE_DIR}/result.txt" <<RESULT
MySQL asynchronous replication
Timestamp: ${TIMESTAMP}

SOURCE
  PXC cluster: ${PXC_CLUSTER_NAME}
  Source endpoint: ${SOURCE_HOST}:${SOURCE_PORT}

REPLICA
  StatefulSet: ${REPLICA_NAME}
  Pod: ${REPLICA_POD}
  Server ID: ${REPLICA_SERVER_ID}

REPLICATION
  Mode: MySQL asynchronous replication
  Transport: binary log
  Positioning: GTID auto-position
  IO thread: ${IO_RUNNING}
  SQL thread: ${SQL_RUNNING}

RESULT

if grep -q "5001" "${EVIDENCE_DIR}/assessment_rows.txt" &&
   grep -q "5002" "${EVIDENCE_DIR}/assessment_rows.txt" &&
   grep -q "5003" "${EVIDENCE_DIR}/assessment_rows.txt"; then
    echo "Assessment rows replicated: PASS" >> "${EVIDENCE_DIR}/result.txt"
else
    echo "Assessment rows replicated: FAIL" >> "${EVIDENCE_DIR}/result.txt"
    fail "Expected assessment rows were not found on replica."
fi

echo "Evidence directory: ${EVIDENCE_DIR}" >> "${EVIDENCE_DIR}/result.txt"

log "ASYNC MYSQL REPLICATION: PASS"
log "Evidence: ${EVIDENCE_DIR}/result.txt"
EOF

chmod +x db-platform/mysql/replication/kubernetes/run_replication.sh
bash -n db-platform/mysql/replication/kubernetes/run_replication.sh
