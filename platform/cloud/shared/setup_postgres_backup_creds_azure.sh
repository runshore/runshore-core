#!/usr/bin/env bash
sed_inplace() { if sed --version >/dev/null 2>&1; then sed -i "$@"; else sed -i '' "$@"; fi; }  # GNU (Linux) or BSD (macOS) sed
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"   # repo root (platform/cloud/shared is 3 folders down)
LOCATION="${AZURE_LOCATION:-uksouth}"
RESOURCE_GROUP="database-assessment-platform-rg"
SECRETS_ENV="${ROOT_DIR}/shared/secrets/runtime/postgres_secrets.env"   # own file, like MySQL / MongoDB -- not ADMIN
bash "${ROOT_DIR}/platform/cloud/shared/migrate_postgres_backup_creds.sh" || true

# Storage account name: generated ONCE, persisted, reused on every
# subsequent run -- same rationale as setup_postgres_backup_creds.sh
# (AWS). Azure storage account names must be globally unique, 3-24
# chars, lowercase letters/numbers only (no hyphens) -- a short prefix
# plus a numeric suffix derived from the subscription ID keeps this
# both valid and genuinely unique without needing epoch-based
# uniqueness (a storage account, unlike an S3 bucket name, doesn't need
# re-randomizing per run since it's scoped to this one resource group).
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_AZURE_STORAGE_ACCOUNT=" "${SECRETS_ENV}" 2>/dev/null; then
    STORAGE_ACCOUNT="$(grep "^POSTGRES_AZURE_STORAGE_ACCOUNT=" "${SECRETS_ENV}" | cut -d= -f2-)"
    echo "[INFO] Reusing existing storage account name from ${SECRETS_ENV}: ${STORAGE_ACCOUNT}"
elif [[ -n "${POSTGRES_AZURE_STORAGE_ACCOUNT:-}" ]]; then
    STORAGE_ACCOUNT="${POSTGRES_AZURE_STORAGE_ACCOUNT}"
    echo "[INFO] Using explicitly-set POSTGRES_AZURE_STORAGE_ACCOUNT: ${STORAGE_ACCOUNT}"
else
    SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
    # Storage account names are 3-24 chars, lowercase alphanumeric only.
    # Take the first 16 chars of the subscription ID (strip hyphens) so
    # "pgbackup" + suffix always fits within the 24-char limit.
    SUFFIX="$(echo "${SUBSCRIPTION_ID}" | tr -d '-' | cut -c1-16)"
    STORAGE_ACCOUNT="pgbackup${SUFFIX}"
    echo "[INFO] Generating new storage account name: ${STORAGE_ACCOUNT}"
fi

mkdir -p "$(dirname "${SECRETS_ENV}")"
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_AZURE_STORAGE_ACCOUNT=" "${SECRETS_ENV}"; then
    sed_inplace "s|^POSTGRES_AZURE_STORAGE_ACCOUNT=.*|POSTGRES_AZURE_STORAGE_ACCOUNT=${STORAGE_ACCOUNT}|" "${SECRETS_ENV}"
elif [[ -f "${SECRETS_ENV}" ]]; then
    echo "POSTGRES_AZURE_STORAGE_ACCOUNT=${STORAGE_ACCOUNT}" >> "${SECRETS_ENV}"
else
    touch "${SECRETS_ENV}"
    echo "POSTGRES_AZURE_STORAGE_ACCOUNT=${STORAGE_ACCOUNT}" >> "${SECRETS_ENV}"
fi
chmod 600 "${SECRETS_ENV}"

CONTAINER_NAME="postgres-backups"

echo "=========================================="
echo " POSTGRES AZURE BLOB BACKUP CREDENTIALS SETUP"
echo "=========================================="
echo
echo "[STEP 1] Storage account: ${STORAGE_ACCOUNT}"
if az storage account show \
    --name "${STORAGE_ACCOUNT}" \
    --resource-group "${RESOURCE_GROUP}" \
    >/dev/null 2>&1
then
    echo "[OK] Storage account already exists"
else
    echo "[INFO] Creating storage account"
    az storage account create \
        --name "${STORAGE_ACCOUNT}" \
        --resource-group "${RESOURCE_GROUP}" \
        --location "${LOCATION}" \
        --sku Standard_LRS \
        --kind StorageV2 \
        >/dev/null
    echo "[OK] Storage account created"
fi

echo
echo "[STEP 2] Retrieve storage account key"
# Storage account keys grant full access to the whole account -- unlike
# AWS's per-bucket IAM policy scoping, Azure doesn't have an equivalent
# "scope this key to just this container" primitive for account keys.
# Since this storage account is created dedicated to Postgres backups
# specifically (not shared with anything else), this is the practical
# equivalent of the AWS pattern's bucket-scoped policy -- the whole
# account IS the scope.
STORAGE_KEY="$(az storage account keys list \
    --account-name "${STORAGE_ACCOUNT}" \
    --resource-group "${RESOURCE_GROUP}" \
    --query '[0].value' \
    --output tsv)"

if [[ -z "${STORAGE_KEY}" ]]; then
    echo "[ERROR] Could not retrieve storage account key"
    exit 1
fi
echo "[OK] Storage account key retrieved"

echo
echo "[STEP 3] Create blob container: ${CONTAINER_NAME}"
if az storage container show \
    --name "${CONTAINER_NAME}" \
    --account-name "${STORAGE_ACCOUNT}" \
    --account-key "${STORAGE_KEY}" \
    >/dev/null 2>&1
then
    echo "[OK] Container already exists"
else
    echo "[INFO] Creating container"
    az storage container create \
        --name "${CONTAINER_NAME}" \
        --account-name "${STORAGE_ACCOUNT}" \
        --account-key "${STORAGE_KEY}" \
        >/dev/null
    echo "[OK] Container created"
fi

echo
echo "[STEP 4] Write Azure credentials to ${SECRETS_ENV}"
# Idempotency matches the AWS pattern: check whether the exact same key
# is already recorded before writing again, so this script is safe to
# call on every deploy, not just once interactively.
EXISTING_LOCAL_KEY=""
if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_AZURE_STORAGE_KEY=" "${SECRETS_ENV}" 2>/dev/null; then
    EXISTING_LOCAL_KEY="$(grep "^POSTGRES_AZURE_STORAGE_KEY=" "${SECRETS_ENV}" | cut -d= -f2-)"
fi

if [[ "${EXISTING_LOCAL_KEY}" == "${STORAGE_KEY}" ]]; then
    echo "[OK] Matching storage key already recorded in ${SECRETS_ENV}"
else
    if [[ -f "${SECRETS_ENV}" ]] && grep -q "^POSTGRES_AZURE_STORAGE_KEY=" "${SECRETS_ENV}"; then
        sed_inplace "s|^POSTGRES_AZURE_STORAGE_KEY=.*|POSTGRES_AZURE_STORAGE_KEY=${STORAGE_KEY}|" "${SECRETS_ENV}"
    else
        {
            echo "# Azure Postgres backup credentials, generated by setup_postgres_backup_creds_azure.sh on $(date -u +%Y-%m-%dT%H:%M:%SZ)"
            echo "# This file is gitignored — never commit it."
            echo "POSTGRES_AZURE_STORAGE_KEY=${STORAGE_KEY}"
        } >> "${SECRETS_ENV}"
    fi
    chmod 600 "${SECRETS_ENV}"
    echo "[OK] Written, permissions set to 600"
fi

echo
echo "=========================================="
echo " SETUP COMPLETE"
echo "=========================================="
echo "Nothing sensitive was printed to this terminal — the key only exists"
echo "inside ${SECRETS_ENV}."
