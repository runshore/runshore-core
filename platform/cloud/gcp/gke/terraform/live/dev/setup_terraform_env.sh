#!/usr/bin/env bash
set -Eeuo pipefail

###############################################################################
# GCP GKE Terraform Environment Setup
#
# Purpose:
#   Establish a clean, deterministic Terraform environment for GCP GKE dev.
#
# Target:
#   GCP Project : database-assessment-platform
#   Region      : europe-west2
#
# Authentication:
#   Google Application Default Credentials (ADC)
#
# This script:
#   - validates required tooling
#   - validates gcloud authentication
#   - validates the expected project
#   - validates ADC
#   - clears conflicting Google credential variables
#   - establishes Terraform variables
#   - initializes Terraform
#   - validates the Terraform configuration
#
# This script DOES NOT:
#   - terraform apply
#   - terraform destroy
#   - create GCP resources
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../../../../../" && pwd)"
TF_DIR="${SCRIPT_DIR}"

EXPECTED_PROJECT_ID="database-assessment-platform"
EXPECTED_REGION="${GCP_REGION:-europe-west2}"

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

echo
echo "============================================================"
echo " GCP TERRAFORM ENVIRONMENT SETUP"
echo "============================================================"
echo

info "Repository      : ${REPO_ROOT}"
info "Terraform       : ${TF_DIR}"
info "GCP Project     : ${EXPECTED_PROJECT_ID}"
info "GCP Region      : ${EXPECTED_REGION}"
echo

###############################################################################
# Prerequisites
###############################################################################

for cmd in gcloud terraform jq; do
    command -v "${cmd}" >/dev/null 2>&1 || \
        fail "Required command not found: ${cmd}"

    pass "${cmd} detected"
done

###############################################################################
# gcloud authentication
###############################################################################

info "Checking gcloud authentication..."

ACTIVE_ACCOUNT="$(
    gcloud auth list \
        --filter=status:ACTIVE \
        --format='value(account)' | head -n 1
)"

[[ -n "${ACTIVE_ACCOUNT}" ]] || {
    fail "No active gcloud account. Run: gcloud auth login"
}

pass "gcloud authentication available"

info "Active account : ${ACTIVE_ACCOUNT}"

###############################################################################
# Validate project
###############################################################################

ACTIVE_PROJECT="$(
    gcloud config get-value project 2>/dev/null
)"

if [[ -z "${ACTIVE_PROJECT}" || "${ACTIVE_PROJECT}" == "(unset)" ]]; then
    fail "No active GCP project. Run: gcloud config set project ${EXPECTED_PROJECT_ID}"
fi

if [[ "${ACTIVE_PROJECT}" != "${EXPECTED_PROJECT_ID}" ]]; then
    fail "Unexpected GCP project: ${ACTIVE_PROJECT}. Expected ${EXPECTED_PROJECT_ID}"
fi

pass "GCP project validated"

###############################################################################
# Explicitly select project
###############################################################################

gcloud config set project "${EXPECTED_PROJECT_ID}" >/dev/null

pass "GCP project selected"

###############################################################################
# Validate project access
###############################################################################

PROJECT_NAME="$(
    gcloud projects describe "${EXPECTED_PROJECT_ID}" \
        --format='value(name)'
)"

[[ -n "${PROJECT_NAME}" ]] || \
    fail "Unable to access GCP project ${EXPECTED_PROJECT_ID}"

pass "GCP project access validated"

###############################################################################
# Clear conflicting Google credential environment variables
#
# Terraform should use ADC for local development.
###############################################################################

info "Clearing conflicting Google credential variables..."

unset GOOGLE_APPLICATION_CREDENTIALS
unset GOOGLE_CREDENTIALS
unset GOOGLE_OAUTH_ACCESS_TOKEN

pass "Conflicting Google credential variables cleared"

###############################################################################
# Validate Application Default Credentials
###############################################################################

info "Checking Google Application Default Credentials..."

gcloud auth application-default print-access-token >/dev/null 2>&1 || {
    fail "Google Application Default Credentials are unavailable.

Run:
  gcloud auth application-default login
"
}

pass "Google Application Default Credentials validated"

###############################################################################
# Terraform GCP variables
###############################################################################

export TF_VAR_project_id="${EXPECTED_PROJECT_ID}"
export TF_VAR_region="${EXPECTED_REGION}"

pass "Terraform GCP environment variables configured"

###############################################################################
# Terraform directory
###############################################################################

cd "${TF_DIR}"

info "Terraform directory: ${PWD}"

###############################################################################
# Provider configuration
###############################################################################

if [[ ! -f "providers.tf" ]]; then
    fail "providers.tf not found"
fi

if grep -qE 'provider[[:space:]]+"(gcp|googlecloud|googl)"' providers.tf; then
    # "google" is the valid provider; this check only catches obvious
    # alternative provider aliases.
    :
fi

if ! grep -qE 'provider[[:space:]]+"google"' providers.tf; then
    fail "Google provider block not found in providers.tf"
fi

pass "Google provider configuration detected"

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
echo " GCP TERRAFORM ENVIRONMENT READY"
echo "============================================================"
echo

printf '%-24s %s\n' "GCP Account" "${ACTIVE_ACCOUNT}"
printf '%-24s %s\n' "GCP Project" "${EXPECTED_PROJECT_ID}"
printf '%-24s %s\n' "GCP Region" "${EXPECTED_REGION}"
printf '%-24s %s\n' "Authentication" "Application Default Credentials"
printf '%-24s %s\n' "Terraform directory" "${TF_DIR}"
echo

pass "Terraform environment setup completed successfully"

echo
echo "Next:"
echo "  terraform plan"
echo
echo "No GCP resources were created by this script."
echo
