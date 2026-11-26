#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# CONFIG
###############################################################################

LOGDIR="runtime/aws/s3_teardown/$(date +%Y%m%d-%H%M%S)"

mkdir -p "${LOGDIR}"

###############################################################################
# FUNCTIONS
###############################################################################

log() {
    echo "[$(date '+%F %T')] $*"
}

discover_buckets() {

    terraform state list \
      | grep aws_s3_bucket \
      | while read -r resource
    do
        terraform state show "${resource}" \
          | awk -F'= ' '/^[[:space:]]*bucket[[:space:]]*=/{gsub(/"/,"",$2);print $2}'
    done
}

empty_bucket() {

    local bucket="$1"

    log "Processing bucket: ${bucket}"

    while true
    do

        aws s3api list-object-versions \
          --bucket "${bucket}" \
          > "${LOGDIR}/versions.json"

        local count

        count=$(
            jq '
            ((.Versions // []) | length)
            +
            ((.DeleteMarkers // []) | length)
            ' "${LOGDIR}/versions.json"
        )

        if [[ "${count}" -eq 0 ]]
        then
            log "Bucket already empty"
            break
        fi

        jq '
        {
          Objects:
          (
            [(.Versions // [])[] |
              {Key:.Key,VersionId:.VersionId}]
            +
            [(.DeleteMarkers // [])[] |
              {Key:.Key,VersionId:.VersionId}]
          ),
          Quiet:true
        }
        ' "${LOGDIR}/versions.json" \
        > "${LOGDIR}/delete.json"

        aws s3api delete-objects \
          --bucket "${bucket}" \
          --delete "file://${LOGDIR}/delete.json" \
          >/dev/null

        log "Deleted batch containing ${count} objects"

    done

    REMAINING=$(
        aws s3api list-object-versions \
          --bucket "${bucket}" \
          --query '
          length(Versions)+length(DeleteMarkers)
          ' \
          --output text 2>/dev/null || echo 0
    )

    if [[ "${REMAINING}" != "0" ]]
    then
        log "ERROR: Bucket still contains objects"
        return 1
    fi

    log "Bucket verified empty"

    aws s3 rb "s3://${bucket}"

    log "Bucket deleted"
}

###############################################################################
# MAIN
###############################################################################

mapfile -t BUCKETS < <(discover_buckets)

if [[ "${#BUCKETS[@]}" -eq 0 ]]
then
    log "No S3 buckets discovered from Terraform state"
    exit 0
fi

printf '%s\n' "${BUCKETS[@]}" \
  > "${LOGDIR}/discovered_buckets.txt"

for bucket in "${BUCKETS[@]}"
do
    empty_bucket "${bucket}"
done

log "S3 teardown complete"
