#!/usr/bin/env bash

set -Eeuo pipefail

_MYSQL_DEPLOY_SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

_MYSQL_ROOT_DIR="$(
    cd "${_MYSQL_DEPLOY_SCRIPT_DIR}/../../../.." && pwd
)"

cd "${_MYSQL_ROOT_DIR}"

source "${_MYSQL_ROOT_DIR}/shared/env/platform.env"
source "${_MYSQL_ROOT_DIR}/shared/env/mysql.env"

echo
echo "=================================================="
echo " MYSQL (PXC) DEPLOYMENT"
echo "=================================================="

echo
echo "[STEP 1] Create PXC application secrets"

bash "${_MYSQL_DEPLOY_SCRIPT_DIR}/create_secrets.sh"

echo
echo "[STEP 2] Provision backup storage / credentials"

PROVIDER="${CLOUD_PROVIDER:-local}"

case "${PROVIDER}" in

    aws)
        echo "[INFO] Provider: aws"
        echo "[INFO] Provisioning AWS S3 backup credentials"

        bash "${_MYSQL_ROOT_DIR}/platform/cloud/shared/setup_mysql_backup_creds.sh"
        ;;

    gcp)
        echo "[INFO] Provider: gcp"
        echo "[INFO] Backup provider: GCP Cloud Storage"

        echo
        echo "[STEP 2A] Configure GCP backup storage"

        bash "${_MYSQL_DEPLOY_SCRIPT_DIR}/setup_gcp_backup.sh"
        ;;

    azure)
        echo "[INFO] Provider: azure"
        echo "[INFO] Backup provider: Azure"

        echo
        echo "[STEP 2A] Configure Azure backup storage"

        bash "${_MYSQL_DEPLOY_SCRIPT_DIR}/setup_azure_backup.sh"
        ;;

    docker|kubernetes|local)
        echo "[INFO] Provider: ${PROVIDER}"
        echo "[INFO] Backup provider: local / MinIO"

        echo
        echo "[STEP 2A] Deploy MinIO backup storage"

        bash "${_MYSQL_ROOT_DIR}/db-platform/mysql/backup/minio/kubernetes/deploy_minio.sh"
        ;;

    *)
        echo "[ERROR] Unsupported CLOUD_PROVIDER: ${PROVIDER}"
        exit 1
        ;;

esac

echo
echo "[STEP 3] Deploy PXC Operator"

bash "${_MYSQL_DEPLOY_SCRIPT_DIR}/deploy_operator.sh"

echo
echo "[STEP 4] Deploy PXC Cluster"

bash "${_MYSQL_DEPLOY_SCRIPT_DIR}/deploy_cluster.sh"

echo
echo "=================================================="
echo " MYSQL (PXC) DEPLOYMENT COMPLETE"
echo "=================================================="
