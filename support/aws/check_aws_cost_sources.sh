#!/usr/bin/env bash

set -Eeuo pipefail

REGION="${AWS_REGION:-eu-west-2}"

echo
echo "=================================================="
echo " AWS COST SOURCE AUDIT"
echo "=================================================="
echo "Region: ${REGION}"
echo

###############################################################################
# EC2
###############################################################################

echo "===== EC2 INSTANCES ====="

aws ec2 describe-instances \
  --region "${REGION}" \
  --query 'Reservations[*].Instances[*].[InstanceId,State.Name,InstanceType]' \
  --output table

echo

###############################################################################
# EBS VOLUMES
###############################################################################

echo "===== EBS VOLUMES ====="

aws ec2 describe-volumes \
  --region "${REGION}" \
  --query 'Volumes[*].[VolumeId,State,Size,VolumeType]' \
  --output table

echo

###############################################################################
# SNAPSHOTS
###############################################################################

echo "===== EBS SNAPSHOTS ====="

ACCOUNT_ID=$(aws sts get-caller-identity \
  --query Account \
  --output text)

aws ec2 describe-snapshots \
  --region "${REGION}" \
  --owner-ids "${ACCOUNT_ID}" \
  --query 'Snapshots[*].[SnapshotId,StartTime,VolumeSize]' \
  --output table

echo

###############################################################################
# ELASTIC IPS
###############################################################################

echo "===== ELASTIC IPS ====="

aws ec2 describe-addresses \
  --region "${REGION}" \
  --query 'Addresses[*].[PublicIp,AllocationId,AssociationId]' \
  --output table

echo

###############################################################################
# LOAD BALANCERS
###############################################################################

echo "===== LOAD BALANCERS ====="

aws elbv2 describe-load-balancers \
  --region "${REGION}" \
  --query 'LoadBalancers[*].[LoadBalancerName,State.Code]' \
  --output table 2>/dev/null || true

echo

###############################################################################
# NAT GATEWAYS
###############################################################################

echo "===== NAT GATEWAYS ====="

aws ec2 describe-nat-gateways \
  --region "${REGION}" \
  --query 'NatGateways[*].[NatGatewayId,State]' \
  --output table

echo

###############################################################################
# S3
###############################################################################

echo "===== S3 BUCKETS ====="

aws s3 ls

echo

###############################################################################
# VPCS
###############################################################################

echo "===== VPCS ====="

aws ec2 describe-vpcs \
  --region "${REGION}" \
  --query 'Vpcs[*].[VpcId,IsDefault]' \
  --output table

echo

###############################################################################
# SECURITY GROUPS
###############################################################################

echo "===== SECURITY GROUPS ====="

aws ec2 describe-security-groups \
  --region "${REGION}" \
  --query 'SecurityGroups[*].[GroupId,GroupName]' \
  --output table

echo

###############################################################################
# COST EXPLORER
###############################################################################

echo "===== LAST 30 DAYS COST ====="

START=$(date -v-30d +%Y-%m-%d 2>/dev/null || date -d "30 days ago" +%F)
END=$(date +%F)

aws ce get-cost-and-usage \
  --time-period Start=${START},End=${END} \
  --granularity MONTHLY \
  --metrics UnblendedCost \
  --query 'ResultsByTime[*].Total.UnblendedCost' \
  --output table 2>/dev/null || \
echo "Cost Explorer not enabled"

echo
echo "=================================================="
echo " AUDIT COMPLETE"
echo "=================================================="
