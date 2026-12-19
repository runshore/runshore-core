#!/usr/bin/env bash
###############################################################################
# MySQL (PXC) -- Azure Blob backup storage
#
# Called by deploy.sh (STEP 2A) and deploy_cluster.sh (configure_azure_storage)
# when CLOUD_PROVIDER=azure. Same pattern as PostgreSQL's
# platform/cloud/shared/setup_postgres_backup_creds_azure.sh:
#   - one storage account for MySQL backups, name generated ONCE from the
#     subscription and kept in mysql_secrets.env (reused on every run)
#   - in the platform resource group, same location as the cluster
#   - private blob container mysql-backups
#   - MYSQL_AZURE_STORAGE_ACCOUNT / _STORAGE_KEY / _CONTAINER written to
#     shared/secrets/runtime/mysql_secrets.env (git-ignored, mode 600)
# Idempotent. Never prints the key.
###############################################################################
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/mysql_secrets.env"
RESOURCE_GROUP="${AZURE_RESOURCE_GROUP:-database-assessment-platform-rg}"
LOCATION="${AZURE_LOCATION:-uksouth}"
DEFAULT_CONTAINER="mysql-backups"

command -v az >/dev/null 2>&1 || { echo "[ERROR] Azure CLI (az) is required."; exit 1; }

SUBSCRIPTION_ID="$(az account show --query id -o tsv 2>/dev/null || true)"
[[ -n "${SUBSCRIPTION_ID}" ]] || { echo "[ERROR] Azure CLI is not logged in -- run setup (bash setup/setup.sh)."; exit 1; }

mkdir -p "$(dirname "${SECRETS_ENV}")"
touch "${SECRETS_ENV}"
chmod 600 "${SECRETS_ENV}"

current() { grep "^$1=" "${SECRETS_ENV}" 2>/dev/null | tail -1 | cut -d= -f2- || true; }

# set KEY=VALUE in the secrets file (replace or append) -- value never printed
upsert() {
    python3 - "${SECRETS_ENV}" "$1" "$2" <<'PY'
import sys
path, key, val = sys.argv[1:4]
lines = open(path).read().splitlines()
out, done = [], False
for l in lines:
    if l.startswith(key + "="):
        if not done:
            out.append(key + "=" + val); done = True
        continue
    out.append(l)
if not done:
    out.append(key + "=" + val)
open(path, "w").write("\n".join(out) + "\n")
PY
}

STORAGE_ACCOUNT="$(current MYSQL_AZURE_STORAGE_ACCOUNT)"
if [[ -n "${STORAGE_ACCOUNT}" ]]; then
    echo "[INFO] Reusing MySQL backup storage account: ${STORAGE_ACCOUNT}"
else
    # 3-24 lowercase letters/digits, globally unique: prefix + subscription hex
    STORAGE_ACCOUNT="mysqlbackup$(printf '%s' "${SUBSCRIPTION_ID}" | tr -d '-' | tr 'A-Z' 'a-z' | cut -c1-13)"
    echo "[INFO] MySQL backup storage account: ${STORAGE_ACCOUNT}"
fi
CONTAINER="$(current MYSQL_AZURE_CONTAINER)"
CONTAINER="${CONTAINER:-${DEFAULT_CONTAINER}}"

echo
echo "=================================================="
echo " MYSQL AZURE BLOB BACKUP STORAGE"
echo "=================================================="
echo "[INFO] Resource group : ${RESOURCE_GROUP}"
echo "[INFO] Location       : ${LOCATION}"
echo "[INFO] Account        : ${STORAGE_ACCOUNT}"
echo "[INFO] Container      : ${CONTAINER}"
echo

echo "[STEP 1] Storage account"
if az storage account show --name "${STORAGE_ACCOUNT}" --resource-group "${RESOURCE_GROUP}" >/dev/null 2>&1; then
    echo "[OK] Storage account exists"
else
    echo "[INFO] Creating storage account"
    az storage account create \
        --name "${STORAGE_ACCOUNT}" \
        --resource-group "${RESOURCE_GROUP}" \
        --location "${LOCATION}" \
        --sku Standard_LRS \
        --kind StorageV2 \
        --min-tls-version TLS1_2 \
        --allow-blob-public-access false \
        --output none
    echo "[OK] Storage account created"
fi

echo "[STEP 2] Storage account key"
STORAGE_KEY="$(az storage account keys list --account-name "${STORAGE_ACCOUNT}" --resource-group "${RESOURCE_GROUP}" --query '[0].value' -o tsv)"
[[ -n "${STORAGE_KEY}" ]] || { echo "[ERROR] Could not read the storage account key"; exit 1; }
echo "[OK] Key retrieved (not shown)"

echo "[STEP 3] Blob container"
if az storage container show --name "${CONTAINER}" --account-name "${STORAGE_ACCOUNT}" --account-key "${STORAGE_KEY}" >/dev/null 2>&1; then
    echo "[OK] Container exists"
else
    az storage container create --name "${CONTAINER}" --account-name "${STORAGE_ACCOUNT}" \
        --account-key "${STORAGE_KEY}" --public-access off --output none
    echo "[OK] Container created"
fi

echo "[STEP 4] Record in ${SECRETS_ENV#${ROOT_DIR}/}"
upsert MYSQL_AZURE_STORAGE_ACCOUNT "${STORAGE_ACCOUNT}"
upsert MYSQL_AZURE_CONTAINER "${CONTAINER}"
upsert MYSQL_AZURE_STORAGE_KEY "${STORAGE_KEY}"
chmod 600 "${SECRETS_ENV}"
echo "[OK] MYSQL_AZURE_STORAGE_ACCOUNT, MYSQL_AZURE_CONTAINER, MYSQL_AZURE_STORAGE_KEY saved (mode 600)"
echo
echo "[OK] MySQL Azure backup storage ready"
