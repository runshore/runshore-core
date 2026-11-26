#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$( cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ROOT_DIR="$( cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

MANIFEST_DIR="${ROOT_DIR}/db-platform/postgres/manifests/cnpg"
# dbplat-rendered-manifests: the rendered manifest goes to runtime/, never over a tracked file
RENDERED_DIR="${ROOT_DIR}/runtime/rendered/postgres"
RENDERED_MANIFEST="${RENDERED_DIR}/cluster.yaml"
mkdir -p "${RENDERED_DIR}"

# Provider detection: deploy.sh is the caller and owns provider selection.
# The provider is passed explicitly by the caller. Defaults to aws for
# backward compatibility when this script is invoked directly.
CLOUD_PROVIDER="${CLOUD_PROVIDER:-aws}"

case "${CLOUD_PROVIDER}" in
    aws|azure|gcp|local|docker|kubernetes) ;;
    *)
        echo "[ERROR] Unknown CLOUD_PROVIDER: ${CLOUD_PROVIDER} (expected aws, azure, gcp, or a local-family scope)"
        exit 1
        ;;
esac

echo "=========================================="
echo " CLOUDNATIVEPG PLATFORM DEPLOYMENT (${CLOUD_PROVIDER})"
echo "=========================================="

echo
echo "[STEP 1] Validate Kubernetes Access"

kubectl cluster-info >/dev/null

echo
echo
echo "[STEP 2] Validate CloudNativePG Operator"

if kubectl get deployment cnpg-cloudnative-pg -n cnpg-system >/dev/null 2>&1
then
    echo "[OK] CloudNativePG operator already installed"
else
    echo "[INFO] CloudNativePG operator not found"
    echo "[INFO] Deploying CloudNativePG operator..."

    bash "${SCRIPT_DIR}/deploy_cnpg_operator.sh"

    echo
    echo "[INFO] Waiting for operator rollout"

    kubectl rollout status \
        deployment/cnpg-cloudnative-pg \
        -n cnpg-system \
        --timeout=300s

    echo "[OK] CloudNativePG operator ready"
fi

echo
echo "[STEP 3] Validate Default StorageClass"

DEFAULT_SC="$(
    kubectl get storageclass \
        -o jsonpath='{.items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")].metadata.name}'
)"

if [[ -z "${DEFAULT_SC}" ]]
then
    echo "[ERROR] No default StorageClass found"
    exit 1
fi

echo "[OK] Default StorageClass=${DEFAULT_SC}"

echo
echo "[STEP 4] Create Namespace"

kubectl create namespace postgres --dry-run=client -o yaml | kubectl apply -f -

echo
echo "[STEP 5] Validate Backup Credentials (${CLOUD_PROVIDER})"

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/postgres_secrets.env"   # own file, like MySQL / MongoDB -- not ADMIN

case "${CLOUD_PROVIDER}" in
    aws)
        if [[ ! -f "${SECRETS_ENV}" ]]; then
            echo "[ERROR] ${SECRETS_ENV} not found."
            echo "[ERROR] AWS backup credentials must be provisioned by deploy.sh."
            exit 1
        fi
        ;;
    azure)
        if [[ ! -f "${SECRETS_ENV}" ]]; then
            echo "[ERROR] ${SECRETS_ENV} not found."
            echo "[ERROR] Azure backup credentials must be provisioned by deploy.sh."
            exit 1
        fi
        ;;
    gcp)
        if [[ ! -f "${SECRETS_ENV}" ]]; then
            echo "[ERROR] ${SECRETS_ENV} not found."
            echo "[ERROR] GCP backup credentials must be provisioned by deploy.sh."
            exit 1
        fi
        ;;
    local|docker|kubernetes)
        echo "[INFO] Local-family scope (${CLOUD_PROVIDER}) -- using MinIO backup storage."
        ;;
esac

echo "PASS"

echo
echo "[STEP 6] Create Backup Secret (${CLOUD_PROVIDER})"

# Confirmed live this session (AWS path): exporting cloud credentials
# globally instead of scoping them to just this one child process can
# silently override kubectl's own cluster authentication, since
# kubectl's auth plugins read some of the same standard env var names.
# Every provider branch below scopes credentials to the one child
# process only, using provider-prefixed variable names throughout to
# avoid any possible collision.

case "${CLOUD_PROVIDER}" in
    aws)
        POSTGRES_S3_ACCESS_KEY_ID="$(
            grep '^AWS_ACCESS_KEY_ID=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        POSTGRES_S3_SECRET_ACCESS_KEY="$(
            grep '^AWS_SECRET_ACCESS_KEY=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        POSTGRES_S3_ACCESS_KEY_ID="${POSTGRES_S3_ACCESS_KEY_ID}" \
        POSTGRES_S3_SECRET_ACCESS_KEY="${POSTGRES_S3_SECRET_ACCESS_KEY}" \
        bash "${SCRIPT_DIR}/create_s3_backup_secret.sh"
        ;;
    azure)
        POSTGRES_AZURE_STORAGE_ACCOUNT="$(
            grep '^POSTGRES_AZURE_STORAGE_ACCOUNT=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        POSTGRES_AZURE_STORAGE_KEY="$(
            grep '^POSTGRES_AZURE_STORAGE_KEY=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        POSTGRES_AZURE_STORAGE_ACCOUNT="${POSTGRES_AZURE_STORAGE_ACCOUNT}" \
        POSTGRES_AZURE_STORAGE_KEY="${POSTGRES_AZURE_STORAGE_KEY}" \
        bash "${SCRIPT_DIR}/create_azure_backup_secret.sh"
        ;;
    gcp)
        POSTGRES_GCP_KEY_FILE="$(
            grep '^POSTGRES_GCP_KEY_FILE=' "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        POSTGRES_GCP_KEY_FILE="${POSTGRES_GCP_KEY_FILE}" \
        bash "${SCRIPT_DIR}/create_gcp_backup_secret.sh"
        ;;
    local|docker|kubernetes)
        echo "[INFO] Local-family scope (${CLOUD_PROVIDER}) -- backup secret"
        echo "[INFO] (s3-backup-creds) already created by MinIO's own setup. Skipping."
        ;;
esac

echo
echo "[STEP 7] Render Cluster Manifest (${CLOUD_PROVIDER})"

# dbplat-pg-archive-identity: CNPG only archives WAL into an EMPTY place. A
# redeploy under the same name found the previous deployment's WAL there and
# archiving failed (walArchivingFailing, seen 27 Oct on Azure). Each new
# cluster gets its own archive name; a running cluster keeps the one it has.
# PITR reads it back from the cluster's spec (create_pitr_clone_cluster_*.sh).
if kubectl get cluster.postgresql.cnpg.io platform-postgres -n postgres >/dev/null 2>&1; then
    SERVER_NAME="$(kubectl get cluster.postgresql.cnpg.io platform-postgres -n postgres \
        -o jsonpath='{.spec.backup.barmanObjectStore.serverName}' 2>/dev/null || true)"
    SERVER_NAME="${SERVER_NAME:-platform-postgres}"
    echo "[INFO] Cluster already running -- keeps its WAL archive name: ${SERVER_NAME}"
else
    SERVER_NAME="platform-postgres-$(date -u +%Y%m%d%H%M%S)"
    echo "[INFO] New cluster -- new, empty WAL archive name: ${SERVER_NAME}"
fi

# cluster.yaml is generated from the provider-specific template on every
# deploy rather than hand-edited directly -- closes the same gap
# discovered on the AWS path (a static manifest silently shipping with
# a placeholder bucket name that a fresh deploy would never fix).

case "${CLOUD_PROVIDER}" in
    aws)
        TEMPLATE="${MANIFEST_DIR}/cluster.yaml.tpl"
        BACKUP_BUCKET="$(
            grep "^POSTGRES_BACKUP_BUCKET=" "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        if [[ -z "${BACKUP_BUCKET}" ]]; then
            echo "[ERROR] POSTGRES_BACKUP_BUCKET not set in ${SECRETS_ENV}."
            exit 1
        fi

        BACKUP_REGION="$(bash "${ROOT_DIR}/platform/lib/s3_bucket_region.sh" "${BACKUP_BUCKET}")"
        sed \
            -e "s|__BACKUP_BUCKET__|${BACKUP_BUCKET}|g" \
            -e "s|__BACKUP_REGION__|${BACKUP_REGION}|g" \
            "${TEMPLATE}" > "${RENDERED_MANIFEST}"

        echo "[OK] Manifest rendered with S3 bucket: ${BACKUP_BUCKET} (region ${BACKUP_REGION})"
        ;;
    azure)
        TEMPLATE="${MANIFEST_DIR}/cluster.yaml.azure.tpl"
        STORAGE_ACCOUNT="$(
            grep "^POSTGRES_AZURE_STORAGE_ACCOUNT=" "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        if [[ -z "${STORAGE_ACCOUNT}" ]]; then
            echo "[ERROR] POSTGRES_AZURE_STORAGE_ACCOUNT not set in ${SECRETS_ENV}."
            exit 1
        fi

        sed \
            "s|__STORAGE_ACCOUNT__|${STORAGE_ACCOUNT}|g" \
            "${TEMPLATE}" > "${RENDERED_MANIFEST}"

        echo "[OK] Manifest rendered with Azure storage account: ${STORAGE_ACCOUNT}"
        ;;
    gcp)
        TEMPLATE="${MANIFEST_DIR}/cluster.yaml.gcp.tpl"
        BACKUP_BUCKET="$(
            grep "^POSTGRES_GCP_BACKUP_BUCKET=" "${SECRETS_ENV}" |
            cut -d= -f2-
        )"

        if [[ -z "${BACKUP_BUCKET}" ]]; then
            echo "[ERROR] POSTGRES_GCP_BACKUP_BUCKET not set in ${SECRETS_ENV}."
            exit 1
        fi

        sed \
            "s|__BACKUP_BUCKET__|${BACKUP_BUCKET}|g" \
            "${TEMPLATE}" > "${RENDERED_MANIFEST}"

        echo "[OK] Manifest rendered with GCS bucket: ${BACKUP_BUCKET}"
        ;;
    local|docker|kubernetes)
        TEMPLATE="${MANIFEST_DIR}/cluster.yaml.minio.tpl"

        cp \
            "${TEMPLATE}" \
            "${RENDERED_MANIFEST}"

        echo "[OK] Manifest rendered for local MinIO bucket: postgres-backups"
        ;;
esac

_rendered_tmp="${RENDERED_MANIFEST}.tmp"
sed "s|__SERVER_NAME__|${SERVER_NAME}|g" "${RENDERED_MANIFEST}" > "${_rendered_tmp}" && mv "${_rendered_tmp}" "${RENDERED_MANIFEST}"
grep -q "serverName: ${SERVER_NAME}" "${RENDERED_MANIFEST}" || { echo "[ERROR] WAL archive name was not rendered"; exit 1; }
echo "[OK] WAL archive: <backup location>/${SERVER_NAME}/   (rendered: ${RENDERED_MANIFEST#${ROOT_DIR}/})"

echo
echo "[STEP 8] Validate Manifest"

kubectl apply \
    --dry-run=client \
    -f "${RENDERED_MANIFEST}"

echo
echo "[STEP 9] Deploy PostgreSQL Cluster"

kubectl apply \
    -f "${RENDERED_MANIFEST}"

echo
echo "[STEP 10] Wait For Cluster Readiness"

kubectl wait \
    --for=condition=Ready \
    cluster/platform-postgres \
    -n postgres \
    --timeout=900s

echo
echo "[OK] PostgreSQL platform deployed"

echo
echo "=========================================="
echo " POSTGRESQL PLATFORM STATUS"
echo "=========================================="

echo
echo "[CLUSTERS]"
kubectl get cluster -n postgres

echo
echo "[PODS]"
kubectl get pods -n postgres

echo
echo "[PVC]"
kubectl get pvc -n postgres

echo
echo "[SERVICES]"
kubectl get svc -n postgres

echo
echo "[STEP 11] Write state file"

STATE_DIR="${ROOT_DIR}/db-platform/postgres/runtime"
STATE_FILE="${STATE_DIR}/state.env"

mkdir -p "${STATE_DIR}"

cat > "${STATE_FILE}" <<EOF2
# Written by deploy_postgresql_platform.sh on successful deploy.
# Single source of truth for Postgres's live configuration — read this,
# don't keep a separate copy of these values in a new file.
# Regenerated on every deploy. Do not hand-edit.
POSTGRES_NAMESPACE=postgres
CNPG_CLUSTER_NAME=platform-postgres
CNPG_BACKUP_SERVER_NAME=${SERVER_NAME}
POSTGRES_SECRET_NAME=platform-postgres-app
POSTGRES_SECRET_USERNAME_KEY=username
POSTGRES_SECRET_PASSWORD_KEY=password
DEPLOYMENT_TARGET=kubernetes
CLOUD_PROVIDER=${CLOUD_PROVIDER}
DEPLOYED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
DEPLOYED_BY_SCRIPT=db-platform/postgres/deploy/kubernetes/deploy_postgresql_platform.sh
EOF2

echo "[OK] State written: ${STATE_FILE}"
cat "${STATE_FILE}"

echo
echo "[STEP 12] Sync New Relic PostgreSQL telemetry (if deployed)"

NR_TELEMETRY_SCRIPT="${ROOT_DIR}/observability/newrelic/deploy/kubernetes/deploy_postgres_telemetry.sh"

if kubectl get namespace newrelic >/dev/null 2>&1 &&
   [[ -f "${NR_TELEMETRY_SCRIPT}" ]]
then
    echo "[INFO] New Relic namespace detected — syncing telemetry credentials"

    bash "${NR_TELEMETRY_SCRIPT}" ||
        echo "[WARN] Telemetry sync failed — Postgres deploy itself still succeeded. Run ${NR_TELEMETRY_SCRIPT} manually to fix New Relic metrics."
else
    echo "[INFO] New Relic not deployed in this cluster — skipping telemetry sync"
fi
