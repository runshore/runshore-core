#!/usr/bin/env bash
#
# CREATE PITR CLONE CLUSTER (Kubernetes / CNPG) — GCP / GCS
#
# Creates a NEW PostgreSQL cluster and performs a real PITR recovery
# from the same GCS Barman Object Store used by platform-postgres.
#
# The source cluster's backup repository is:
#
#   gs://<POSTGRES_GCP_BACKUP_BUCKET>/postgresql
#
# Recovery uses the same Kubernetes Secret and credential key used by
# the live PostgreSQL backup configuration:
#
#   Secret: gcp-backup-creds
#   Key:    GOOGLE_APPLICATION_CREDENTIALS
#
# IMPORTANT:
#   This script does NOT create, modify, stop, or destroy the source
#   platform-postgres cluster.
#
#   It creates only:
#
#       platform-postgres-pitr
#
# The source cluster's Barman serverName is read from its spec (one per
# deployment) so recovery looks under:
#
#   postgresql/<serverName>/base/   (serverName from the cluster spec: dbplat-pg-archive-identity)
#   postgresql/<serverName>/wals/
#
# rather than using the externalClusters entry name.
#
# CNPG 1.30.0 still exposes native Barman Cloud recovery through
# externalClusters.barmanObjectStore. CNPG emits a deprecation warning
# indicating this native integration will be removed in 1.31.0, but the
# installed 1.30.0 CRD explicitly supports googleCredentials here.
#
# NON-DESTRUCTIVE:
#   Existing platform-postgres is never touched.
#
# UNCHANGED (this session): this file is preserved exactly as it was
# before the kubernetes/vm/gcp dispatcher split -- confirmed proven,
# working end to end for GCP, and must not be broken. Both "gcp" and
# Kubernetes and GCP scope now reach this file via create_pitr_clone_cluster.sh's
# new dispatcher, since no separate VM-specific implementation exists
# anywhere in this repository -- see the dispatcher's own header
# comment for the full explanation.
#

set -Eeuo pipefail

RECOVERY_TIMESTAMP="${1:?Usage: $0 <recovery-timestamp-UTC e.g. 2026-08-16 07:05:05.520850+00>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

NAMESPACE="postgres"
SOURCE_CLUSTER_NAME="platform-postgres"
# dbplat-pg-archive-identity: restore from where the running cluster archives
SOURCE_SERVER_NAME="$(kubectl get cluster.postgresql.cnpg.io "${SOURCE_CLUSTER_NAME}" -n "${NAMESPACE}" \
    -o jsonpath='{.spec.backup.barmanObjectStore.serverName}' 2>/dev/null || true)"
SOURCE_SERVER_NAME="${SOURCE_SERVER_NAME:-${SOURCE_CLUSTER_NAME}}"
PITR_CLUSTER_NAME="platform-postgres-pitr"

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/postgres_secrets.env"   # own file, like MySQL / MongoDB -- not ADMIN
GCP_CREDENTIAL_SECRET="gcp-backup-creds"
GCP_CREDENTIAL_KEY="GOOGLE_APPLICATION_CREDENTIALS"

###############################################################################
# Resolve persisted GCS backup bucket
###############################################################################

if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_GCP_BACKUP_BUCKET=" "${SECRETS_ENV}"; then
    BACKUP_BUCKET="$(
        grep "^POSTGRES_GCP_BACKUP_BUCKET=" "${SECRETS_ENV}" \
        | cut -d= -f2-
    )"
elif [[ -n "${POSTGRES_GCP_BACKUP_BUCKET:-}" ]]; then
    BACKUP_BUCKET="${POSTGRES_GCP_BACKUP_BUCKET}"
else
    echo "[ERROR] POSTGRES_GCP_BACKUP_BUCKET is not configured."
    echo "[ERROR] Expected it in:"
    echo "        ${SECRETS_ENV}"
    exit 1
fi

if [[ -z "${BACKUP_BUCKET}" ]]; then
    echo "[ERROR] POSTGRES_GCP_BACKUP_BUCKET resolved to an empty value."
    exit 1
fi

DESTINATION_PATH="gs://${BACKUP_BUCKET}/postgresql"

echo "=================================================="
echo " CREATE PITR CLONE CLUSTER"
echo "=================================================="
echo
echo "Recovery timestamp (UTC): ${RECOVERY_TIMESTAMP}"
echo "Source cluster:           ${SOURCE_CLUSTER_NAME}"
echo "Recovery cluster:         ${PITR_CLUSTER_NAME}"
echo "Backup repository:        ${DESTINATION_PATH}"
echo "Credential Secret:        ${GCP_CREDENTIAL_SECRET}"
echo "Credential key:           ${GCP_CREDENTIAL_KEY}"
echo

###############################################################################
# STEP 1 — Confirm GCS backup storage
###############################################################################

echo "[STEP 1] Confirm GCS backup storage"
echo

if ! gcloud storage buckets describe "gs://${BACKUP_BUCKET}" >/dev/null 2>&1; then
    echo "[ERROR] GCS backup bucket does not exist or is not accessible:"
    echo "        gs://${BACKUP_BUCKET}"
    exit 1
fi

echo "[OK] Backup bucket exists: gs://${BACKUP_BUCKET}"
echo "[OK] Endpoint: Google Cloud Storage"
echo "[OK] Destination: ${DESTINATION_PATH}"

###############################################################################
# STEP 1b — Confirm Kubernetes GCP credential Secret
###############################################################################

echo
echo "[STEP 1b] Confirm GCP recovery credentials"
echo

if ! kubectl get secret "${GCP_CREDENTIAL_SECRET}" \
    -n "${NAMESPACE}" >/dev/null 2>&1; then

    echo "[ERROR] Required Kubernetes Secret not found:"
    echo "        ${GCP_CREDENTIAL_SECRET}"
    exit 1
fi

if ! kubectl get secret "${GCP_CREDENTIAL_SECRET}" \
    -n "${NAMESPACE}" \
    -o jsonpath="{.data.${GCP_CREDENTIAL_KEY}}" \
    | grep -q .; then

    echo "[ERROR] Secret ${GCP_CREDENTIAL_SECRET} does not contain:"
    echo "        ${GCP_CREDENTIAL_KEY}"
    exit 1
fi

echo "[OK] Secret exists: ${GCP_CREDENTIAL_SECRET}"
echo "[OK] Credential key exists: ${GCP_CREDENTIAL_KEY}"

###############################################################################
# STEP 2 — Confirm completed backup exists
###############################################################################

echo
echo "[STEP 2] Confirm completed backup exists for the source cluster"
echo

COMPLETED_BACKUPS="$(
    kubectl get backup \
        -n "${NAMESPACE}" \
        -o jsonpath='{range .items[?(@.status.phase=="completed")]}{.metadata.name}{"\n"}{end}' \
        2>/dev/null || true
)"

if [[ -z "${COMPLETED_BACKUPS}" ]]; then
    echo "[ERROR] No completed Backup resources found in namespace ${NAMESPACE}."
    echo "[ERROR] A PITR clone requires at least one completed backup."
    exit 1
fi

COMPLETED_BACKUP_COUNT="$(printf '%s\n' "${COMPLETED_BACKUPS}" | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"

echo "[OK] ${COMPLETED_BACKUP_COUNT} completed backup(s) found:"
printf '%s\n' "${COMPLETED_BACKUPS}"

###############################################################################
# STEP 2b — Confirm actual GCS base backup exists
###############################################################################

echo
echo "[STEP 2b] Confirm actual GCS base backup exists"
echo

BASE_BACKUP_COUNT="$(
    gcloud storage ls \
        "${DESTINATION_PATH}/${SOURCE_SERVER_NAME}/base/" \
        2>/dev/null \
        | grep -E '/$' \
        | wc -l \
        | tr -d ' '
)"

if [[ "${BASE_BACKUP_COUNT}" -eq 0 ]]; then
    echo "[ERROR] No GCS base-backup directory found under:"
    echo "        ${DESTINATION_PATH}/${SOURCE_SERVER_NAME}/base/"
    exit 1
fi

echo "[OK] ${BASE_BACKUP_COUNT} GCS base-backup director(y/ies) found"

###############################################################################
# STEP 3 — Create PITR clone cluster
###############################################################################

echo
echo "[STEP 3] Create PITR clone cluster"
echo

cat <<EOF_CLUSTER | kubectl apply -f -
apiVersion: postgresql.cnpg.io/v1
kind: Cluster
metadata:
  name: ${PITR_CLUSTER_NAME}
  namespace: ${NAMESPACE}
spec:
  imageName: ghcr.io/cloudnative-pg/postgresql:17

  instances: 1

  storage:
    size: 20Gi

  bootstrap:
    recovery:
      source: ${SOURCE_CLUSTER_NAME}-source
      recoveryTarget:
        targetTime: "${RECOVERY_TIMESTAMP}"

  externalClusters:
    - name: ${SOURCE_CLUSTER_NAME}-source
      barmanObjectStore:
        serverName: ${SOURCE_SERVER_NAME}
        destinationPath: ${DESTINATION_PATH}
        googleCredentials:
          applicationCredentials:
            name: ${GCP_CREDENTIAL_SECRET}
            key: ${GCP_CREDENTIAL_KEY}

  monitoring:
    enablePodMonitor: true
EOF_CLUSTER

echo
echo "[OK] PITR clone submitted"

###############################################################################
# STEP 3b — Work around minikube hostpath permission gap
###############################################################################

if command -v minikube >/dev/null 2>&1; then
    echo
    echo "[STEP 3b] Fixing minikube hostpath permissions for PVC volume"
    echo

    PITR_PVC_NAME="${PITR_CLUSTER_NAME}-1"
    WAIT_ATTEMPTS=0

    while [[ "${WAIT_ATTEMPTS}" -lt 30 ]]; do
        PVC_VOLUME="$(
            kubectl get pvc "${PITR_PVC_NAME}" \
                -n "${NAMESPACE}" \
                -o jsonpath='{.spec.volumeName}' \
                2>/dev/null || true
        )"

        [[ -n "${PVC_VOLUME}" ]] && break

        sleep 1
        WAIT_ATTEMPTS=$((WAIT_ATTEMPTS + 1))
    done

    if [[ -z "${PVC_VOLUME}" ]]; then
        echo "[WARN] PVC ${PITR_PVC_NAME} did not appear within 30s — skipping permission fix."
    else
        HOST_PATH="$(
            kubectl get pv "${PVC_VOLUME}" \
                -o jsonpath='{.spec.hostPath.path}' \
                2>/dev/null || true
        )"

        if [[ -z "${HOST_PATH}" ]]; then
            echo "[WARN] Could not resolve hostPath for volume ${PVC_VOLUME} — skipping permission fix."
        else
            minikube ssh -- "sudo chmod 777 '${HOST_PATH}'"
            echo "[OK] chmod 777 applied to ${HOST_PATH}"
        fi
    fi
else
    echo "[INFO] minikube not detected — skipping hostpath permission workaround."
fi

###############################################################################
# STEP 4 — Wait for clone readiness
###############################################################################

echo
echo "[STEP 4] Wait for clone readiness"
echo

kubectl wait \
    --for=condition=Ready \
    "cluster/${PITR_CLUSTER_NAME}" \
    -n "${NAMESPACE}" \
    --timeout=1800s

echo
echo "[OK] PITR clone ready"

###############################################################################
# STEP 5 — Display cluster state
###############################################################################

echo
echo "[STEP 5] Display cluster state"
echo

kubectl get pods \
    -n "${NAMESPACE}" \
    -l "cnpg.io/cluster=${PITR_CLUSTER_NAME}"

echo
echo "=================================================="
echo " PITR CLONE CLUSTER READY"
echo "=================================================="
echo
echo "[INFO] Original ${SOURCE_CLUSTER_NAME} cluster was never touched."
echo
echo "[INFO] Recovery source:"
echo "       ${DESTINATION_PATH}"
echo
echo "[INFO] Clean up when done:"
echo "       kubectl delete cluster ${PITR_CLUSTER_NAME} -n ${NAMESPACE}"
echo
