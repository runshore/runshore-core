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
# DISCOVER ORPHANED VOLUMES
###############################################################################

log "Discovering unattached EBS volumes"

mapfile -t VOLUMES < <(

aws ec2 describe-volumes \
  --region "${AWS_REGION}" \
  --filters Name=status,Values=available \
  --query 'Volumes[*].VolumeId' \
  --output text

)

###############################################################################
# NO RESULTS
###############################################################################

if [[ ${#VOLUMES[@]} -eq 0 ]]; then

    echo
    echo "[INFO] No orphaned EBS volumes detected"
    echo

    exit 0

fi

###############################################################################
# REPORT
###############################################################################

echo
echo "======================================================="
echo " ORPHANED EBS VOLUMES"
echo "======================================================="
echo

aws ec2 describe-volumes \
  --region "${AWS_REGION}" \
  --filters Name=status,Values=available \
  --query 'Volumes[*].[VolumeId,Size,VolumeType,State,CreateTime]' \
  --output table

###############################################################################
# DRY RUN
###############################################################################

if [[ "${MODE}" == "--dry-run" ]]; then

    echo
    echo "[INFO] Dry run only"
    echo "[INFO] Re-run with --execute to delete volumes"
    echo

    exit 0

fi

###############################################################################
# EXECUTION VALIDATION
###############################################################################

if [[ "${MODE}" != "--execute" ]]; then

    fail "Unsupported mode: ${MODE}"

fi

###############################################################################
# DELETE VOLUMES
###############################################################################

log "Deleting orphaned EBS volumes"

for volume_id in "${VOLUMES[@]}"
do

    echo "[DELETE] ${volume_id}"

    aws ec2 delete-volume \
      --region "${AWS_REGION}" \
      --volume-id "${volume_id}"

done

###############################################################################
# COMPLETE
###############################################################################

echo
echo "[INFO] Cleanup complete"
echo

