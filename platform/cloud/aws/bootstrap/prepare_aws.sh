#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
LOG_DIR="${REPO_ROOT}/runtime/logs/aws"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/prepare_aws_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "${LOG_FILE}") 2>&1

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[1;34m'; NC='\033[0m'

AWS_CLI_STATUS="PENDING"; AUTH_STATUS="PENDING"; ACCOUNT_STATUS="PENDING"
REGION_STATUS="PENDING"; IAM_STATUS="PENDING"; NETWORK_STATUS="PENDING"
EKS_STATUS="PENDING"; KUBECTL_STATUS="PENDING"; HELM_STATUS="PENDING"
TERRAFORM_STATUS="PENDING"

AWS_ACCOUNT_ID=""; AWS_USER_ARN=""; AWS_REGION=""
AWS_PROFILE_NAME="${AWS_PROFILE:-default}"; EKS_COUNT=0

banner() {
    echo
    echo "============================================================"
    echo " $1"
    echo "============================================================"
    echo
}
info() { echo -e "${BLUE}[INFO]${NC} $1"; }
pass() { echo -e "${GREEN}[PASS]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
fail() { echo -e "${RED}[FAIL]${NC} $1"; exit 1; }

on_error() {
    local line="$1" code="$2"
    echo
    echo -e "${RED}[FAIL]${NC} AWS preparation failed at line ${line} (exit ${code})"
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

banner "AWS PLATFORM PREPARATION"
info "Repository : ${REPO_ROOT}"
info "Log        : ${LOG_FILE}"

banner "STAGE 1 - LOCAL TOOL VALIDATION"
require_binary aws
require_binary terraform
require_binary kubectl
require_binary helm
require_binary jq
AWS_CLI_STATUS="PASS"
aws --version
terraform version | head -n 1
kubectl version --client
helm version --short
pass "Local tooling validated"

banner "STAGE 2 - AWS AUTHENTICATION"
if ! aws sts get-caller-identity >/dev/null 2>&1; then
    warn "AWS credentials are not currently valid"
    info "Run: aws configure"
    fail "AWS authentication required"
fi
AWS_ACCOUNT_ID="$(aws sts get-caller-identity --query 'Account' --output text)"
AWS_USER_ARN="$(aws sts get-caller-identity --query 'Arn' --output text)"
[[ -n "${AWS_ACCOUNT_ID}" && "${AWS_ACCOUNT_ID}" != "None" ]] || fail "Unable to determine AWS account ID"
[[ -n "${AWS_USER_ARN}" && "${AWS_USER_ARN}" != "None" ]] || fail "Unable to determine AWS identity ARN"
AUTH_STATUS="PASS"; ACCOUNT_STATUS="PASS"
info "Account ID : ${AWS_ACCOUNT_ID}"
info "Identity   : ${AWS_USER_ARN}"
pass "AWS authentication validated"

banner "STAGE 3 - AWS REGION VALIDATION"
AWS_REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-}}"
if [[ -z "${AWS_REGION}" ]]; then AWS_REGION="$(aws configure get region 2>/dev/null || true)"; fi
[[ -n "${AWS_REGION}" ]] || fail "AWS region required. Set it with: aws configure set region <region>"
if ! aws ec2 describe-regions --region "${AWS_REGION}"     --query "Regions[?RegionName=='${AWS_REGION}'].RegionName" --output text |
    grep -qx "${AWS_REGION}"; then
    fail "AWS region is not available: ${AWS_REGION}"
fi
REGION_STATUS="PASS"
info "Active region: ${AWS_REGION}"
pass "AWS region validated"

banner "STAGE 4 - AWS ACCOUNT INVENTORY"
aws configure list --profile "${AWS_PROFILE_NAME}" || true
echo
aws configure list-profiles
echo
aws sts get-caller-identity
pass "AWS account inventory available"

banner "STAGE 5 - AWS REGION DISCOVERY"
REGION_COUNT="$(aws ec2 describe-regions --region "${AWS_REGION}" --query 'length(Regions)' --output text)"
[[ "${REGION_COUNT}" =~ ^[0-9]+$ && "${REGION_COUNT}" -gt 0 ]] || fail "Unable to discover AWS regions"
info "AWS regions available: ${REGION_COUNT}"
aws ec2 describe-regions --region "${AWS_REGION}"     --query 'Regions[].{Region:RegionName,OptInStatus:OptInStatus}' --output table
pass "AWS regions discovered"

banner "STAGE 6 - IAM VALIDATION"
if aws iam get-account-summary >/dev/null 2>&1; then
    IAM_STATUS="PASS"; pass "IAM account access validated"
else
    IAM_STATUS="WARN"
    warn "IAM account summary is not accessible"
    warn "Current identity may not have IAM read permissions"
fi

banner "STAGE 7 - AWS NETWORK DISCOVERY"
VPC_COUNT="$(aws ec2 describe-vpcs --region "${AWS_REGION}" --query 'length(Vpcs)' --output text)"
[[ "${VPC_COUNT}" =~ ^[0-9]+$ ]] || fail "Unable to query AWS VPCs"
info "VPCs found: ${VPC_COUNT}"
if [[ "${VPC_COUNT}" -gt 0 ]]; then
    aws ec2 describe-vpcs --region "${AWS_REGION}"         --query 'Vpcs[].{VpcId:VpcId,Cidr:CidrBlock,State:State,Default:IsDefault}' --output table
else
    warn "No VPCs currently exist in ${AWS_REGION}"
fi
SUBNET_COUNT="$(aws ec2 describe-subnets --region "${AWS_REGION}" --query 'length(Subnets)' --output text)"
SECURITY_GROUP_COUNT="$(aws ec2 describe-security-groups --region "${AWS_REGION}" --query 'length(SecurityGroups)' --output text)"
info "Subnets found: ${SUBNET_COUNT}"
info "Security groups found: ${SECURITY_GROUP_COUNT}"
NETWORK_STATUS="PASS"
pass "AWS network discovery completed"

banner "STAGE 8 - AWS AVAILABILITY ZONES"
AZ_COUNT="$(aws ec2 describe-availability-zones --region "${AWS_REGION}" --query 'length(AvailabilityZones)' --output text)"
[[ "${AZ_COUNT}" =~ ^[0-9]+$ && "${AZ_COUNT}" -gt 0 ]] || fail "Unable to discover AWS availability zones"
info "Availability zones: ${AZ_COUNT}"
aws ec2 describe-availability-zones --region "${AWS_REGION}"     --query 'AvailabilityZones[].{Zone:ZoneName,State:State}' --output table
pass "AWS availability zones discovered"

banner "STAGE 9 - EKS DISCOVERY"
aws eks list-clusters --region "${AWS_REGION}" >/dev/null
EKS_COUNT="$(aws eks list-clusters --region "${AWS_REGION}" --query 'length(clusters)' --output text)"
info "EKS clusters found: ${EKS_COUNT}"
if [[ "${EKS_COUNT}" -gt 0 ]]; then
    aws eks list-clusters --region "${AWS_REGION}" --output table
else
    warn "No EKS clusters currently exist"
    info "This is valid before EKS deployment"
fi
EKS_STATUS="PASS"
pass "EKS discovery completed"

banner "STAGE 10 - KUBECTL VALIDATION"
kubectl version --client
CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
if [[ -n "${CURRENT_CONTEXT}" ]]; then info "Current Kubernetes context: ${CURRENT_CONTEXT}"; else warn "No Kubernetes context currently configured"; fi
kubectl config get-contexts || true
KUBECTL_STATUS="PASS"
pass "kubectl validation completed"

banner "STAGE 11 - HELM VALIDATION"
helm version --short
helm repo list || true
HELM_STATUS="PASS"
pass "Helm validation completed"

banner "STAGE 12 - TERRAFORM VALIDATION"
terraform version
TERRAFORM_DIR="${REPO_ROOT}/platform/cloud/aws/eks/terraform/live/dev"
[[ -d "${TERRAFORM_DIR}" ]] || fail "AWS EKS Terraform directory not found: ${TERRAFORM_DIR}"
info "Terraform directory: ${TERRAFORM_DIR}"
pushd "${TERRAFORM_DIR}" >/dev/null
terraform init -input=false
terraform validate
popd >/dev/null
TERRAFORM_STATUS="PASS"
pass "AWS EKS Terraform configuration validated"

banner "AWS PLATFORM PREPARATION SCOREBOARD"
printf "%-34s %s\n" "AWS CLI" "${AWS_CLI_STATUS}"
printf "%-34s %s\n" "Authentication" "${AUTH_STATUS}"
printf "%-34s %s\n" "AWS Account" "${ACCOUNT_STATUS}"
printf "%-34s %s\n" "Region" "${REGION_STATUS}"
printf "%-34s %s\n" "IAM" "${IAM_STATUS}"
printf "%-34s %s\n" "Networking" "${NETWORK_STATUS}"
printf "%-34s %s\n" "EKS" "${EKS_STATUS}"
printf "%-34s %s\n" "kubectl" "${KUBECTL_STATUS}"
printf "%-34s %s\n" "Helm" "${HELM_STATUS}"
printf "%-34s %s\n" "Terraform" "${TERRAFORM_STATUS}"
echo

if [[ "${AWS_CLI_STATUS}" == "PASS" &&
      "${AUTH_STATUS}" == "PASS" &&
      "${ACCOUNT_STATUS}" == "PASS" &&
      "${REGION_STATUS}" == "PASS" &&
      "${NETWORK_STATUS}" == "PASS" &&
      "${EKS_STATUS}" == "PASS" &&
      "${KUBECTL_STATUS}" == "PASS" &&
      "${HELM_STATUS}" == "PASS" &&
      "${TERRAFORM_STATUS}" == "PASS" ]]; then
    echo "============================================================"
    echo "                 AWS PLATFORM READY"
    echo "============================================================"
    echo
    info "Account      : ${AWS_ACCOUNT_ID}"
    info "Identity     : ${AWS_USER_ARN}"
    info "Region       : ${AWS_REGION}"
    info "EKS clusters : ${EKS_COUNT}"
    info "Terraform    : ${TERRAFORM_DIR}"
    info "Log          : ${LOG_FILE}"
    echo
    pass "AWS platform preparation completed successfully"
    exit 0
fi

echo
echo "============================================================"
echo "             AWS PLATFORM NOT READY"
echo "============================================================"
echo
warn "One or more AWS preparation checks require attention"
info "Account : ${AWS_ACCOUNT_ID}"
info "Region  : ${AWS_REGION}"
info "Log     : ${LOG_FILE}"
exit 1
