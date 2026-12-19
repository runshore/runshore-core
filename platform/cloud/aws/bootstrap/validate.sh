#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

cd "${ROOT_DIR}"

command -v aws >/dev/null 2>&1 || {
    echo "[ERROR] aws unavailable"
    exit 1
}

command -v terraform >/dev/null 2>&1 || {
    echo "[ERROR] terraform unavailable"
    exit 1
}

aws sts get-caller-identity >/dev/null 2>&1 || {
    echo "[ERROR] AWS authentication unavailable"
    exit 1
}

echo
echo "=================================================="
echo " VALIDATE AWS PLATFORM"
echo "=================================================="

echo
echo "[STEP 1] AWS identity"

aws sts get-caller-identity

echo
echo "[STEP 2] Discover Terraform environment"

TERRAFORM_DIR=""

for candidate in \
    "${ROOT_DIR}/platform/cloud/aws/eks/terraform/live/dev" \
    "${ROOT_DIR}/platform/cloud/terraform/live/dev"
do
    if [[ -d "${candidate}" ]]; then
        TERRAFORM_DIR="${candidate}"
        break
    fi
done

if [[ -n "${TERRAFORM_DIR}" ]]; then

    echo "[OK] Terraform environment: ${TERRAFORM_DIR}"

    terraform -chdir="${TERRAFORM_DIR}" init \
        -input=false

    echo
    echo "[STEP 3] Terraform state"

    terraform -chdir="${TERRAFORM_DIR}" state list || true

else

    echo "[WARN] No Terraform live environment discovered"

fi

echo
echo "[STEP 4] AWS resource evidence"

aws ec2 describe-instances \
    --filters \
        "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query \
        'Reservations[].Instances[].[InstanceId,State.Name,InstanceType,PrivateIpAddress]' \
    --output table || true

echo
echo "[OK] AWS platform validation complete"
