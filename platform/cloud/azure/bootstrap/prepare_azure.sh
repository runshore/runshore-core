#!/usr/bin/env bash
#
# ============================================================================
# Database Assessment Platform
# Azure Platform Preparation
# ============================================================================
#
# Purpose:
#   Prepare the local workstation and Azure environment prior to deploying
#   infrastructure or AKS.
#
# This script is intentionally idempotent.
#
# Stages
#
#   1.  Local Tool Validation
#   2.  Azure Authentication
#   3.  Subscription Validation
#   4.  Azure Account Inventory
#   5.  Billing Validation
#   6.  Azure Locations
#   7.  Resource Group Discovery
#   8.  Network Discovery
#   9.  AKS Discovery
#   10. kubectl Validation
#   11. Helm Validation
#   12. Terraform Validation
#   13. Azure Provider Registration
#   14. Azure Provider Validation
#   15. Readiness Scoreboard
#
# ============================================================================

set -Eeuo pipefail

##############################################################################
# Globals
##############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

LOG_DIR="${REPO_ROOT}/runtime/logs/azure"
mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/prepare_azure_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

##############################################################################
# Colours
##############################################################################

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[1;34m'
NC='\033[0m'

##############################################################################
# Scoreboard
##############################################################################

AZURE_CLI_STATUS="PENDING"
AUTH_STATUS="PENDING"
SUBSCRIPTION_STATUS="PENDING"
BILLING_STATUS="PENDING"
RESOURCE_GROUP_STATUS="PENDING"
NETWORK_STATUS="PENDING"
AKS_STATUS="PENDING"
KUBECTL_STATUS="PENDING"
HELM_STATUS="PENDING"
TERRAFORM_STATUS="PENDING"
PROVIDER_STATUS="PENDING"

##############################################################################
# Runtime variables
##############################################################################

ACCOUNT_NAME=""
ACCOUNT_TYPE=""
TENANT_ID=""
SUBSCRIPTION_ID=""
SUBSCRIPTION_NAME=""
SUBSCRIPTION_STATE=""

CONTAINER_SERVICE_STATE=""
NETWORK_PROVIDER_STATE=""
RESOURCES_PROVIDER_STATE=""

##############################################################################
# Helper Functions
##############################################################################

banner() {
cat <<EOF

============================================================
 $1
============================================================

EOF
}

info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    exit 1
}

require_binary() {
    local binary="$1"

    if command -v "${binary}" >/dev/null 2>&1
    then
        pass "${binary} detected"
    else
        fail "${binary} not installed"
    fi
}

##############################################################################
# Banner
##############################################################################

banner "AZURE PLATFORM PREPARATION"

info "Repository : ${REPO_ROOT}"
info "Log        : ${LOG_FILE}"

##############################################################################
# Stage 1 - Local Tool Validation
##############################################################################

banner "STAGE 1 - LOCAL TOOL VALIDATION"

require_binary az
require_binary terraform
require_binary kubectl
require_binary helm
require_binary jq

AZURE_CLI_STATUS="PASS"

pass "Local tooling verified"

##############################################################################
# Stage 2 - Azure Authentication
##############################################################################

banner "STAGE 2 - AZURE AUTHENTICATION"

info "Checking Azure CLI authentication"

if ! az account show >/dev/null 2>&1
then
    warn "No active Azure CLI session detected"
    info "Run: az login"
    fail "Azure authentication required"
fi

AUTH_STATUS="PASS"

ACCOUNT_NAME="$(az account show \
    --query 'user.name' \
    --output tsv)"

ACCOUNT_TYPE="$(az account show \
    --query 'user.type' \
    --output tsv)"

TENANT_ID="$(az account show \
    --query 'tenantId' \
    --output tsv)"

info "Account type : ${ACCOUNT_TYPE}"
info "Account      : ${ACCOUNT_NAME}"
info "Tenant ID    : ${TENANT_ID}"

pass "Azure authentication verified"

##############################################################################
# Stage 3 - Subscription Validation
##############################################################################

banner "STAGE 3 - SUBSCRIPTION VALIDATION"

SUBSCRIPTION_ID="$(az account show \
    --query 'id' \
    --output tsv)"

SUBSCRIPTION_NAME="$(az account show \
    --query 'name' \
    --output tsv)"

SUBSCRIPTION_STATE="$(az account show \
    --query 'state' \
    --output tsv)"

if [[ -z "${SUBSCRIPTION_ID}" ]]
then
    fail "No active Azure subscription found"
fi

if [[ "${SUBSCRIPTION_STATE}" != "Enabled" ]]
then
    fail "Azure subscription is not Enabled: ${SUBSCRIPTION_STATE}"
fi

info "Subscription : ${SUBSCRIPTION_NAME}"
info "ID           : ${SUBSCRIPTION_ID}"
info "State        : ${SUBSCRIPTION_STATE}"

SUBSCRIPTION_STATUS="PASS"

pass "Azure subscription validated"

##############################################################################
# Stage 4 - Azure Account Inventory
##############################################################################

banner "STAGE 4 - AZURE ACCOUNT INVENTORY"

info "Accessible subscriptions"

az account list \
    --all \
    --query '[].{Name:name,State:state,Default:isDefault,Id:id}' \
    --output table

echo

info "Current tenant"

az account tenant list \
    --query '[].{TenantId:tenantId,DisplayName:displayName}' \
    --output table

pass "Azure account inventory available"

##############################################################################
# Stage 5 - Billing Validation
##############################################################################

banner "STAGE 5 - BILLING VALIDATION"

info "Checking Azure subscription billing state"

BILLING_PROFILE="$(az account show \
    --query 'id' \
    --output tsv)"

if [[ -z "${BILLING_PROFILE}" ]]
then
    fail "Unable to determine subscription billing context"
fi

if [[ "${SUBSCRIPTION_STATE}" != "Enabled" ]]
then
    fail "Subscription is not enabled for resource provisioning"
fi

BILLING_STATUS="PASS"

info "Subscription billing state: Enabled"

pass "Azure billing/subscription state validated"

##############################################################################
# Stage 6 - Azure Locations
##############################################################################

banner "STAGE 6 - AZURE LOCATIONS"

info "Discovering available Azure regions"

LOCATION_COUNT="$(az account list-locations \
    --query 'length(@)' \
    --output tsv)"

if [[ -z "${LOCATION_COUNT}" || "${LOCATION_COUNT}" -eq 0 ]]
then
    fail "No Azure locations are available"
fi

info "Available locations: ${LOCATION_COUNT}"

az account list-locations \
    --query '[].{Name:name,DisplayName:displayName,RegionType:regionalDisplayName}' \
    --output table

pass "Azure locations discovered"

##############################################################################
# Stage 7 - Resource Group Discovery
##############################################################################

banner "STAGE 7 - RESOURCE GROUP DISCOVERY"

info "Discovering resource groups in subscription"

RESOURCE_GROUP_COUNT="$(az group list \
    --query 'length(@)' \
    --output tsv)"

if [[ -z "${RESOURCE_GROUP_COUNT}" ]]
then
    fail "Unable to query Azure resource groups"
fi

info "Resource groups found: ${RESOURCE_GROUP_COUNT}"

if [[ "${RESOURCE_GROUP_COUNT}" -gt 0 ]]
then
    az group list \
        --query '[].{Name:name,Location:location,State:properties.provisioningState}' \
        --output table
else
    warn "No resource groups currently exist"
    info "This is valid for a new Azure subscription"
fi

RESOURCE_GROUP_STATUS="PASS"

pass "Resource group discovery completed"

##############################################################################
# Stage 8 - Network Discovery
##############################################################################

banner "STAGE 8 - NETWORK DISCOVERY"

info "Discovering Azure virtual networks"

VNET_COUNT="$(az network vnet list \
    --query 'length(@)' \
    --output tsv)"

if [[ -z "${VNET_COUNT}" ]]
then
    fail "Unable to query Azure virtual networks"
fi

info "Virtual networks found: ${VNET_COUNT}"

if [[ "${VNET_COUNT}" -gt 0 ]]
then
    az network vnet list \
        --query '[].{Name:name,ResourceGroup:resourceGroup,Location:location,AddressSpace:addressSpace.addressPrefixes[0]}' \
        --output table
else
    warn "No Azure virtual networks currently exist"
    info "This is valid before infrastructure deployment"
fi

NETWORK_STATUS="PASS"

pass "Azure network discovery completed"

##############################################################################
# Stage 9 - AKS Discovery
##############################################################################

banner "STAGE 9 - AKS DISCOVERY"

info "Discovering Azure Kubernetes Service clusters"

AKS_COUNT="$(az aks list \
    --query 'length(@)' \
    --output tsv)"

if [[ -z "${AKS_COUNT}" ]]
then
    fail "Unable to query AKS"
fi

info "AKS clusters found: ${AKS_COUNT}"

if [[ "${AKS_COUNT}" -gt 0 ]]
then
    az aks list \
        --query '[].{Name:name,ResourceGroup:resourceGroup,Location:location,State:provisioningState,Kubernetes:kubernetesVersion}' \
        --output table
else
    warn "No AKS clusters currently exist"
    info "This is valid before AKS deployment"
fi

AKS_STATUS="PASS"

pass "AKS discovery completed"

##############################################################################
# Stage 10 - kubectl Validation
##############################################################################

banner "STAGE 10 - KUBECTL VALIDATION"

info "Checking kubectl client"

if ! kubectl version --client >/dev/null 2>&1
then
    fail "kubectl is installed but not operational"
fi

KUBECTL_STATUS="PASS"

kubectl version --client

echo

info "Current Kubernetes contexts"

kubectl config get-contexts || true

CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"

if [[ -n "${CURRENT_CONTEXT}" ]]
then
    info "Current context: ${CURRENT_CONTEXT}"
else
    warn "No Kubernetes context is currently configured"
    info "This is valid before AKS deployment"
fi

pass "kubectl validation completed"

##############################################################################
# Stage 11 - Helm Validation
##############################################################################

banner "STAGE 11 - HELM VALIDATION"

info "Checking Helm"

if ! helm version >/dev/null 2>&1
then
    fail "Helm is installed but not operational"
fi

HELM_STATUS="PASS"

helm version --short

echo

info "Configured Helm repositories"

helm repo list || true

pass "Helm validation completed"

##############################################################################
# Stage 12 - Terraform Validation
##############################################################################

banner "STAGE 12 - TERRAFORM VALIDATION"

info "Checking Terraform"

if ! terraform version >/dev/null 2>&1
then
    fail "Terraform is installed but not operational"
fi

TERRAFORM_STATUS="PASS"

terraform version

TERRAFORM_DIR="${REPO_ROOT}/platform/cloud/azure/aks/terraform/live/dev"

if [[ ! -d "${TERRAFORM_DIR}" ]]
then
    fail "Azure AKS Terraform directory not found: ${TERRAFORM_DIR}"
fi

info "Terraform directory: ${TERRAFORM_DIR}"

cd "${TERRAFORM_DIR}"

info "Initializing Azure AKS Terraform"

terraform init -input=false

info "Validating Azure AKS Terraform"

terraform validate

pass "Azure AKS Terraform configuration validated"

cd "${REPO_ROOT}"

##############################################################################
# Stage 13 - Azure Provider Registration
##############################################################################

banner "STAGE 13 - AZURE PROVIDER REGISTRATION"

info "Ensuring required Azure Resource Providers are registered"

register_provider() {
    local namespace="$1"
    local state

    state="$(az provider show \
        --namespace "${namespace}" \
        --query 'registrationState' \
        --output tsv)"

    info "${namespace}: ${state}"

    if [[ "${state}" == "Registered" ]]
    then
        pass "${namespace} provider already registered"
        return 0
    fi

    info "Registering ${namespace}"

    az provider register \
        --namespace "${namespace}" \
        --wait

    state="$(az provider show \
        --namespace "${namespace}" \
        --query 'registrationState' \
        --output tsv)"

    if [[ "${state}" == "Registered" ]]
    then
        pass "${namespace} provider registered"
    else
        fail "${namespace} provider registration failed: ${state}"
    fi
}

register_provider "Microsoft.ContainerService"
register_provider "Microsoft.Network"
register_provider "Microsoft.Resources"

##############################################################################
# Stage 14 - Azure Provider Validation
##############################################################################

banner "STAGE 14 - AZURE PROVIDER VALIDATION"

CONTAINER_SERVICE_STATE="$(az provider show \
    --namespace Microsoft.ContainerService \
    --query 'registrationState' \
    --output tsv)"

NETWORK_PROVIDER_STATE="$(az provider show \
    --namespace Microsoft.Network \
    --query 'registrationState' \
    --output tsv)"

RESOURCES_PROVIDER_STATE="$(az provider show \
    --namespace Microsoft.Resources \
    --query 'registrationState' \
    --output tsv)"

info "Microsoft.ContainerService: ${CONTAINER_SERVICE_STATE}"
info "Microsoft.Network: ${NETWORK_PROVIDER_STATE}"
info "Microsoft.Resources: ${RESOURCES_PROVIDER_STATE}"

PROVIDER_FAILURE=0

if [[ "${CONTAINER_SERVICE_STATE}" != "Registered" ]]
then
    PROVIDER_FAILURE=1
    warn "Microsoft.ContainerService provider is ${CONTAINER_SERVICE_STATE}"
else
    pass "Microsoft.ContainerService provider registered"
fi

if [[ "${NETWORK_PROVIDER_STATE}" != "Registered" ]]
then
    PROVIDER_FAILURE=1
    warn "Microsoft.Network provider is ${NETWORK_PROVIDER_STATE}"
else
    pass "Microsoft.Network provider registered"
fi

if [[ "${RESOURCES_PROVIDER_STATE}" != "Registered" ]]
then
    PROVIDER_FAILURE=1
    warn "Microsoft.Resources provider is ${RESOURCES_PROVIDER_STATE}"
else
    pass "Microsoft.Resources provider registered"
fi

if [[ "${PROVIDER_FAILURE}" -eq 0 ]]
then
    PROVIDER_STATUS="PASS"
else
    PROVIDER_STATUS="FAIL"
fi

##############################################################################
# Stage 15 - Azure Preparation Scoreboard
##############################################################################

banner "STAGE 15 - AZURE PREPARATION SCOREBOARD"

echo

printf "%-32s %s\n" "Azure CLI"               "${AZURE_CLI_STATUS}"
printf "%-32s %s\n" "Authentication"         "${AUTH_STATUS}"
printf "%-32s %s\n" "Subscription"           "${SUBSCRIPTION_STATUS}"
printf "%-32s %s\n" "Billing"                "${BILLING_STATUS}"
printf "%-32s %s\n" "Resource Groups"         "${RESOURCE_GROUP_STATUS}"
printf "%-32s %s\n" "Networking"              "${NETWORK_STATUS}"
printf "%-32s %s\n" "AKS"                     "${AKS_STATUS}"
printf "%-32s %s\n" "kubectl"                 "${KUBECTL_STATUS}"
printf "%-32s %s\n" "Helm"                    "${HELM_STATUS}"
printf "%-32s %s\n" "Terraform"               "${TERRAFORM_STATUS}"
printf "%-32s %s\n" "Azure Resource Providers" "${PROVIDER_STATUS}"

echo

##############################################################################
# Readiness determination
##############################################################################

if [[ \
    "${AZURE_CLI_STATUS}" == "PASS" &&
    "${AUTH_STATUS}" == "PASS" &&
    "${SUBSCRIPTION_STATUS}" == "PASS" &&
    "${BILLING_STATUS}" == "PASS" &&
    "${RESOURCE_GROUP_STATUS}" == "PASS" &&
    "${NETWORK_STATUS}" == "PASS" &&
    "${AKS_STATUS}" == "PASS" &&
    "${KUBECTL_STATUS}" == "PASS" &&
    "${HELM_STATUS}" == "PASS" &&
    "${TERRAFORM_STATUS}" == "PASS" &&
    "${PROVIDER_STATUS}" == "PASS"
]]
then

    echo
    echo "============================================================"
    echo "                 AZURE PLATFORM READY"
    echo "============================================================"
    echo

    info "Subscription : ${SUBSCRIPTION_NAME}"
    info "Subscription ID : ${SUBSCRIPTION_ID}"
    info "Tenant ID    : ${TENANT_ID}"
    info "Account      : ${ACCOUNT_NAME}"
    info "Terraform    : ${TERRAFORM_DIR}"
    info "Log          : ${LOG_FILE}"

    echo

    pass "Azure platform preparation completed successfully"

    exit 0
fi

##############################################################################
# Preparation incomplete
##############################################################################

echo
echo "============================================================"
echo "             AZURE PLATFORM NOT READY"
echo "============================================================"
echo

warn "One or more Azure preparation checks require attention"
info "Review the output above for failed or warning checks"
info "Execution log: ${LOG_FILE}"

exit 1
