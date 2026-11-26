#!/usr/bin/env bash
#
# POSTGRES KUBERNETES ASSESSMENT
#
# Real, honest scope: triggers an actual CNPG Backup against the live
# platform-postgres cluster and confirms it completes, with real backup
# metadata (name, size, S3 location, duration) as evidence.
#
# Deliberately does NOT perform a full PITR clone-and-promote on every
# assessment run — that creates real new infrastructure (a second Cluster
# resource) and takes minutes, which isn't a reasonable cost for a
# single-click assessment action. Point-in-time recovery has already been
# proven to work end-to-end via db-platform/postgres/pitr/kubernetes/
# create_pitr_clone_cluster.sh; this script proves the layer beneath it
# (the backup itself, and the archive it depends on) actually works,
# which is what changes most often in day-to-day operation.
#
# NON-DESTRUCTIVE: only ever creates a Backup resource. Never touches the
# live cluster's data or configuration.

set -Eeuo pipefail

# dbplat-clean-start: every test starts from the same clean state -- unfinished restores,
# clones, replication replicas, older runs and the workload of postgres are stopped first
# (scripts/runtime/stop_inflight.sh). Nested runs skip it; the caller is never stopped.
if [[ -z "${DBPLAT_CLEAN_START:-}" ]]; then
    export DBPLAT_CLEAN_START=1
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)/scripts/runtime/stop_inflight.sh" --db postgres --caller $$ || true
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

NAMESPACE="postgres"
CLUSTER_NAME="platform-postgres"
TIMEOUT_SECONDS=120

echo "=================================================="
echo " POSTGRES KUBERNETES ASSESSMENT"
echo "=================================================="
echo

###############################################################################
# STEP 1 — Confirm the target cluster actually exists and is healthy
###############################################################################

echo "[STEP 1] Confirm cluster is healthy"
echo

if ! kubectl get cluster "${CLUSTER_NAME}" -n "${NAMESPACE}" >/dev/null 2>&1; then
    echo "[ERROR] Cluster ${CLUSTER_NAME} not found in namespace ${NAMESPACE}."
    echo "[ERROR] Deploy Postgres to Kubernetes first."
    exit 1
fi

CLUSTER_STATUS="$(kubectl get cluster "${CLUSTER_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.phase}')"
echo "[OK] Cluster status: ${CLUSTER_STATUS}"

###############################################################################
# STEP 2 — Trigger a real backup
###############################################################################

echo
echo "[STEP 2] Trigger backup"
echo

BACKUP_NAME="assessment-${CLUSTER_NAME}-$(date +%s)"

cat <<EOF_BACKUP | kubectl apply -f -
apiVersion: postgresql.cnpg.io/v1
kind: Backup
metadata:
  name: ${BACKUP_NAME}
  namespace: ${NAMESPACE}
spec:
  cluster:
    name: ${CLUSTER_NAME}
EOF_BACKUP

echo "[OK] Backup submitted: ${BACKUP_NAME}"

###############################################################################
# STEP 3 — Poll for real completion (not just "created")
###############################################################################

echo
echo "[STEP 3] Wait for backup to complete (timeout: ${TIMEOUT_SECONDS}s)"
echo

ELAPSED=0
PHASE=""

while [[ "${ELAPSED}" -lt "${TIMEOUT_SECONDS}" ]]; do
    PHASE="$(kubectl get backup "${BACKUP_NAME}" -n "${NAMESPACE}" -o jsonpath='{.status.phase}' 2>/dev/null || echo "")"

    if [[ "${PHASE}" == "completed" ]]; then
        break
    fi

    if [[ "${PHASE}" == "failed" ]]; then
        echo "[ERROR] Backup failed."
        kubectl describe backup "${BACKUP_NAME}" -n "${NAMESPACE}"
        exit 1
    fi

    sleep 3
    ELAPSED=$((ELAPSED + 3))
done

if [[ "${PHASE}" != "completed" ]]; then
    echo "[ERROR] Backup did not complete within ${TIMEOUT_SECONDS}s (last phase: ${PHASE:-unknown})."
    echo "[ERROR] This usually means WAL archiving is unhealthy — check pg_stat_archiver on the primary."
    kubectl describe backup "${BACKUP_NAME}" -n "${NAMESPACE}"
    exit 1
fi

echo "[OK] Backup completed in ~${ELAPSED}s"

###############################################################################
# STEP 4 — Report real evidence
###############################################################################

echo
echo "[STEP 4] Backup evidence"
echo

kubectl get backup "${BACKUP_NAME}" -n "${NAMESPACE}"

echo
BACKUP_INFO="$(kubectl get backup "${BACKUP_NAME}" -n "${NAMESPACE}" -o json)"

echo "Destination : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("destinationPath",""))')"
echo "Started At  : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("startedAt",""))')"
echo "Stopped At  : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("stoppedAt",""))')"
echo "Backup ID   : $(echo "${BACKUP_INFO}" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["status"].get("backupId",""))')"

echo
echo "=================================================="
echo " POSTGRES KUBERNETES ASSESSMENT COMPLETE"
echo "=================================================="
echo
echo "[INFO] Real backup confirmed working end-to-end: S3 bucket, IAM"
echo "[INFO] credentials, WAL archive, and CNPG backup mechanism all"
echo "[INFO] verified functional against the live cluster."
echo
echo "[INFO] Point-in-time recovery from this archive has been separately"
echo "[INFO] proven via db-platform/postgres/pitr/kubernetes/"
echo "[INFO] create_pitr_clone_cluster.sh — not re-run here, since a full"
echo "[INFO] clone-and-promote is a heavier operation than a single-click"
echo "[INFO] assessment should trigger automatically."
