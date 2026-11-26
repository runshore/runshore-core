#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

set -a
source "${ROOT_DIR}/shared/secrets/runtime/secrets.env"
set +a

source "${ROOT_DIR}/shared/lib/platform.sh"

#
# Runtime
#

RUNTIME_DIR="${ROOT_DIR}/db-platform/postgres/runtime"
LOG_DIR="${RUNTIME_DIR}/logs"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/deploy.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

trap '
echo
echo "[ERROR] PostgreSQL Kubernetes deployment failed."
echo "[ERROR] Review: ${LOG_FILE}"
exit 1
' ERR

echo
echo "=================================================="
echo " PostgreSQL Kubernetes Deployment"
echo "=================================================="

echo
echo "[1/10] Validating prerequisites..."

command -v kubectl >/dev/null
command -v helm >/dev/null

echo "PASS"

echo
echo "[2/10] Validating platform..."

validate_kubernetes

echo "PASS"

#
# Provider resolution
#

echo
echo "[3/10] Resolving deployment provider..."

SCOPE_FILE="${ROOT_DIR}/runtime/state/scope.json"

if [[ -z "${CLOUD_PROVIDER:-}" ]]; then
    CLOUD_PROVIDER="local"

    if [[ -f "${SCOPE_FILE}" ]]; then
        CLOUD_PROVIDER="$(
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
        )"
    fi
fi

case "${CLOUD_PROVIDER}" in
    local|docker|kubernetes|aws|azure|gcp)
        ;;
    *)
        echo "[ERROR] Unknown CLOUD_PROVIDER: ${CLOUD_PROVIDER}"
        exit 1
        ;;
esac

echo "[INFO] Cloud provider: ${CLOUD_PROVIDER}"

echo "PASS"

#
# CNPG operator
#

echo
echo "[4/10] Deploying CloudNativePG Operator..."

BOOTSTRAP_DIR="${ROOT_DIR}/db-platform/postgres/deploy/kubernetes"

bash "${BOOTSTRAP_DIR}/deploy_cnpg_operator.sh"

echo "PASS"

#
# Application secret
#

echo
echo "[5/10] Creating application secret..."

bash "${SCRIPT_DIR}/create_postgresql_secret.sh"

echo "PASS"

#
# Backup storage / credentials
#
# deploy.sh owns provider selection and credential provisioning.
# deploy_postgresql_platform.sh consumes the resulting runtime secrets
# and performs the actual PostgreSQL platform deployment.
#

echo
echo "[6/10] Provisioning backup storage / credentials..."

MINIO_BACKUP_DIR="${ROOT_DIR}/db-platform/postgres/backup/minio/kubernetes"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/postgres_secrets.env"   # own file, like MySQL / MongoDB -- not ADMIN

case "${CLOUD_PROVIDER}" in

    local|docker|kubernetes)
        echo "[INFO] Local-family provider: ${CLOUD_PROVIDER}"
        echo "[INFO] Deploying MinIO backup storage"

        bash "${MINIO_BACKUP_DIR}/deploy_minio.sh"
        ;;

    aws)
        echo "[INFO] Provider: aws"
        echo "[INFO] Provisioning AWS S3 backup credentials"

        bash "${ROOT_DIR}/platform/cloud/shared/setup_postgres_backup_creds.sh"
        ;;

    azure)
        echo "[INFO] Provider: azure"
        echo "[INFO] Provisioning Azure Blob backup credentials"

        bash "${ROOT_DIR}/platform/cloud/shared/setup_postgres_backup_creds_azure.sh"
        ;;

    gcp)
        echo "[INFO] Provider: gcp"
        echo "[INFO] Provisioning GCP Cloud Storage backup credentials"

        bash "${ROOT_DIR}/platform/cloud/shared/setup_postgres_backup_creds_gcp.sh"
        ;;

esac

if [[ "${CLOUD_PROVIDER}" == "aws" ||
      "${CLOUD_PROVIDER}" == "azure" ||
      "${CLOUD_PROVIDER}" == "gcp" ]]; then

    if [[ ! -f "${SECRETS_ENV}" ]]; then
        echo "[ERROR] ${SECRETS_ENV} was not created by the provider setup."
        exit 1
    fi

    echo "[OK] Provider credentials persisted to runtime secrets"
fi

echo "PASS"

#
# PostgreSQL platform
#

echo
echo "[7/10] Deploying PostgreSQL Platform..."

CLOUD_PROVIDER="${CLOUD_PROVIDER}" \
bash "${BOOTSTRAP_DIR}/deploy_postgresql_platform.sh"

echo "PASS"

#
# Monitoring
#

echo
echo "[8/10] Creating monitoring user..."

bash "${SCRIPT_DIR}/create_monitoring_user.sh"

echo "PASS"

#
# Validation
#

echo
echo "[9/10] Validating deployment..."

bash "${SCRIPT_DIR}/validate.sh"

echo "PASS"

#
# Evidence
#

echo
echo "[10/10] Collecting deployment evidence..."

kubectl get namespace
kubectl get pods -A
kubectl get pvc -A
kubectl get svc -A

echo

cat > "${RUNTIME_DIR}/deployment.json" <<EOF2
{
  "database":"postgres",
  "provider":"kubernetes",
  "status":"READY"
}
EOF2

echo
echo "=================================================="
echo " PostgreSQL Kubernetes deployment completed"
echo "=================================================="
echo
echo "Log:"
echo "  ${LOG_FILE}"
echo
echo "Runtime:"
echo "  ${RUNTIME_DIR}"
