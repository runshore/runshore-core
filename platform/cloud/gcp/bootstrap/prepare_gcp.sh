#!/usr/bin/env bash

set -Eeuo pipefail

##############################################################################
# GCP PLATFORM PREPARATION
##############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

LOG_DIR="${REPO_ROOT}/runtime/logs/gcp"
mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/prepare_gcp_$(date +%Y%m%d_%H%M%S).log"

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
# Status
##############################################################################

GCP_CLI_STATUS="PENDING"
AUTH_STATUS="PENDING"
PROJECT_STATUS="PENDING"
BILLING_STATUS="PENDING"
REGION_STATUS="PENDING"
NETWORK_STATUS="PENDING"
GKE_STATUS="PENDING"
KUBECTL_STATUS="PENDING"
HELM_STATUS="PENDING"
TERRAFORM_STATUS="PENDING"
API_STATUS="PENDING"

##############################################################################
# Runtime variables
##############################################################################

ACCOUNT=""
PROJECT_ID=""
PROJECT_NAME=""
BILLING_ACCOUNT=""
BILLING_ENABLED="false"
GKE_COUNT=0

##############################################################################
# Helpers
##############################################################################

banner() {
    echo
    echo "============================================================"
    echo " $1"
    echo "============================================================"
    echo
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

on_error() {
    local line="$1"
    local code="$2"

    echo
    echo -e "${RED}[FAIL]${NC} GCP preparation failed at line ${line} (exit ${code})"
    echo "Log: ${LOG_FILE}"
    exit "${code}"
}

trap 'on_error "${LINENO}" "$?"' ERR

require_binary() {
    local binary="$1"

    if command -v "${binary}" >/dev/null 2>&1; then
        pass "${binary} detected"
    else
        fail "${binary} not installed"
    fi
}

##############################################################################
# Header
##############################################################################

banner "GCP PLATFORM PREPARATION"

info "Repository : ${REPO_ROOT}"
info "Log        : ${LOG_FILE}"

##############################################################################
# Stage 1 - Local tooling
##############################################################################

banner "STAGE 1 - LOCAL TOOL VALIDATION"

require_binary gcloud
require_binary terraform
require_binary kubectl
require_binary helm
require_binary jq

GCP_CLI_STATUS="PASS"

info "Google Cloud SDK"
gcloud version | head -n 5

echo
info "Terraform"
terraform version | head -n 1

echo
info "kubectl"
kubectl version --client

echo
info "Helm"
helm version --short

pass "Local tooling validated"

##############################################################################
# Stage 2 - Authentication
##############################################################################

banner "STAGE 2 - GCP AUTHENTICATION"

ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)" | head -n 1)"

if [[ -z "${ACCOUNT}" ]]; then
    warn "No active GCP account detected"
    info "Run: gcloud auth login"
    fail "GCP authentication required"
fi

AUTH_STATUS="PASS"

info "Active account: ${ACCOUNT}"

pass "GCP authentication validated"

##############################################################################
# Stage 3 - Project
##############################################################################

banner "STAGE 3 - GCP PROJECT VALIDATION"

PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"

if [[ -z "${PROJECT_ID}" || "${PROJECT_ID}" == "(unset)" ]]; then
    warn "No active GCP project configured"
    info "Run: gcloud config set project <PROJECT_ID>"
    fail "GCP project required"
fi

if ! gcloud projects describe "${PROJECT_ID}" >/dev/null 2>&1; then
    fail "Unable to access GCP project: ${PROJECT_ID}"
fi

PROJECT_NAME="$(gcloud projects describe "${PROJECT_ID}" \
    --format="value(name)")"

PROJECT_STATUS="PASS"

info "Project ID   : ${PROJECT_ID}"
info "Project Name : ${PROJECT_NAME}"

pass "GCP project validated"

##############################################################################
# Stage 4 - Project inventory
##############################################################################

banner "STAGE 4 - GCP PROJECT INVENTORY"

gcloud projects list \
    --format="table(projectId,name,projectNumber,lifecycleState)"

echo

info "Active project"

gcloud config list \
    --format="yaml(core.account,core.project)"

pass "GCP project inventory available"

##############################################################################
# Stage 5 - Billing
##############################################################################

banner "STAGE 5 - GCP BILLING VALIDATION"

if ! gcloud billing accounts list \
    --filter="open:true" \
    --format="value(name)" | grep -q .; then
    fail "No open GCP billing account is available"
fi

BILLING_ACCOUNT="$(gcloud billing projects describe "${PROJECT_ID}" \
    --format="value(billingAccountName)" 2>/dev/null || true)"

if [[ -z "${BILLING_ACCOUNT}" ]]; then
    fail "No billing account is linked to project ${PROJECT_ID}"
fi

BILLING_ENABLED="$(gcloud billing projects describe "${PROJECT_ID}" \
    --format="value(billingEnabled)" 2>/dev/null || true)"

if [[ "${BILLING_ENABLED}" != "True" && "${BILLING_ENABLED}" != "true" ]]; then
    fail "Billing is not enabled for ${PROJECT_ID}"
fi

BILLING_STATUS="PASS"

info "Billing account : ${BILLING_ACCOUNT}"
info "Billing enabled : ${BILLING_ENABLED}"

pass "GCP billing validated"

##############################################################################
# Stage 6 - Regions
##############################################################################

banner "STAGE 6 - GCP REGIONS"

REGION_COUNT="$(gcloud compute regions list \
    --project="${PROJECT_ID}" \
    --format="value(name)" 2>/dev/null | wc -l | tr -d ' ')"

if [[ ! "${REGION_COUNT}" =~ ^[0-9]+$ || "${REGION_COUNT}" -eq 0 ]]; then
    fail "No GCP regions returned"
fi

info "Regions available: ${REGION_COUNT}"

gcloud compute regions list \
    --project="${PROJECT_ID}" \
    --format="table(name,status)"

REGION_STATUS="PASS"

pass "GCP regions discovered"

##############################################################################
# Stage 7 - Networks
##############################################################################

banner "STAGE 7 - GCP NETWORK DISCOVERY"

NETWORK_COUNT="$(gcloud compute networks list \
    --project="${PROJECT_ID}" \
    --format="value(name)" 2>/dev/null | wc -l | tr -d ' ')"

if [[ ! "${NETWORK_COUNT}" =~ ^[0-9]+$ ]]; then
    fail "Unable to query GCP networks"
fi

info "Networks found: ${NETWORK_COUNT}"

if [[ "${NETWORK_COUNT}" -gt 0 ]]; then
    gcloud compute networks list \
        --project="${PROJECT_ID}" \
        --format="table(name,mode,routingConfig.routingMode)"
else
    warn "No VPC networks currently exist"
fi

NETWORK_STATUS="PASS"

pass "GCP network discovery completed"

##############################################################################
# Stage 8 - GKE discovery
##############################################################################

banner "STAGE 8 - GKE DISCOVERY"

GKE_OUTPUT="$(gcloud container clusters list \
    --project="${PROJECT_ID}" \
    --format="value(name)" 2>/dev/null || true)"

if [[ -n "${GKE_OUTPUT}" ]]; then
    GKE_COUNT="$(printf '%s\n' "${GKE_OUTPUT}" | grep -c . || true)"
else
    GKE_COUNT=0
fi

info "GKE clusters found: ${GKE_COUNT}"

if [[ "${GKE_COUNT}" -gt 0 ]]; then
    gcloud container clusters list \
        --project="${PROJECT_ID}" \
        --format="table(name,location,status,currentMasterVersion)"
else
    warn "No GKE clusters currently exist"
    info "This is valid before GKE deployment"
fi

GKE_STATUS="PASS"

pass "GKE discovery completed"

##############################################################################
# Stage 9 - Required APIs
##############################################################################

banner "STAGE 9 - REQUIRED GCP APIS"

REQUIRED_APIS=(
    "compute.googleapis.com"
    "container.googleapis.com"
    "cloudbilling.googleapis.com"
    "cloudresourcemanager.googleapis.com"
    "serviceusage.googleapis.com"
    "iam.googleapis.com"
    "artifactregistry.googleapis.com"
    "monitoring.googleapis.com"
    "logging.googleapis.com"
)

API_FAILURE=0

for api in "${REQUIRED_APIS[@]}"; do

    if gcloud services list \
        --enabled \
        --project="${PROJECT_ID}" \
        --format="value(config.name)" |
        grep -qx "${api}"; then

        pass "${api} enabled"

    else

        warn "${api} not enabled"
        info "Enabling ${api}"

        if gcloud services enable \
            "${api}" \
            --project="${PROJECT_ID}"; then

            pass "${api} enabled"

        else

            warn "Unable to enable ${api}"
            API_FAILURE=1

        fi
    fi

done

if [[ "${API_FAILURE}" -eq 0 ]]; then
    API_STATUS="PASS"
else
    API_STATUS="FAIL"
fi

##############################################################################
# Stage 10 - kubectl
##############################################################################

banner "STAGE 10 - KUBECTL VALIDATION"

kubectl version --client

CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"

if [[ -n "${CURRENT_CONTEXT}" ]]; then
    info "Current Kubernetes context: ${CURRENT_CONTEXT}"
else
    warn "No Kubernetes context currently configured"
    info "This is valid before GKE deployment"
fi

kubectl config get-contexts || true

KUBECTL_STATUS="PASS"

pass "kubectl validation completed"

##############################################################################
# Stage 11 - Helm
##############################################################################

banner "STAGE 11 - HELM VALIDATION"

helm version --short

helm repo list || true

HELM_STATUS="PASS"

pass "Helm validation completed"

##############################################################################
# Stage 12 - Terraform
##############################################################################

banner "STAGE 12 - TERRAFORM VALIDATION"

terraform version

TERRAFORM_DIR="${REPO_ROOT}/platform/cloud/gcp/gke/terraform/live/dev"

if [[ ! -d "${TERRAFORM_DIR}" ]]; then
    fail "GCP GKE Terraform directory not found: ${TERRAFORM_DIR}"
fi

info "Terraform directory: ${TERRAFORM_DIR}"

pushd "${TERRAFORM_DIR}" >/dev/null

terraform init -input=false
terraform validate

popd >/dev/null

TERRAFORM_STATUS="PASS"

pass "GCP GKE Terraform configuration validated"

##############################################################################
# Stage 13 - Final scoreboard
##############################################################################

banner "STAGE 13 - GCP PLATFORM PREPARATION SCOREBOARD"

echo

printf "%-34s %s\n" "Google Cloud CLI" "${GCP_CLI_STATUS}"
printf "%-34s %s\n" "Authentication"  "${AUTH_STATUS}"
printf "%-34s %s\n" "Project"         "${PROJECT_STATUS}"
printf "%-34s %s\n" "Billing"         "${BILLING_STATUS}"
printf "%-34s %s\n" "Regions"         "${REGION_STATUS}"
printf "%-34s %s\n" "Networking"      "${NETWORK_STATUS}"
printf "%-34s %s\n" "GKE"             "${GKE_STATUS}"
printf "%-34s %s\n" "kubectl"         "${KUBECTL_STATUS}"
printf "%-34s %s\n" "Helm"            "${HELM_STATUS}"
printf "%-34s %s\n" "Terraform"       "${TERRAFORM_STATUS}"
printf "%-34s %s\n" "Required APIs"   "${API_STATUS}"

echo

##############################################################################
# Readiness
##############################################################################

if [[ \
    "${GCP_CLI_STATUS}" == "PASS" &&
    "${AUTH_STATUS}" == "PASS" &&
    "${PROJECT_STATUS}" == "PASS" &&
    "${BILLING_STATUS}" == "PASS" &&
    "${REGION_STATUS}" == "PASS" &&
    "${NETWORK_STATUS}" == "PASS" &&
    "${GKE_STATUS}" == "PASS" &&
    "${KUBECTL_STATUS}" == "PASS" &&
    "${HELM_STATUS}" == "PASS" &&
    "${TERRAFORM_STATUS}" == "PASS" &&
    "${API_STATUS}" == "PASS"
]]; then

    echo
    echo "============================================================"
    echo "                 GCP PLATFORM READY"
    echo "============================================================"
    echo

    info "Account       : ${ACCOUNT}"
    info "Project       : ${PROJECT_ID}"
    info "Billing       : ${BILLING_ACCOUNT}"
    info "GKE clusters  : ${GKE_COUNT}"
    info "Terraform     : ${TERRAFORM_DIR}"
    info "Log           : ${LOG_FILE}"

    echo

    pass "GCP platform preparation completed successfully"

    exit 0
fi

echo
echo "============================================================"
echo "             GCP PLATFORM NOT READY"
echo "============================================================"
echo

warn "One or more GCP preparation checks require attention"
info "Project : ${PROJECT_ID}"
info "Log     : ${LOG_FILE}"

exit 1
