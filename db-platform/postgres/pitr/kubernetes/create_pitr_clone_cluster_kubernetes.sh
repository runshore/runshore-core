#!/usr/bin/env bash

set -Eeuo pipefail

RECOVERY_TIMESTAMP="${1:?Usage: $0 <recovery-timestamp-UTC>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
source "${ROOT_DIR}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${ROOT_DIR}" || exit 1

NAMESPACE="postgres"
SOURCE_CLUSTER_NAME="platform-postgres"
# dbplat-pg-archive-identity: restore from where the running cluster archives
SOURCE_SERVER_NAME="$(kubectl get cluster.postgresql.cnpg.io "${SOURCE_CLUSTER_NAME}" -n "${NAMESPACE}" \
    -o jsonpath='{.spec.backup.barmanObjectStore.serverName}' 2>/dev/null || true)"
SOURCE_SERVER_NAME="${SOURCE_SERVER_NAME:-${SOURCE_CLUSTER_NAME}}"
PITR_CLUSTER_NAME="platform-postgres-pitr"

MINIO_ENDPOINT="http://minio.postgres.svc.cluster.local:9000"
MINIO_BUCKET="postgres-backups"
DESTINATION_PATH="s3://${MINIO_BUCKET}/postgresql"

S3_CREDENTIAL_SECRET="s3-backup-creds"
S3_ACCESS_KEY_FIELD="ACCESS_KEY_ID"
S3_SECRET_KEY_FIELD="ACCESS_SECRET_KEY"

MC_IMAGE="${MC_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"

echo
echo "=================================================="
echo " CREATE PITR CLONE CLUSTER"
echo "=================================================="
echo
echo "Recovery timestamp (UTC): ${RECOVERY_TIMESTAMP}"
echo "Source cluster:           ${SOURCE_CLUSTER_NAME}"
echo "Recovery cluster:         ${PITR_CLUSTER_NAME}"
echo "Backup repository:        ${DESTINATION_PATH}"
echo "MinIO endpoint:            ${MINIO_ENDPOINT}"
echo "Credential Secret:        ${S3_CREDENTIAL_SECRET}"
echo "mc image:                 ${MC_IMAGE}"
echo

###############################################################################
# STEP 1 — Confirm MinIO backup storage
###############################################################################

echo "[STEP 1] Confirm MinIO backup storage"
echo

MINIO_CHECK_POD="pitr-minio-check-$(date +%s)"

if ! kubectl run "${MINIO_CHECK_POD}" \
    --rm \
    -i \
    --restart=Never \
    --namespace "${NAMESPACE}" \
    --image="${MC_IMAGE}" \
    --image-pull-policy=IfNotPresent \
    --command -- \
    mc alias set pitrcheck "${MINIO_ENDPOINT}" "${MINIO_ROOT_USER}" "${MINIO_ROOT_PASSWORD}" >/dev/null 2>&1
then
    echo "[ERROR] MinIO endpoint is not reachable."
    exit 1
fi

echo "[OK] MinIO endpoint reachable: ${MINIO_ENDPOINT}"
echo "[OK] Destination: ${DESTINATION_PATH}"

###############################################################################
# STEP 1b — Confirm Kubernetes S3 credential Secret
###############################################################################

echo
echo "[STEP 1b] Confirm Kubernetes S3 recovery credentials"
echo

if ! kubectl get secret "${S3_CREDENTIAL_SECRET}" \
    -n "${NAMESPACE}" >/dev/null 2>&1
then
    echo "[ERROR] Required Kubernetes Secret not found:"
    echo "        ${S3_CREDENTIAL_SECRET}"
    exit 1
fi

ACCESS_KEY_B64="$(
    kubectl get secret "${S3_CREDENTIAL_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.${S3_ACCESS_KEY_FIELD}}"
)"

SECRET_KEY_B64="$(
    kubectl get secret "${S3_CREDENTIAL_SECRET}" \
        -n "${NAMESPACE}" \
        -o jsonpath="{.data.${S3_SECRET_KEY_FIELD}}"
)"

if [[ -z "${ACCESS_KEY_B64}" ]]; then
    echo "[ERROR] Secret ${S3_CREDENTIAL_SECRET} does not contain:"
    echo "        ${S3_ACCESS_KEY_FIELD}"
    exit 1
fi

if [[ -z "${SECRET_KEY_B64}" ]]; then
    echo "[ERROR] Secret ${S3_CREDENTIAL_SECRET} does not contain:"
    echo "        ${S3_SECRET_KEY_FIELD}"
    exit 1
fi

ACCESS_KEY="$(printf '%s' "${ACCESS_KEY_B64}" | base64 -d)"
SECRET_KEY="$(printf '%s' "${SECRET_KEY_B64}" | base64 -d)"

echo "[OK] Secret exists: ${S3_CREDENTIAL_SECRET}"
echo "[OK] Credential keys exist: ${S3_ACCESS_KEY_FIELD}, ${S3_SECRET_KEY_FIELD}"

###############################################################################
# STEP 2 — Confirm completed backup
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

echo "[OK] ${COMPLETED_BACKUP_COUNT} completed backups found:"
printf '%s\n' "${COMPLETED_BACKUPS}"

###############################################################################
# STEP 2b — Confirm actual MinIO base backup exists
###############################################################################

echo
echo "[STEP 2b] Confirm actual MinIO base backup exists"
echo

BASE_BACKUP_POD="pitr-minio-list-$(date +%s)"

BASE_BACKUP_OUTPUT="$(
    kubectl run "${BASE_BACKUP_POD}" \
        --rm \
        -i \
        --restart=Never \
        --namespace "${NAMESPACE}" \
        --image="${MC_IMAGE}" \
        --image-pull-policy=IfNotPresent \
        --env="MINIO_ENDPOINT=${MINIO_ENDPOINT}" \
        --env="MINIO_ACCESS_KEY=${ACCESS_KEY}" \
        --env="MINIO_SECRET_KEY=${SECRET_KEY}" \
        --env="MINIO_BUCKET=${MINIO_BUCKET}" \
        --env="SERVER_NAME=${SOURCE_SERVER_NAME}" \
        --command -- \
        sh -c '
            set -eu

            mc alias set pitrcheck \
                "${MINIO_ENDPOINT}" \
                "${MINIO_ACCESS_KEY}" \
                "${MINIO_SECRET_KEY}" \
                >/dev/null 2>&1

            mc ls \
                "pitrcheck/${MINIO_BUCKET}/postgresql/${SERVER_NAME}/base/"
        ' 2>&1
)"

BASE_BACKUP_STATUS=$?

printf '%s\n' "${BASE_BACKUP_OUTPUT}"

if [[ "${BASE_BACKUP_STATUS}" -ne 0 ]]; then
    echo
    echo "[ERROR] Unable to inspect the MinIO base-backup directory."
    exit 1
fi

BASE_BACKUP_COUNT="$(
    printf '%s\n' "${BASE_BACKUP_OUTPUT}" |
        grep -cE '/$' ||
        true
)"

if [[ "${BASE_BACKUP_COUNT}" -eq 0 ]]; then
    echo
    echo "[ERROR] No MinIO base-backup directory found under:"
    echo "        ${DESTINATION_PATH}/${SOURCE_SERVER_NAME}/base/"
    exit 1
fi

echo "[OK] ${BASE_BACKUP_COUNT} MinIO base-backup directories found"

###############################################################################
# STEP 3 — Create PITR clone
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
        endpointURL: ${MINIO_ENDPOINT}
        s3Credentials:
          accessKeyId:
            name: ${S3_CREDENTIAL_SECRET}
            key: ${S3_ACCESS_KEY_FIELD}
          secretAccessKey:
            name: ${S3_CREDENTIAL_SECRET}
            key: ${S3_SECRET_KEY_FIELD}

  monitoring:
    enablePodMonitor: true
EOF_CLUSTER

echo
echo "[OK] PITR clone submitted"

###############################################################################
# STEP 3b — Minikube hostPath permission workaround
###############################################################################

if command -v minikube >/dev/null 2>&1; then

    echo
    echo "[STEP 3b] Fixing Minikube hostPath permissions for PVC volume"
    echo

    PITR_PVC_NAME="${PITR_CLUSTER_NAME}-1"
    PVC_VOLUME=""
    WAIT_ATTEMPTS=0

    while [[ "${WAIT_ATTEMPTS}" -lt 30 ]]; do

        PVC_VOLUME="$(
            kubectl get pvc "${PITR_PVC_NAME}" \
                -n "${NAMESPACE}" \
                -o jsonpath='{.spec.volumeName}' \
                2>/dev/null || true
        )"

        if [[ -n "${PVC_VOLUME}" ]]; then
            break
        fi

        sleep 1
        WAIT_ATTEMPTS=$((WAIT_ATTEMPTS + 1))
    done

    if [[ -z "${PVC_VOLUME}" ]]; then

        echo "[WARN] PVC ${PITR_PVC_NAME} did not appear within 30s."
        echo "[WARN] Skipping Minikube permission workaround."

    else

        HOST_PATH="$(
            kubectl get pv "${PVC_VOLUME}" \
                -o jsonpath='{.spec.hostPath.path}' \
                2>/dev/null || true
        )"

        if [[ -z "${HOST_PATH}" ]]; then

            echo "[WARN] Could not resolve hostPath for PV ${PVC_VOLUME}."
            echo "[WARN] Skipping Minikube permission workaround."

        else

            minikube ssh -- "sudo chmod 777 '${HOST_PATH}'"

            echo "[OK] chmod 777 applied to ${HOST_PATH}"

        fi
    fi

else

    echo "[INFO] Minikube not detected."
    echo "[INFO] Skipping hostPath permission workaround."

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

kubectl get cluster \
    "${PITR_CLUSTER_NAME}" \
    -n "${NAMESPACE}" \
    -o wide

echo

kubectl get pods \
    -n "${NAMESPACE}" \
    -l "cnpg.io/cluster=${PITR_CLUSTER_NAME}" \
    -o wide

echo

kubectl get pvc \
    -n "${NAMESPACE}" \
    -l "cnpg.io/cluster=${PITR_CLUSTER_NAME}" \
    -o wide

echo
echo "=================================================="
echo " PITR CLONE CLUSTER READY"
echo "=================================================="
echo
echo "[INFO] Original ${SOURCE_CLUSTER_NAME} cluster was never touched."
echo "[INFO] Recovery source: ${DESTINATION_PATH}"
echo "[INFO] Recovery target: ${RECOVERY_TIMESTAMP}"
echo
echo "[INFO] Clean up when done:"
echo "       bash ${ROOT_DIR}/db-platform/postgres/pitr/destroy/destroy_pitr_clone.sh"
echo
