#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# Azure AKS Terraform Environment Setup
#
# Purpose:
#   Establish a clean, deterministic Terraform environment for the Azure AKS
#   dev configuration.
#
# Target subscription:
#   Database-Assessment-Observability
#   7d96846f-32d4-4ccb-a1e8-81eaedc543be
#
# Tenant:
#   bb9e4c3b-fb59-4ef3-876e-cd217d646c71
#
# This script:
#   - validates required tooling
#   - validates Azure CLI authentication
#   - selects the intended subscription
#   - validates tenant/subscription alignment
#   - removes stale ARM_* authentication variables
#   - establishes TF_VAR_subscription_id
#   - initializes Terraform
#   - validates the Terraform configuration
#
# It DOES NOT:
#   - terraform apply
#   - terraform destroy
#   - create Azure resources
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../../../../../" && pwd)"
TF_DIR="${SCRIPT_DIR}"

EXPECTED_SUBSCRIPTION_ID="7d96846f-32d4-4ccb-a1e8-81eaedc543be"
EXPECTED_SUBSCRIPTION_NAME="Database-Assessment-Observability"
EXPECTED_TENANT_ID="bb9e4c3b-fb59-4ef3-876e-cd217d646c71"

info() {
    printf '[INFO] %s\n' "$*"
}

pass() {
    printf '[PASS] %s\n' "$*"
}

warn() {
    printf '[WARN] %s\n' "$*" >&2
}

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
echo "============================================================"
echo " AZURE TERRAFORM ENVIRONMENT SETUP"
echo "============================================================"
echo

info "Repository       : ${REPO_ROOT}"
info "Terraform        : ${TF_DIR}"
info "Subscription     : ${EXPECTED_SUBSCRIPTION_NAME}"
info "Subscription ID  : ${EXPECTED_SUBSCRIPTION_ID}"
info "Tenant ID        : ${EXPECTED_TENANT_ID}"
echo

###############################################################################
# Prerequisites
###############################################################################

for cmd in az terraform jq; do
    command -v "${cmd}" >/dev/null 2>&1 || \
        fail "Required command not found: ${cmd}"

    pass "${cmd} detected"
done

###############################################################################
# Azure authentication
###############################################################################

info "Checking Azure authentication..."

az account show >/dev/null 2>&1 || {
    fail "Azure CLI is not authenticated. Run: az login"
}

pass "Azure CLI authentication available"

###############################################################################
# Select intended subscription
###############################################################################

info "Selecting Azure subscription..."

az account set \
    --subscription "${EXPECTED_SUBSCRIPTION_ID}"

###############################################################################
# Read Azure account
###############################################################################

ACCOUNT_JSON="$(az account show -o json)"

SUBSCRIPTION_ID="$(
    jq -r '.id // empty' <<<"${ACCOUNT_JSON}"
)"

SUBSCRIPTION_NAME="$(
    jq -r '.name // empty' <<<"${ACCOUNT_JSON}"
)"

TENANT_ID="$(
    jq -r '.tenantId // empty' <<<"${ACCOUNT_JSON}"
)"

STATE="$(
    jq -r '.state // empty' <<<"${ACCOUNT_JSON}"
)"

###############################################################################
# Validate subscription
###############################################################################

[[ "${SUBSCRIPTION_ID}" == "${EXPECTED_SUBSCRIPTION_ID}" ]] || \
    fail "Unexpected subscription ID: ${SUBSCRIPTION_ID}"

[[ "${SUBSCRIPTION_NAME}" == "${EXPECTED_SUBSCRIPTION_NAME}" ]] || \
    fail "Unexpected subscription name: ${SUBSCRIPTION_NAME}"

[[ "${STATE}" == "Enabled" ]] || \
    fail "Azure subscription is not Enabled: ${STATE}"

pass "Azure subscription validated"

###############################################################################
# Validate tenant
###############################################################################

if [[ "${TENANT_ID}" != "${EXPECTED_TENANT_ID}" ]]; then
    fail "Unexpected Azure tenant: ${TENANT_ID}"
fi

pass "Azure tenant validated"

###############################################################################
# Remove stale service-principal authentication
###############################################################################

info "Clearing stale ARM authentication variables..."

unset ARM_TENANT_ID
unset ARM_CLIENT_ID
unset ARM_CLIENT_SECRET
unset ARM_CLIENT_CERTIFICATE
unset ARM_CLIENT_CERTIFICATE_PATH
unset ARM_CLIENT_CERTIFICATE_PASSWORD
unset ARM_USE_MSI
unset ARM_USE_CLI
unset ARM_USE_OIDC
unset ARM_OIDC_TOKEN
unset ARM_OIDC_TOKEN_FILE_PATH
unset ARM_FEDERATED_TOKEN_FILE
unset ARM_CLIENT_ASSERTION
unset ARM_CLIENT_ASSERTION_FILE

pass "Stale ARM authentication variables cleared"

###############################################################################
# Configure Azure CLI authentication for Terraform
###############################################################################

export ARM_USE_CLI=true
export TF_VAR_subscription_id="${EXPECTED_SUBSCRIPTION_ID}"

pass "Terraform configured to use Azure CLI authentication"

###############################################################################
# Display effective environment
###############################################################################

echo
info "Terraform environment:"

printf '  TF_VAR_subscription_id = %s\n' \
    "${TF_VAR_subscription_id}"

printf '  ARM_USE_CLI            = %s\n' \
    "${ARM_USE_CLI}"

printf '  ARM_TENANT_ID          = <unset>\n'
printf '  ARM_CLIENT_ID          = <unset>\n'
printf '  ARM_CLIENT_SECRET      = <unset>\n'

###############################################################################
# Validate Azure access token
###############################################################################

info "Validating Azure access token..."

TOKEN_JSON="$(
    az account get-access-token \
        --subscription "${EXPECTED_SUBSCRIPTION_ID}" \
        -o json
)"

TOKEN_SUBSCRIPTION="$(
    jq -r '.subscription // empty' <<<"${TOKEN_JSON}"
)"

TOKEN_TENANT="$(
    jq -r '.tenant // empty' <<<"${TOKEN_JSON}"
)"

[[ "${TOKEN_SUBSCRIPTION}" == "${EXPECTED_SUBSCRIPTION_ID}" ]] || \
    fail "Access token returned unexpected subscription"

[[ "${TOKEN_TENANT}" == "${EXPECTED_TENANT_ID}" ]] || \
    fail "Access token returned unexpected tenant"

pass "Azure access token validated"

###############################################################################
# Terraform directory
###############################################################################

cd "${TF_DIR}"

info "Terraform directory: ${PWD}"

###############################################################################
# Validate provider configuration
###############################################################################

if [[ ! -f "providers.tf" ]]; then
    fail "providers.tf not found"
fi

if grep -qE 'provider[[:space:]]+"(azure|azurer)"' providers.tf; then
    fail "Invalid Azure provider name found in providers.tf. Use provider \"azurerm\"."
fi

if ! grep -qE 'provider[[:space:]]+"azurerm"' providers.tf; then
    fail "AzureRM provider block not found in providers.tf"
fi

pass "AzureRM provider configuration detected"

###############################################################################
# Terraform initialization
###############################################################################

info "Initializing Terraform..."

terraform init -input=false

pass "Terraform initialized"

###############################################################################
# Terraform validation
###############################################################################

info "Validating Terraform configuration..."

terraform validate

pass "Terraform configuration validated"

###############################################################################
# Final summary
###############################################################################

echo
echo "============================================================"
echo " AZURE TERRAFORM ENVIRONMENT READY"
echo "============================================================"
echo

printf '%-24s %s\n' "Subscription" "${SUBSCRIPTION_NAME}"
printf '%-24s %s\n' "Subscription ID" "${SUBSCRIPTION_ID}"
printf '%-24s %s\n' "Tenant ID" "${TENANT_ID}"
printf '%-24s %s\n' "Terraform directory" "${TF_DIR}"
printf '%-24s %s\n' "Authentication" "Azure CLI"
printf '%-24s %s\n' "Terraform variable" "TF_VAR_subscription_id"
echo

pass "Terraform environment setup completed successfully"

echo
echo "Next:"
echo "  terraform plan"
echo
echo "No Azure resources were created by this script."
echo
