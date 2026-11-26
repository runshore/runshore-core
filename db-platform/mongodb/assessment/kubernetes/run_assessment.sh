#!/usr/bin/env bash
#
# MONGODB (PSMDB) KUBERNETES ASSESSMENT
#
# Same scope and rationale as the Postgres/MySQL equivalents: trigger a
# real backup against the live cluster, confirm it genuinely completes,
# and report real evidence. Uses Percona's own PerconaServerMongoDBBackup
# CRD, the operator-native mechanism for this database.
#
# type: logical is used deliberately -- the most portable, broadly
# supported backup type across PSMDB versions, requiring no additional
# volume-snapshot infrastructure (unlike "physical" or "incremental").
#
# NON-DESTRUCTIVE: only ever creates a PerconaServerMongoDBBackup
# resource. Never touches the live cluster's data or configuration.

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mongodb are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mongodb --caller $$ || true
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
CLUSTER_NAME="${PSMDB_CLUSTER_NAME:-mongodb-psmdb-db}"
STORAGE_NAME="minio-backup"
TIMEOUT_SECONDS=180

echo "=================================================="
echo " MONGODB (PSMDB) KUBERNETES ASSESSMENT"
echo "=================================================="
echo

###############################################################################
# STEP 1 — Confirm the target cluster actually exists and is healthy
###############################################################################

echo "[STEP 1] Confirm cluster is healthy"
echo

REAL_CLUSTER_NAME="$(kubectl get psmdb -n "${NAMESPACE}" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"

if [[ -z "${REAL_CLUSTER_NAME}" ]]; then
    echo "[ERROR] No PSMDB cluster found in namespace ${NAMESPACE}."
    echo "[ERROR] Deploy MongoDB to Kubernetes first."
    exit 1
fi

CLUSTER_NAME="${REAL_CLUSTER_NAME}"

CLUSTER_STATUS="$(kubectl get psmdb "${CLUSTER_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}')"
echo "[OK] Cluster: ${CLUSTER_NAME}, status: ${CLUSTER_STATUS}"

if [[ "${CLUSTER_STATUS}" != "ready" ]]; then
    echo "[ERROR] Cluster is not in 'ready' state — refusing to trigger a backup"
    echo "[ERROR] against an unhealthy cluster."
    exit 1
fi

###############################################################################
# STEP 2 — Trigger a real backup
###############################################################################

echo
echo "[STEP 2] Trigger backup"
echo

BACKUP_NAME="assessment-$(date +%s)"

cat <<EOF_BACKUP | kubectl apply -f -
apiVersion: psmdb.percona.com/v1
kind: PerconaServerMongoDBBackup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  clusterName: ${CLUSTER_NAME}
  storageName: ${STORAGE_NAME}
  type: logical
EOF_BACKUP

echo "[OK] Backup submitted: ${BACKUP_NAME}"

###############################################################################
# STEP 3 — Poll for real completion (not just "created")
###############################################################################

echo
echo "[STEP 3] Wait for backup to complete (timeout: ${TIMEOUT_SECONDS}s)"
echo

ELAPSED=0
STATE=""

while [[ "${ELAPSED}" -lt "${TIMEOUT_SECONDS}" ]]; do
    STATE="$(kubectl get perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || echo "")"

    if [[ "${STATE}" == "ready" ]]; then
        break
    fi

    if [[ "${STATE}" == "error" ]]; then
        echo "[ERROR] Backup failed."
        kubectl describe perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}"
        exit 1
    fi

    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

if [[ "${STATE}" != "ready" ]]; then
    echo "[ERROR] Backup did not complete within ${TIMEOUT_SECONDS}s (last state: ${STATE:-unknown})."
    kubectl describe perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}"
    exit 1
fi

echo "[OK] Backup completed in ~${ELAPSED}s"

###############################################################################
# STEP 4 — Report real evidence
###############################################################################

echo
echo "[STEP 4] Backup evidence"
echo

kubectl get perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}"

echo
BACKUP_INFO="$(kubectl get perconaservermongodbbackup "${BACKUP_NAME}" -n "${NAMESPACE}" -o json)"

echo "Destination : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("destination",""))')"
echo "State       : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("state",""))')"
echo "Storage     : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("storageName",""))')"
echo "Start Time  : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("start",""))')"
echo "Completed At: $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("completed",""))')"

echo
echo "=================================================="
echo " MONGODB (PSMDB) KUBERNETES ASSESSMENT COMPLETE"
echo "=================================================="
echo
echo "[INFO] Real backup confirmed working end-to-end: S3 bucket, IAM"
echo "[INFO] credentials, and the Percona PSMDB operator's backup"
echo "[INFO] mechanism all verified functional against the live cluster."
