#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# CONFIGURATION
###############################################################################

BUCKET="${1:?Usage: $0 <bucket-name>}"

TMP_DIR="/tmp/s3-purge"

mkdir -p "${TMP_DIR}"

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
# VALIDATION
###############################################################################

command -v aws >/dev/null 2>&1 || \
    fail "aws CLI not installed"

command -v jq >/dev/null 2>&1 || \
    fail "jq not installed"

###############################################################################
# MAIN LOOP
###############################################################################

while true
do

    aws s3api list-object-versions \
        --bucket "${BUCKET}" \
        > "${TMP_DIR}/versions.json"

    COUNT=$(jq '
        (
            (.Versions // []) |
            length
        )
        +
        (
            (.DeleteMarkers // []) |
            length
        )
    ' "${TMP_DIR}/versions.json")

    if [[ "${COUNT}" -eq 0 ]]; then

        log "No versions or delete markers remain"

        break

    fi

    log "Found ${COUNT} objects to remove"

    jq '
    {
      Objects:
      (
        [
          (.Versions // [])[]
          |
          {
            Key:.Key,
            VersionId:.VersionId
          }
        ]
        +
        [
          (.DeleteMarkers // [])[]
          |
          {
            Key:.Key,
            VersionId:.VersionId
          }
        ]
      )[0:1000],
      Quiet:true
    }
    ' "${TMP_DIR}/versions.json" \
    > "${TMP_DIR}/delete.json"

    BATCH_COUNT=$(jq '.Objects | length' "${TMP_DIR}/delete.json")

    log "Deleting batch of ${BATCH_COUNT}"

    aws s3api delete-objects \
        --bucket "${BUCKET}" \
        --delete "file://${TMP_DIR}/delete.json" \
        >/dev/null

done

###############################################################################
# DELETE BUCKET
###############################################################################

log "Removing bucket"

aws s3 rb "s3://${BUCKET}"

###############################################################################
# COMPLETE
###############################################################################

log "Bucket successfully removed"

