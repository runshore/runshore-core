#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"
ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"
cd "${ROOT_DIR}"
source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/lib/platform.sh"
LOG_DIR="${LOG_ROOT}/aws"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/destroy_aws_infrastructure.log"
exec > >(tee -a "${LOG_FILE}") 2>&1
TERRAFORM_DIR="${CLOUD_ROOT}/aws/eks/terraform/live/dev"
# Confirmed live this session: this is the real, actually-deployed
# Terraform config (VPC + subnets + IAM roles + EKS cluster + node
# group, all in one place) -- the previous value here pointed at
# platform/cloud/terraform/live/dev, an entirely different, never-
# deployed legacy tree (raw EC2 kubeadm clusters + database VMs, all
# placeholder values, superseded by this EKS-managed approach).
INVENTORY_DIR="${RUNTIME_ROOT}/inventory"
echo
echo "=================================================="
echo " AWS INFRASTRUCTURE TEARDOWN"
echo "=================================================="
echo
echo "[STEP 1] Validate platform"
validate_terraform
validate_aws
echo
echo "[STEP 2] Validate Terraform directory"
if [[ ! -d "${TERRAFORM_DIR}" ]]
then
    echo "[ERROR] Missing Terraform directory"
    echo "[ERROR] ${TERRAFORM_DIR}"
    exit 1
fi
echo "[OK] Terraform directory found"
echo
echo "[STEP 3] Show Terraform state"
terraform \
    -chdir="${TERRAFORM_DIR}" \
    state list \
    || true
echo
echo "[STEP 4] Purge S3 backup buckets"
# Confirmed live this session: the EKS Terraform config we now correctly
# point at has no backup_bucket_name output at all (real outputs are
# cluster_arn/cluster_endpoint/cluster_name/region/subnet_ids/vpc_id
# only) -- that output existed on the old, now-abandoned Terraform tree
# this script used to depend on. Reuses the already-fixed, purpose-built
# platform/cloud/aws/destroy/clear_s3_backups.sh instead of re-deriving bucket names here.
CLEAR_S3_SCRIPT="${ROOT_DIR}/platform/cloud/aws/destroy/clear_s3_backups.sh"
if [[ -x "${CLEAR_S3_SCRIPT}" ]]; then
    bash "${CLEAR_S3_SCRIPT}"
else
    echo "[WARN] ${CLEAR_S3_SCRIPT} not found or not executable -- skipping S3 purge."
fi
echo
echo "[STEP 5] Terraform destroy"
terraform \
    -chdir="${TERRAFORM_DIR}" \
    destroy \
    -auto-approve
echo
echo "[STEP 6] Verify EC2 cleanup"
aws ec2 describe-instances \
    --filters Name=instance-state-name,Values=running,pending,stopping,stopped \
    --query 'Reservations[*].Instances[*].[InstanceId,State.Name]' \
    --output table \
    || true
echo
echo "[STEP 7] Verify EBS cleanup"
aws ec2 describe-volumes \
    --query 'Volumes[*].[VolumeId,State,Size]' \
    --output table \
    || true
echo
echo "[STEP 8] Remove runtime inventory"
rm -rf "${INVENTORY_DIR}"
echo "[OK] Runtime inventory removed"
echo
echo "=================================================="
echo " AWS INFRASTRUCTURE TEARDOWN COMPLETE"
echo "=================================================="
