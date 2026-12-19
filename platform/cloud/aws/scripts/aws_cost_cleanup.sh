#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# CONFIGURATION
###############################################################################

AWS_REGION="${AWS_REGION:-eu-west-2}"

MODE="${1:---dry-run}"

###############################################################################
# FUNCTIONS
###############################################################################

log() {

    echo
    echo "[INFO] $1"
    echo

}

fail() {

    echo
    echo "[ERROR] $1"
    echo

    exit 1

}

###############################################################################
# VALIDATE AWS CLI
###############################################################################

command -v aws >/dev/null 2>&1 || \
    fail "aws CLI not installed"

###############################################################################
# HEADER
###############################################################################

echo
echo "======================================================="
echo " AWS COST CLEANUP"
echo "======================================================="
echo

###############################################################################
# EBS VOLUMES
###############################################################################

log "Discovering unattached EBS volumes"

mapfile -t EBS_VOLUMES < <(

aws ec2 describe-volumes \
  --region "${AWS_REGION}" \
  --filters Name=status,Values=available \
  --query 'Volumes[*].VolumeId' \
  --output text

)

###############################################################################
# ELASTIC IPS
###############################################################################

log "Discovering unassociated Elastic IPs"

mapfile -t EIPS < <(

aws ec2 describe-addresses \
  --region "${AWS_REGION}" \
  --query 'Addresses[?AssociationId==null].AllocationId' \
  --output text

)

###############################################################################
# LOAD BALANCERS
###############################################################################

log "Discovering Load Balancers"

mapfile -t LOAD_BALANCERS < <(

aws elbv2 describe-load-balancers \
  --region "${AWS_REGION}" \
  --query 'LoadBalancers[*].LoadBalancerArn' \
  --output text 2>/dev/null || true

)

###############################################################################
# TARGET GROUPS
###############################################################################

log "Discovering Target Groups"

mapfile -t TARGET_GROUPS < <(

aws elbv2 describe-target-groups \
  --region "${AWS_REGION}" \
  --query 'TargetGroups[*].TargetGroupArn' \
  --output text 2>/dev/null || true

)

###############################################################################
# NAT GATEWAYS
###############################################################################

log "Discovering NAT Gateways"

mapfile -t NAT_GWS < <(

aws ec2 describe-nat-gateways \
  --region "${AWS_REGION}" \
  --query 'NatGateways[?State!=`deleted`].NatGatewayId' \
  --output text

)

###############################################################################
# REPORT
###############################################################################

echo
echo "======================================================="
echo " DISCOVERY SUMMARY"
echo "======================================================="
echo

echo "EBS Volumes   : ${#EBS_VOLUMES[@]}"
echo "Elastic IPs   : ${#EIPS[@]}"
echo "Load Balancers: ${#LOAD_BALANCERS[@]}"
echo "Target Groups : ${#TARGET_GROUPS[@]}"
echo "NAT Gateways  : ${#NAT_GWS[@]}"
echo

###############################################################################
# DRY RUN
###############################################################################

if [[ "${MODE}" == "--dry-run" ]]; then

    echo "[INFO] Dry run complete"
    echo "[INFO] Re-run with --execute to delete resources"

    exit 0

fi

###############################################################################
# EXECUTION VALIDATION
###############################################################################

[[ "${MODE}" == "--execute" ]] || \
    fail "Unsupported mode: ${MODE}"

###############################################################################
# DELETE LOAD BALANCERS
###############################################################################

for lb in "${LOAD_BALANCERS[@]}"
do

    [[ -n "${lb}" ]] || continue

    echo "[DELETE] Load Balancer: ${lb}"

    aws elbv2 delete-load-balancer \
      --region "${AWS_REGION}" \
      --load-balancer-arn "${lb}"

done

###############################################################################
# DELETE TARGET GROUPS
###############################################################################

for tg in "${TARGET_GROUPS[@]}"
do

    [[ -n "${tg}" ]] || continue

    echo "[DELETE] Target Group: ${tg}"

    aws elbv2 delete-target-group \
      --region "${AWS_REGION}" \
      --target-group-arn "${tg}" || true

done

###############################################################################
# DELETE NAT GATEWAYS
###############################################################################

for nat in "${NAT_GWS[@]}"
do

    [[ -n "${nat}" ]] || continue

    echo "[DELETE] NAT Gateway: ${nat}"

    aws ec2 delete-nat-gateway \
      --region "${AWS_REGION}" \
      --nat-gateway-id "${nat}"

done

###############################################################################
# RELEASE ELASTIC IPS
###############################################################################

for eip in "${EIPS[@]}"
do

    [[ -n "${eip}" ]] || continue

    echo "[RELEASE] Elastic IP: ${eip}"

    aws ec2 release-address \
      --region "${AWS_REGION}" \
      --allocation-id "${eip}"

done

###############################################################################
# DELETE EBS VOLUMES
###############################################################################

for vol in "${EBS_VOLUMES[@]}"
do

    [[ -n "${vol}" ]] || continue

    echo "[DELETE] EBS Volume: ${vol}"

    aws ec2 delete-volume \
      --region "${AWS_REGION}" \
      --volume-id "${vol}"

done

###############################################################################
# COMPLETE
###############################################################################

echo
echo "======================================================="
echo " CLEANUP COMPLETE"
echo "======================================================="
echo
