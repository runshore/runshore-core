#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# cleanup_azure_resources.sh
#
# Purpose:
#   Remove PostgreSQL-owned Azure resources created specifically for the
#   PostgreSQL backup/identity lifecycle.
#
# Ownership boundary:
#   This script MUST NOT delete AKS infrastructure.
#
# It does NOT delete:
#   - AKS
#   - AKS node pools / VMSS
#   - resource groups
#   - VNet
#   - NSGs
#   - public IPs
#   - managed disks
#   - unrelated Azure identities
#
# Azure infrastructure is owned by:
#   platform/cloud/azure/bootstrap/
#
# This script exists so PostgreSQL can perform provider-specific cleanup
# without embedding Azure commands into the generic PostgreSQL destroy path.
###############################################################################

SCRIPT_DIR="$(
    cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
    cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

###############################################################################
# Configuration
###############################################################################

AZURE_RESOURCE_GROUP="${POSTGRES_AZURE_RESOURCE_GROUP:-}"

AZURE_STORAGE_ACCOUNT="${POSTGRES_AZURE_STORAGE_ACCOUNT:-}"

AZURE_STORAGE_CONTAINER="${POSTGRES_AZURE_STORAGE_CONTAINER:-}"

AZURE_IDENTITY_NAME="${POSTGRES_AZURE_IDENTITY_NAME:-postgres-backup-svc}"

###############################################################################
# Preconditions
###############################################################################

command -v az >/dev/null 2>&1 || {
    echo "[ERROR] Azure CLI (az) is not installed."
    exit 1
}

echo
echo "=================================================="
echo " PostgreSQL Azure Resource Cleanup"
echo "=================================================="
echo
echo "[INFO] Azure backup identity : ${AZURE_IDENTITY_NAME}"

###############################################################################
# Azure login/context validation
###############################################################################

echo
echo "[1/4] Validating Azure context..."

az account show \
    --output table

SUBSCRIPTION_ID="$(
    az account show \
        --query id \
        --output tsv
)"

SUBSCRIPTION_NAME="$(
    az account show \
        --query name \
        --output tsv
)"

[[ -n "${SUBSCRIPTION_ID}" ]] || {
    echo "[ERROR] Unable to determine Azure subscription."
    exit 1
}

echo "[OK] Azure subscription: ${SUBSCRIPTION_NAME}"
echo "[OK] Subscription ID    : ${SUBSCRIPTION_ID}"

###############################################################################
# PostgreSQL-specific storage cleanup
#
# Only runs when the PostgreSQL provider contract explicitly records a
# PostgreSQL-owned storage account.
###############################################################################

echo
echo "[2/4] Checking PostgreSQL Azure backup storage..."

if [[ -n "${AZURE_STORAGE_ACCOUNT}" ]]
then
    echo "[INFO] Storage account: ${AZURE_STORAGE_ACCOUNT}"

    if [[ -n "${AZURE_RESOURCE_GROUP}" ]]
    then
        if az storage account show \
            --name "${AZURE_STORAGE_ACCOUNT}" \
            --resource-group "${AZURE_RESOURCE_GROUP}" \
            >/dev/null 2>&1
        then
            echo "[INFO] PostgreSQL-owned storage account exists."

            if [[ -n "${AZURE_STORAGE_CONTAINER}" ]]
            then
                echo "[INFO] Removing PostgreSQL backup container: ${AZURE_STORAGE_CONTAINER}"

                az storage container delete \
                    --name "${AZURE_STORAGE_CONTAINER}" \
                    --account-name "${AZURE_STORAGE_ACCOUNT}" \
                    --auth-mode login \
                    --fail-not-exist false \
                    >/dev/null 2>&1 || true

                echo "[OK] PostgreSQL backup container cleanup complete."
            else
                echo "[INFO] No PostgreSQL backup container recorded."
            fi
        else
            echo "[OK] PostgreSQL-owned storage account already absent."
        fi
    else
        echo "[WARN] No PostgreSQL Azure resource group recorded."
        echo "[WARN] Storage cleanup skipped."
    fi
else
    echo "[OK] No PostgreSQL-owned Azure storage account recorded."
fi

###############################################################################
# PostgreSQL-specific managed identity cleanup
#
# IMPORTANT:
# We only remove an identity when it is explicitly identified as the
# PostgreSQL backup identity.
#
# We do NOT enumerate and delete Azure identities by prefix.
###############################################################################

echo
echo "[3/4] Checking PostgreSQL Azure backup identity..."

IDENTITY_ID=""

if [[ -n "${AZURE_RESOURCE_GROUP}" ]]
then
    IDENTITY_ID="$(
        az identity show \
            --name "${AZURE_IDENTITY_NAME}" \
            --resource-group "${AZURE_RESOURCE_GROUP}" \
            --query id \
            --output tsv \
            2>/dev/null || true
    )"
fi

if [[ -n "${IDENTITY_ID}" ]]
then
    echo "[FOUND] PostgreSQL backup identity:"
    echo "        ${AZURE_IDENTITY_NAME}"

    az identity delete \
        --name "${AZURE_IDENTITY_NAME}" \
        --resource-group "${AZURE_RESOURCE_GROUP}" \
        --yes

    echo "[OK] PostgreSQL backup identity deleted."
else
    echo "[OK] PostgreSQL backup identity already absent."
fi

###############################################################################
# Verification
###############################################################################

echo
echo "[4/4] Verification..."

if [[ -n "${AZURE_RESOURCE_GROUP}" ]]
then
    if az identity show \
        --name "${AZURE_IDENTITY_NAME}" \
        --resource-group "${AZURE_RESOURCE_GROUP}" \
        >/dev/null 2>&1
    then
        echo "[FAIL] PostgreSQL Azure backup identity still exists."
        exit 1
    else
        echo "[PASS] PostgreSQL Azure backup identity absent."
    fi
else
    echo "[INFO] Identity verification skipped because no PostgreSQL-owned"
    echo "[INFO] Azure resource group was recorded."
fi

echo
echo "=================================================="
echo " POSTGRES AZURE CLEANUP COMPLETE"
echo "=================================================="
echo
