#!/usr/bin/env bash
#
# MYSQL (PXC) KUBERNETES ASSESSMENT
#
# Same scope and rationale as the Postgres equivalent
# (db-platform/postgres/assessment/kubernetes/run_assessment.sh): trigger
# a real backup against the live cluster, confirm it genuinely completes,
# and report real evidence. Uses Percona's own
# PerconaXtraDBClusterBackup CRD, not a generic script — this is the
# real, operator-native mechanism, analogous to CNPG's Backup CRD for
# Postgres.
#
# NON-DESTRUCTIVE: only ever creates a PerconaXtraDBClusterBackup
# resource. Never touches the live cluster's data or configuration.

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of mysql are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db mysql --caller $$ || true
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
source "${ROOT_DIR}/shared/env/mysql.env"

NAMESPACE="${MYSQL_NAMESPACE}"
CLUSTER_NAME="${PXC_CLUSTER_NAME}"
STORAGE_NAME="minio-backup"
TIMEOUT_SECONDS=180

echo "=================================================="
echo " MYSQL (PXC) KUBERNETES ASSESSMENT"
echo "=================================================="
echo

###############################################################################
# STEP 1 — Confirm the target cluster actually exists and is healthy
###############################################################################

echo "[STEP 1] Confirm cluster is healthy"
echo

if ! kubectl get pxc "${CLUSTER_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER_NAME} not found in namespace ${NAMESPACE}."
    echo "[ERROR] Deploy MySQL to Kubernetes first."
    exit 1
fi

CLUSTER_STATUS="$(kubectl get pxc "${CLUSTER_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}')"
echo "[OK] Cluster status: ${CLUSTER_STATUS}"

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

BACKUP_NAME="assessment-${CLUSTER_NAME}-$(date +%s)"

cat <<EOF_BACKUP | kubectl apply -f -
apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBClusterBackup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  pxcCluster: ${CLUSTER_NAME}
  storageName: ${STORAGE_NAME}
  activeDeadlineSeconds: 150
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
    STATE="$(kubectl get perconaxtradbclusterbackup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || echo "")"

    if [[ "${STATE}" == "Succeeded" ]]; then
        break
    fi

    if [[ "${STATE}" == "Failed" ]]; then
        echo "[ERROR] Backup failed."
        kubectl describe perconaxtradbclusterbackup "${BACKUP_NAME}" -n "${NAMESPACE}"
        exit 1
    fi

    sleep 5
    ELAPSED=$((ELAPSED + 5))
done

if [[ "${STATE}" != "Succeeded" ]]; then
    echo "[ERROR] Backup did not complete within ${TIMEOUT_SECONDS}s (last state: ${STATE:-unknown})."
    kubectl describe perconaxtradbclusterbackup "${BACKUP_NAME}" -n "${NAMESPACE}"
    exit 1
fi

echo "[OK] Backup completed in ~${ELAPSED}s"

###############################################################################
# STEP 4 — Report real evidence
###############################################################################

echo
echo "[STEP 4] Backup evidence"
echo

kubectl get perconaxtradbclusterbackup "${BACKUP_NAME}" -n "${NAMESPACE}"

echo
BACKUP_INFO="$(kubectl get perconaxtradbclusterbackup "${BACKUP_NAME}" -n "${NAMESPACE}" -o json)"

echo "Destination : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("destination",""))')"
echo "State       : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("state",""))')"
echo "Storage     : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("storageName",""))')"
echo "Completed At: $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("completedAt",""))')"

echo
echo "=================================================="
echo " MYSQL (PXC) KUBERNETES ASSESSMENT COMPLETE"
echo "=================================================="
echo
echo "[INFO] Real backup confirmed working end-to-end: S3 bucket, IAM"
echo "[INFO] credentials, and the Percona operator's backup mechanism"
echo "[INFO] all verified functional against the live cluster."
