#!/usr/bin/env bash

set -euo pipefail

AWS_REGION="eu-west-2"

echo "======================================"
echo " AWS LAB TEARDOWN"
echo "======================================"

echo
echo "[PHASE 1] Discover EC2 instances"
echo

INSTANCE_IDS=$(
aws ec2 describe-instances \
  --region "${AWS_REGION}" \
  --filters \
    "Name=instance-state-name,Values=running,stopped,stopping,pending" \
  --query 'Reservations[*].Instances[*].[InstanceId,Tags[?Key==`Name`].Value|[0]]' \
  --output text \
| awk '$2 ~ /^k8s-/ {print $1}'
)

if [[ -n "${INSTANCE_IDS}" ]]
then

    echo "[INFO] Terminating:"
    echo "${INSTANCE_IDS}"

    aws ec2 terminate-instances \
      --region "${AWS_REGION}" \
      --instance-ids ${INSTANCE_IDS}

    echo
    echo "[INFO] Waiting for termination"

    aws ec2 wait instance-terminated \
      --region "${AWS_REGION}" \
      --instance-ids ${INSTANCE_IDS}

else

    echo "[INFO] No Kubernetes EC2 instances found"

fi

echo
echo "[PHASE 2] Release unattached Elastic IPs"
echo

ALLOC_IDS=$(
aws ec2 describe-addresses \
  --region "${AWS_REGION}" \
  --query 'Addresses[?AssociationId==null].AllocationId' \
  --output text
)

for ALLOC in ${ALLOC_IDS:-}
do
    echo "[INFO] Releasing Elastic IP ${ALLOC}"

    aws ec2 release-address \
      --region "${AWS_REGION}" \
      --allocation-id "${ALLOC}"
done

echo
echo "[PHASE 3] Delete unattached EBS volumes"
echo

VOLUME_IDS=$(
aws ec2 describe-volumes \
  --region "${AWS_REGION}" \
  --filters Name=status,Values=available \
  --query 'Volumes[*].VolumeId' \
  --output text
)

for VOL in ${VOLUME_IDS:-}
do
    echo "[INFO] Deleting volume ${VOL}"

    aws ec2 delete-volume \
      --region "${AWS_REGION}" \
      --volume-id "${VOL}"
done

echo
echo "[PHASE 4] Report remaining resources"
echo

echo
echo "Running instances:"
aws ec2 describe-instances \
  --region "${AWS_REGION}" \
  --filters Name=instance-state-name,Values=running \
  --query 'Reservations[*].Instances[*].[InstanceId,Tags[?Key==`Name`].Value|[0]]' \
  --output table

echo
echo "Remaining volumes:"
aws ec2 describe-volumes \
  --region "${AWS_REGION}" \
  --query 'Volumes[*].[VolumeId,State,Size]' \
  --output table

echo
echo "Remaining Elastic IPs:"
aws ec2 describe-addresses \
  --region "${AWS_REGION}" \
  --query 'Addresses[*].[PublicIp,AllocationId]' \
  --output table

echo
echo "======================================"
echo " AWS LAB TEARDOWN COMPLETE"
echo "======================================"

