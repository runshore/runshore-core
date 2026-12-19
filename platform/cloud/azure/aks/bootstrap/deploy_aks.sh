#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Azure AKS Deployment
#
# Purpose:
#   Deploy the Terraform-managed AKS platform using the repository's
#   deterministic Azure authentication/environment setup.
#
# Authentication model:
#   Azure CLI -> AzureRM Terraform provider
#
# This script deliberately does NOT trust pre-existing ARM_* credentials
# from the caller's shell.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TF_DIR="${AZURE_ROOT}/aks/terraform/live/dev"
SETUP_SCRIPT="${TF_DIR}/setup_terraform_env.sh"

###############################################################################
# Functions
###############################################################################

error() {
    printf '[ERROR] %s\n' "$*" >&2
}

fail() {
    error "$*"
    exit 1
}

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " AZURE AKS DEPLOYMENT"
echo "=================================================="
echo

###############################################################################
# Validate repository paths
###############################################################################

[[ -d "${TF_DIR}" ]] || \
    fail "Terraform directory not found: ${TF_DIR}"

[[ -f "${SETUP_SCRIPT}" ]] || \
    fail "Terraform environment setup script not found: ${SETUP_SCRIPT}"

###############################################################################
# Validate prerequisites
###############################################################################

for cmd in az terraform kubectl jq
do
    command -v "${cmd}" >/dev/null 2>&1 || \
        fail "Required command unavailable: ${cmd}"
done

echo "[OK] Required tooling available"

###############################################################################
# Azure Terraform environment
#
# IMPORTANT:
#
# Source rather than execute setup_terraform_env.sh.
#
# Executing it as:
#
#     bash setup_terraform_env.sh
#
# would create a child shell. Any ARM_* cleanup and ARM_USE_CLI export would
# disappear when that child process exits.
#
# Sourcing it makes the authentication state part of THIS deployment process.
###############################################################################

echo
echo "[STEP 1] Establish deterministic Azure Terraform environment"

# shellcheck disable=SC1090
source "${SETUP_SCRIPT}"

echo
echo "[OK] Azure Terraform environment established"

###############################################################################
# Verify effective authentication state
###############################################################################

echo
echo "[STEP 2] Verify effective Terraform authentication"

if env | grep -qE '^ARM_(CLIENT_ID|CLIENT_SECRET|TENANT_ID|SUBSCRIPTION_ID)='
then
    fail "Unexpected ARM service-principal credentials remain in environment"
fi

[[ "${ARM_USE_CLI:-}" == "true" ]] || \
    fail "ARM_USE_CLI is not enabled"

[[ -n "${TF_VAR_subscription_id:-}" ]] || \
    fail "TF_VAR_subscription_id is not set"

echo "[OK] ARM service-principal credentials absent"
echo "[OK] Azure CLI authentication selected"
echo "[OK] Terraform subscription: ${TF_VAR_subscription_id}"

###############################################################################
# Terraform formatting
###############################################################################

echo
echo "[STEP 3] Format Terraform configuration"

terraform -chdir="${TF_DIR}" fmt

echo "[OK] Terraform formatting complete"

###############################################################################
# Terraform initialization
###############################################################################

echo
echo "[STEP 4] Initialize Terraform"

terraform \
    -chdir="${TF_DIR}" \
    init \
    -input=false

echo "[OK] Terraform initialized"

###############################################################################
# Terraform validation
###############################################################################

echo
echo "[STEP 5] Validate Terraform configuration"

terraform \
    -chdir="${TF_DIR}" \
    validate

echo "[OK] Terraform configuration valid"

###############################################################################
# Terraform plan
###############################################################################

echo
echo "[STEP 6] Generate Terraform plan"

terraform \
    -chdir="${TF_DIR}" \
    plan \
    -input=false

echo
echo "[OK] Terraform plan generated"

###############################################################################
# Terraform apply
###############################################################################

echo
echo "[STEP 7] Converge AKS infrastructure"

terraform \
    -chdir="${TF_DIR}" \
    apply \
    -auto-approve \
    -input=false

echo "[OK] AKS infrastructure converged"

###############################################################################
# Terraform outputs
###############################################################################

echo
echo "[STEP 8] Read Terraform outputs"

RESOURCE_GROUP="$(
    terraform \
        -chdir="${TF_DIR}" \
        output \
        -raw \
        resource_group_name
)"

CLUSTER_NAME="$(
    terraform \
        -chdir="${TF_DIR}" \
        output \
        -raw \
        cluster_name
)"

[[ -n "${RESOURCE_GROUP}" ]] || \
    fail "Terraform returned an empty resource group name"

[[ -n "${CLUSTER_NAME}" ]] || \
    fail "Terraform returned an empty cluster name"

echo "[INFO] Resource group: ${RESOURCE_GROUP}"
echo "[INFO] AKS cluster   : ${CLUSTER_NAME}"

###############################################################################
# Configure kubectl
###############################################################################

echo
echo "[STEP 9] Configure kubectl context"

az aks get-credentials \
    --resource-group "${RESOURCE_GROUP}" \
    --name "${CLUSTER_NAME}" \
    --overwrite-existing

echo "[OK] kubectl context configured"

###############################################################################
# Wait for Kubernetes API
###############################################################################

echo
echo "[STEP 10] Wait for Kubernetes API"

for attempt in $(seq 1 60)
do
    if kubectl get --raw='/readyz' \
        --request-timeout=10s \
        >/dev/null 2>&1
    then
        echo "[OK] Kubernetes API reachable"
        break
    fi

    if [[ "${attempt}" -eq 60 ]]
    then
        fail "Kubernetes API unavailable after AKS deployment"
    fi

    echo "[INFO] Waiting for Kubernetes API (${attempt}/60)"
    sleep 10
done

###############################################################################
# Validate nodes
###############################################################################

echo
echo "[STEP 11] Validate AKS nodes"

kubectl wait \
    --for=condition=Ready \
    nodes \
    --all \
    --timeout=600s

kubectl get nodes -o wide

###############################################################################
# Completion
###############################################################################

echo
echo "=================================================="
echo " AZURE AKS DEPLOYMENT COMPLETE"
echo "=================================================="
echo
echo "Resource Group : ${RESOURCE_GROUP}"
echo "AKS Cluster    : ${CLUSTER_NAME}"
echo
