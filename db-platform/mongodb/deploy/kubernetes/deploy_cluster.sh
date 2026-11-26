#!/usr/bin/env bash
# Helm 4: retry a field-ownership conflict on redeploy (platform/lib/helm_compat.sh)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../platform/lib/helm_compat.sh"

set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
RELEASE="${MONGODB_RELEASE:-mongodb}"
VALUES="${ROOT_DIR}/db-platform/mongodb/manifests/values.yaml"

REQUEST_TIMEOUT="${KUBECTL_REQUEST_TIMEOUT:-10s}"
CREATION_TIMEOUT="${MONGODB_CREATION_TIMEOUT:-300}"
READY_TIMEOUT="${MONGODB_READY_TIMEOUT:-900}"
POLL_INTERVAL="${MONGODB_POLL_INTERVAL:-5}"
TARGET_SIZE="${MONGODB_REPLICA_SIZE:-3}"

SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mongodb_secrets.env"

echo
echo "=========================================="
echo " DEPLOY MONGODB PSMDB CLUSTER"
echo "=========================================="

echo
echo "[STEP 1] Validate prerequisites"

for binary in kubectl helm jq
do
    command -v "${binary}" >/dev/null 2>&1 || {
        echo "[ERROR] ${binary} unavailable"
        exit 1
    }
done

[[ -f "${VALUES}" ]] || {
    echo "[ERROR] MongoDB values file unavailable"
    echo "[ERROR] ${VALUES}"
    exit 1
}

if ! kubectl get --raw='/readyz' \
    --request-timeout="${REQUEST_TIMEOUT}" \
    >/dev/null 2>&1
then
    echo "[ERROR] Kubernetes API unavailable"
    exit 1
fi

echo "[OK] Prerequisites validated"

#
# Provider resolution
#
# deploy.sh is the caller and owns provider-specific backup credential
# provisioning. This script only resolves the active provider so that
# it can consume the resulting backup configuration.
#

read_active_provider() {
    if [[ -n "${CLOUD_PROVIDER:-}" ]]; then
        case "${CLOUD_PROVIDER}" in
            aws|azure|gcp|docker|kubernetes|local)
                echo "${CLOUD_PROVIDER}"
                return
                ;;
            *)
                echo "[ERROR] Unsupported CLOUD_PROVIDER: ${CLOUD_PROVIDER}" >&2
                return 1
                ;;
        esac
    fi

    if [[ ! -f "${SCOPE_FILE}" ]]; then
        echo "local"
        return
    fi

    python3 - "${SCOPE_FILE}" <<'PY'
import json
import sys

try:
    with open(sys.argv[1]) as f:
        data = json.load(f)

    print(data.get("provider", "local"))
except Exception:
    print("local")
PY
}

CLOUD_PROVIDER="$(read_active_provider)"

echo
echo "[INFO] Provider: ${CLOUD_PROVIDER}"

#
# Backup configuration
#
# The caller has already provisioned cloud credentials for cloud scopes.
# This script consumes the persisted runtime values and prepares the
# Kubernetes backup configuration used by the MongoDB Helm release.
#

echo
echo "[STEP 1b] Configure backup storage"

if [[ "${CLOUD_PROVIDER}" == "aws" ]]; then

    echo "[INFO] Provider: aws -- using real S3 backup storage"

    if [[ ! -f "${SECRETS_ENV}" ]]; then
        echo "[ERROR] ${SECRETS_ENV} not found."
        echo "[ERROR] AWS backup credentials must be provisioned by deploy.sh."
        exit 1
    fi

    MONGODB_BACKUP_BUCKET="$(
        grep '^MONGODB_BACKUP_BUCKET=' "${SECRETS_ENV}" |
        cut -d= -f2-
    )"

    if [[ -z "${MONGODB_BACKUP_BUCKET}" ]]; then
        echo "[ERROR] MONGODB_BACKUP_BUCKET not set in ${SECRETS_ENV}."
        exit 1
    fi

    ACCESS_KEY_COUNT="$(
        grep -c '^AWS_ACCESS_KEY_ID=' "${SECRETS_ENV}" || true
    )"
    SECRET_KEY_COUNT="$(
        grep -c '^AWS_SECRET_ACCESS_KEY=' "${SECRETS_ENV}" || true
    )"

    if [[ "${ACCESS_KEY_COUNT}" != "1" ||
          "${SECRET_KEY_COUNT}" != "1" ]]; then
        echo "[ERROR] Expected exactly one AWS access key and one secret key."
        echo "[ERROR] Check ${SECRETS_ENV}; refusing malformed credentials."
        exit 1
    fi

    MONGODB_S3_ACCESS_KEY_ID="$(
        grep '^AWS_ACCESS_KEY_ID=' "${SECRETS_ENV}" |
        cut -d= -f2- | tr -d '\015'
    )"

    MONGODB_S3_SECRET_ACCESS_KEY="$(
        grep '^AWS_SECRET_ACCESS_KEY=' "${SECRETS_ENV}" |
        cut -d= -f2- | tr -d '\015'
    )"

    if [[ -z "${MONGODB_S3_ACCESS_KEY_ID}" ]]; then
        echo "[ERROR] AWS_ACCESS_KEY_ID not set in ${SECRETS_ENV}."
        exit 1
    fi

    if [[ -z "${MONGODB_S3_SECRET_ACCESS_KEY}" ]]; then
        echo "[ERROR] AWS_SECRET_ACCESS_KEY not set in ${SECRETS_ENV}."
        exit 1
    fi

    kubectl create secret generic mongodb-backup-s3-creds \
        --namespace "${NAMESPACE}" \
        --from-literal=AWS_ACCESS_KEY_ID="${MONGODB_S3_ACCESS_KEY_ID}" \
        --from-literal=AWS_SECRET_ACCESS_KEY="${MONGODB_S3_SECRET_ACCESS_KEY}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -

    BACKUP_STORAGE_TYPE="s3"
    BACKUP_REGION="$(bash "${ROOT_DIR}/platform/lib/s3_bucket_region.sh" "${MONGODB_BACKUP_BUCKET}")"
    BACKUP_ENDPOINT=""

    echo "[OK] Backup bucket: ${MONGODB_BACKUP_BUCKET} (real S3)"

elif [[ "${CLOUD_PROVIDER}" == "gcp" ]]; then

    echo "[INFO] Provider: gcp -- using Google Cloud Storage backup storage"
    bash "${SCRIPT_DIR}/setup_gcp_backup.sh"
    MONGODB_BACKUP_BUCKET="$(grep '^MONGODB_GCS_BUCKET=' "${SECRETS_ENV}" | tail -1 | cut -d= -f2-)"
    GCS_ACCESS_KEY="$(grep '^MONGODB_GCS_ACCESS_KEY=' "${SECRETS_ENV}" | tail -1 | cut -d= -f2-)"
    GCS_SECRET_KEY="$(grep '^MONGODB_GCS_SECRET_KEY=' "${SECRETS_ENV}" | tail -1 | cut -d= -f2-)"
    [[ -n "${MONGODB_BACKUP_BUCKET}" && -n "${GCS_ACCESS_KEY}" && -n "${GCS_SECRET_KEY}" ]] || {
        echo "[ERROR] MongoDB GCS backup settings missing in ${SECRETS_ENV}."
        exit 1
    }
    kubectl create secret generic mongodb-backup-s3-creds \
        --namespace "${NAMESPACE}" \
        --from-literal=AWS_ACCESS_KEY_ID="${GCS_ACCESS_KEY}" \
        --from-literal=AWS_SECRET_ACCESS_KEY="${GCS_SECRET_KEY}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -
    BACKUP_STORAGE_TYPE="s3"
    BACKUP_REGION="${GCP_REGION:-europe-west2}"
    BACKUP_ENDPOINT="https://storage.googleapis.com"
    echo "[OK] Backup bucket: ${MONGODB_BACKUP_BUCKET} (Google Cloud Storage)"

elif [[ "${CLOUD_PROVIDER}" == "azure" ]]; then

    echo "[INFO] Provider: azure -- using Azure Blob backup storage"
    bash "${SCRIPT_DIR}/setup_azure_backup.sh"
    AZ_ACCOUNT="$(grep '^MONGODB_AZURE_STORAGE_ACCOUNT=' "${SECRETS_ENV}" | tail -1 | cut -d= -f2-)"
    AZ_KEY="$(grep '^MONGODB_AZURE_STORAGE_KEY=' "${SECRETS_ENV}" | tail -1 | cut -d= -f2-)"
    MONGODB_BACKUP_BUCKET="$(grep '^MONGODB_AZURE_CONTAINER=' "${SECRETS_ENV}" | tail -1 | cut -d= -f2-)"
    [[ -n "${AZ_ACCOUNT}" && -n "${AZ_KEY}" && -n "${MONGODB_BACKUP_BUCKET}" ]] || {
        echo "[ERROR] MongoDB Azure backup settings missing in ${SECRETS_ENV}."
        exit 1
    }
    kubectl create secret generic mongodb-backup-azure-creds \
        --namespace "${NAMESPACE}" \
        --from-literal=AZURE_STORAGE_ACCOUNT_NAME="${AZ_ACCOUNT}" \
        --from-literal=AZURE_STORAGE_ACCOUNT_KEY="${AZ_KEY}" \
        --dry-run=client \
        -o yaml |
        kubectl apply -f -
    BACKUP_STORAGE_TYPE="azure"
    echo "[OK] Backup container: ${MONGODB_BACKUP_BUCKET} (Azure Blob, account ${AZ_ACCOUNT})"

else

    echo "[INFO] Provider: ${CLOUD_PROVIDER} -- using in-cluster MinIO"

    bash "${ROOT_DIR}/db-platform/mongodb/backup/minio/kubernetes/deploy_minio.sh"

    MONGODB_BACKUP_BUCKET="mongodb-backups"
    BACKUP_STORAGE_TYPE="minio"
    BACKUP_REGION="us-east-1"
    BACKUP_ENDPOINT="minio.${NAMESPACE}.svc.cluster.local:9000"

    echo "[OK] Backup bucket: ${MONGODB_BACKUP_BUCKET} (MinIO)"
fi

echo
echo "[STEP 2] Validate namespace"

NAMESPACE_PHASE="$(
    kubectl get namespace "${NAMESPACE}" \
        -o jsonpath='{.status.phase}' \
        2>/dev/null || true
)"

if [[ "${NAMESPACE_PHASE}" == "Terminating" ]]
then
    echo "[ERROR] Namespace ${NAMESPACE} is terminating"
    echo "[ERROR] MongoDB cannot be deployed into a terminating namespace"
    kubectl get namespace "${NAMESPACE}" -o yaml || true
    exit 1
fi

kubectl create namespace "${NAMESPACE}" \
    --dry-run=client \
    -o yaml |
kubectl apply -f -

echo "[OK] Namespace available: ${NAMESPACE}"

echo
echo "[STEP 3] Validate PSMDB operator"

if ! kubectl get deployment psmdb-operator \
    -n "${NAMESPACE}" \
    >/dev/null 2>&1
then
    echo "[ERROR] PSMDB operator unavailable"
    echo "[ERROR] Run deploy_operator.sh before cluster deployment"
    exit 1
fi

kubectl rollout status deployment/psmdb-operator \
    -n "${NAMESPACE}" \
    --timeout="${CREATION_TIMEOUT}s"

echo "[OK] PSMDB operator ready"

echo
echo "[STEP 4] Validate PSMDB Helm chart"

helm show chart percona/psmdb-db >/dev/null

echo "[OK] MongoDB database chart available"

echo
echo "[STEP 5] Converge MongoDB replica set"

# dbplat-mongodb-spread: on a cluster with at least as many nodes as members (the clouds), every member
# MUST be on its own node (antiAffinityTopologyKey kubernetes.io/hostname) -- otherwise the scheduler may put
# two of three on one node and losing that node loses the replica set (VALIDATE "members span 2/3 nodes").
# Fewer nodes (single-node minikube): "none", so it can still deploy. MONGODB_ANTI_AFFINITY overrides.
MONGO_MEMBERS="$(sed -n '/^replsets:/,/^[a-z]/{s/^ *size: *\([0-9][0-9]*\).*/\1/p;}' "${VALUES}" | head -1)"
MONGO_MEMBERS="${MONGO_MEMBERS:-3}"
MONGO_NODES="$( { kubectl get nodes --no-headers 2>/dev/null || true; } | grep -c ' Ready' || true )"
if [[ -n "${MONGODB_ANTI_AFFINITY:-}" ]]; then
    MONGO_AFFINITY_KEY="${MONGODB_ANTI_AFFINITY}"
elif (( MONGO_NODES >= MONGO_MEMBERS )); then
    MONGO_AFFINITY_KEY="kubernetes.io/hostname"
else
    MONGO_AFFINITY_KEY="none"
fi
echo "[INFO] ${MONGO_NODES} Ready node(s), ${MONGO_MEMBERS} members -> anti-affinity: ${MONGO_AFFINITY_KEY}"

if [[ "${CLOUD_PROVIDER}" == "aws" ]]; then

    helm upgrade --install "${RELEASE}" \
        percona/psmdb-db \
        --version 1.23.2 \
        --namespace "${NAMESPACE}" \
        --values "${VALUES}" \
        --set replsets.rs0.affinity.antiAffinityTopologyKey="${MONGO_AFFINITY_KEY}" \
        --set backup.storages.minio-backup.type="${BACKUP_STORAGE_TYPE}" \
        --set backup.storages.minio-backup.s3.bucket="${MONGODB_BACKUP_BUCKET}" \
        --set backup.storages.minio-backup.s3.region="${BACKUP_REGION}" \
        --set backup.storages.minio-backup.s3.credentialsSecret=mongodb-backup-s3-creds

elif [[ "${CLOUD_PROVIDER}" == "gcp" ]]; then

    # Google Cloud Storage through its S3-compatible endpoint (HMAC key)
    helm upgrade --install "${RELEASE}" \
        percona/psmdb-db \
        --version 1.23.2 \
        --namespace "${NAMESPACE}" \
        --values "${VALUES}" \
        --set replsets.rs0.affinity.antiAffinityTopologyKey="${MONGO_AFFINITY_KEY}" \
        --set backup.storages.minio-backup.type=s3 \
        --set backup.storages.minio-backup.s3.bucket="${MONGODB_BACKUP_BUCKET}" \
        --set backup.storages.minio-backup.s3.region="${BACKUP_REGION}" \
        --set-string backup.storages.minio-backup.s3.endpointUrl="${BACKUP_ENDPOINT}" \
        --set backup.storages.minio-backup.s3.credentialsSecret=mongodb-backup-s3-creds

elif [[ "${CLOUD_PROVIDER}" == "azure" ]]; then

    helm upgrade --install "${RELEASE}" \
        percona/psmdb-db \
        --version 1.23.2 \
        --namespace "${NAMESPACE}" \
        --values "${VALUES}" \
        --set replsets.rs0.affinity.antiAffinityTopologyKey="${MONGO_AFFINITY_KEY}" \
        --set backup.storages.minio-backup.type=azure \
        --set backup.storages.minio-backup.azure.container="${MONGODB_BACKUP_BUCKET}" \
        --set backup.storages.minio-backup.azure.prefix=psmdb \
        --set backup.storages.minio-backup.azure.credentialsSecret=mongodb-backup-azure-creds

else

    helm upgrade --install "${RELEASE}" \
        percona/psmdb-db \
        --version 1.23.2 \
        --namespace "${NAMESPACE}" \
        --values "${VALUES}" \
        --set replsets.rs0.affinity.antiAffinityTopologyKey="${MONGO_AFFINITY_KEY}" \
        --set backup.storages.minio-backup.type="${BACKUP_STORAGE_TYPE}" \
        --set backup.storages.minio-backup.minio.bucket="${MONGODB_BACKUP_BUCKET}" \
        --set backup.storages.minio-backup.minio.region="${BACKUP_REGION}" \
        --set backup.storages.minio-backup.minio.credentialsSecret=mongodb-backup-s3-creds \
        --set-string backup.storages.minio-backup.minio.endpointUrl="${BACKUP_ENDPOINT}" \
        --set backup.storages.minio-backup.minio.secure=false

fi

echo
echo "[STEP 6] Discover MongoDB custom resource"

PSMDB_NAME=""
START_TIME="${SECONDS}"

while [[ -z "${PSMDB_NAME}" ]]
do
    PSMDB_NAME="$(
        kubectl get psmdb \
            -n "${NAMESPACE}" \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"

    if [[ -n "${PSMDB_NAME}" ]]
    then
        break
    fi

    if (( SECONDS - START_TIME >= CREATION_TIMEOUT ))
    then
        echo "[ERROR] Timed out waiting for MongoDB CR"
        helm status "${RELEASE}" -n "${NAMESPACE}" || true
        kubectl get events \
            -n "${NAMESPACE}" \
            --sort-by='.lastTimestamp' |
        tail -40 || true
        exit 1
    fi

    echo "[INFO] Waiting for MongoDB CR"
    sleep "${POLL_INTERVAL}"
done

echo "[OK] MongoDB CR discovered: ${PSMDB_NAME}"

echo
echo "[STEP 7] Wait for ${TARGET_SIZE} MongoDB members to be created"

START_TIME="${SECONDS}"
CREATED=0

while true
do
    CREATED="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/component=mongod \
            -o json | \
        jq '.items | length'
    )"

    if (( CREATED >= TARGET_SIZE ))
    then
        echo "[OK] MongoDB members created: ${CREATED}/${TARGET_SIZE}"
        break
    fi

    if (( SECONDS - START_TIME >= CREATION_TIMEOUT ))
    then
        echo "[ERROR] MongoDB member creation timeout: ${CREATED}/${TARGET_SIZE}"
        kubectl get pods -n "${NAMESPACE}" -o wide || true
        kubectl get events \
            -n "${NAMESPACE}" \
            --sort-by='.lastTimestamp' |
        tail -40 || true
        exit 1
    fi

    echo "[INFO] Waiting for MongoDB members ${CREATED}/${TARGET_SIZE}"
    sleep "${POLL_INTERVAL}"
done

echo
echo "[STEP 8] Wait for actual MongoDB pod readiness"

START_TIME="${SECONDS}"
READY=0

while true
do
    READY="$(
        kubectl get pods \
            -n "${NAMESPACE}" \
            -l app.kubernetes.io/component=mongod \
            -o json |
        jq '
            [
                .items[]
                | select(
                    any(
                        .status.conditions[]?;
                        .type == "Ready" and .status == "True"
                    )
                )
            ]
            | length
        '
    )"

    if (( READY >= TARGET_SIZE ))
    then
        echo "[OK] MongoDB members ready: ${READY}/${TARGET_SIZE}"
        break
    fi

    if (( SECONDS - START_TIME >= READY_TIMEOUT ))
    then
        echo "[ERROR] MongoDB readiness timeout: ${READY}/${TARGET_SIZE}"
        kubectl get psmdb -n "${NAMESPACE}" -o wide || true
        kubectl get pods -n "${NAMESPACE}" -o wide || true
        kubectl get pvc -n "${NAMESPACE}" -o wide || true
        kubectl get events \
            -n "${NAMESPACE}" \
            --sort-by='.lastTimestamp' |
        tail -40 || true
        exit 1
    fi

    echo "[INFO] MongoDB members ready ${READY}/${TARGET_SIZE}"
    sleep "${POLL_INTERVAL}"
done

echo
echo "[STEP 9] Validate MongoDB CR state"

CURRENT_STATE="$(
    kubectl get psmdb "${PSMDB_NAME}" \
        -n "${NAMESPACE}" \
        -o jsonpath='{.status.state}' \
        2>/dev/null || true
)"

echo "[INFO] MongoDB CR state: ${CURRENT_STATE:-unknown}"

echo
echo "[STEP 10] Validate cluster"

bash "${ROOT_DIR}/db-platform/mongodb/deploy/kubernetes/validate.sh"

echo
echo "[OK] MongoDB PSMDB deployment complete"
