#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-eu-west-2}}"
export AWS_REGION="${REGION}"
export AWS_DEFAULT_REGION="${REGION}"

echo
echo "=================================================="
echo " AWS EKS TERRAFORM ENVIRONMENT"
echo "=================================================="
echo "[INFO] Terraform directory : ${SCRIPT_DIR}"
echo "[INFO] AWS region          : ${REGION}"

for cmd in aws terraform jq; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "[ERROR] Required command not found: ${cmd}"
    exit 1
  fi
  echo "[PASS] ${cmd} detected"
done

echo "[INFO] Checking AWS authentication..."
if ! aws sts get-caller-identity >/dev/null 2>&1; then
  echo "[ERROR] AWS authentication unavailable."
  echo "[ERROR] Verify: aws configure"
  exit 1
fi

CALLER="$(aws sts get-caller-identity --output json)"
ACCOUNT_ID="$(jq -r '.Account' <<<"${CALLER}")"
ARN="$(jq -r '.Arn' <<<"${CALLER}")"

echo "[PASS] AWS authentication available"
echo "[INFO] Account ID : ${ACCOUNT_ID}"
echo "[INFO] Caller ARN : ${ARN}"

aws ec2 describe-availability-zones   --region "${REGION}"   --query 'AvailabilityZones[?State==`available`].ZoneName'   --output text >/dev/null

echo "[PASS] AWS region validated"

terraform init
echo "[PASS] Terraform initialized"

terraform validate
echo "[PASS] Terraform configuration validated"

echo
echo "=================================================="
echo " AWS TERRAFORM ENVIRONMENT READY"
echo "=================================================="
echo "Account ID     : ${ACCOUNT_ID}"
echo "Region         : ${REGION}"
echo "Authentication : AWS CLI/default credential chain"
echo
echo "Next:"
echo "  terraform plan -out=eks.plan"
echo
echo "No AWS resources were created by this script."
