#!/usr/bin/env bash

set -euo pipefail

LOG_DIR="${HOME}/platform-orchestration-next/infrastructure/logs"
LOG_FILE="${LOG_DIR}/validate_aws_cleanup.log"

mkdir -p "${LOG_DIR}"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo "AWS RESOURCE VALIDATION"
echo "=================================================="

echo
echo "[STEP 1] Validate AWS CLI"

command -v aws >/dev/null 2>&1

echo "[OK] AWS CLI present"

echo
echo "[STEP 2] Validate Terraform state"

TF_ROOT="${HOME}/platform-orchestration-next/infrastructure/terraform/live/dev"

if [[ -d "${TF_ROOT}" ]]
then

    cd "${TF_ROOT}"

    echo
    echo "[INFO] Terraform state resources"

    terraform state list || true

else

    echo "[WARN] Terraform environment missing"

fi

echo
echo "[STEP 3] Validate EC2 instances"

aws ec2 describe-instances \
--filters "Name=instance-state-name,Values=pending,running,stopping,stopped" \
--query 'Reservations[*].Instances[*].[InstanceId,State.Name,InstanceType,PrivateIpAddress]' \
--output table || true

echo
echo "[STEP 4] Validate EBS volumes"

aws ec2 describe-volumes \
--query 'Volumes[*].[VolumeId,State,Size,VolumeType]' \
--output table || true

echo
echo "[STEP 5] Validate Load Balancers"

aws elbv2 describe-load-balancers \
--query 'LoadBalancers[*].[LoadBalancerName,State.Code,Type]' \
--output table || true

echo
echo "[STEP 6] Validate Security Groups"

aws ec2 describe-security-groups \
--query 'SecurityGroups[*].[GroupId,GroupName,VpcId]' \
--output table || true

echo
echo "[STEP 7] Validate VPCs"

aws ec2 describe-vpcs \
--query 'Vpcs[*].[VpcId,CidrBlock,IsDefault]' \
--output table || true

echo
echo "[STEP 8] Validate Elastic IPs"

aws ec2 describe-addresses \
--query 'Addresses[*].[PublicIp,AllocationId,AssociationId]' \
--output table || true

echo
echo "[STEP 9] Validate NAT Gateways"

aws ec2 describe-nat-gateways \
--query 'NatGateways[*].[NatGatewayId,State,VpcId]' \
--output table || true

echo
echo "[STEP 10] Validate snapshots"

aws ec2 describe-snapshots \
--owner-ids self \
--query 'Snapshots[*].[SnapshotId,State,VolumeSize,StartTime]' \
--output table || true

echo
echo "[STEP 11] Validate IAM roles"

aws iam list-roles \
--query 'Roles[*].[RoleName,CreateDate]' \
--output table || true

echo
echo "[STEP 12] Validate IAM instance profiles"

aws iam list-instance-profiles \
--query 'InstanceProfiles[*].[InstanceProfileName,CreateDate]' \
--output table || true

echo
echo "[STEP 13] Validate customer-managed IAM policies"

aws iam list-policies \
--scope Local \
--query 'Policies[*].[PolicyName,Arn]' \
--output table || true

echo
echo "=================================================="
echo "AWS VALIDATION COMPLETE"
echo "=================================================="
