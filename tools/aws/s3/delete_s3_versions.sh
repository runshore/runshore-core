# Production-Grade S3 Versioned Bucket Cleanup Script

#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# CONFIGURATION
###############################################################################

BUCKET_NAME="YOUR-BACKUP-BUCKET-NAME"

###############################################################################
# HEADER
###############################################################################

echo
echo "=================================================="
echo " DESTROY VERSIONED S3 BACKUP CONTENT"
echo "=================================================="

echo
echo "[INFO] Bucket: ${BUCKET_NAME}"

###############################################################################
# STEP 1 — VALIDATE BUCKET
###############################################################################

echo
echo "[STEP 1] Validate bucket"
echo

aws s3api head-bucket \
--bucket "${BUCKET_NAME}"

echo "[OK] Bucket reachable"

###############################################################################
# STEP 2 — REMOVE CURRENT OBJECTS
###############################################################################

echo
echo "[STEP 2] Remove current objects"
echo

aws s3 rm \
"s3://${BUCKET_NAME}" \
--recursive || true

echo "[OK] Current objects removed"

###############################################################################
# STEP 3 — REMOVE OBJECT VERSIONS
###############################################################################

echo
echo "[STEP 3] Remove object versions"
echo

VERSIONS_JSON="$(mktemp)"

aws s3api list-object-versions \
--bucket "${BUCKET_NAME}" \
> "${VERSIONS_JSON}"

VERSION_COUNT=$(
jq '.Versions | length' "${VERSIONS_JSON}"
)

if [[ "${VERSION_COUNT}" -gt 0 ]]
then

    echo "[INFO] Removing ${VERSION_COUNT} object versions"

    jq -r '
    .Versions[] |
    @base64
    ' "${VERSIONS_JSON}" \
    | while read -r VERSION
    do

        _jq() {
            echo "${VERSION}" | base64 --decode | jq -r "${1}"
        }

        KEY="$(_jq '.Key')"

        VERSION_ID="$(_jq '.VersionId')"

        echo "[INFO] Removing version:"
        echo "       Key       : ${KEY}"
        echo "       VersionId : ${VERSION_ID}"

        aws s3api delete-object \
        --bucket "${BUCKET_NAME}" \
        --key "${KEY}" \
        --version-id "${VERSION_ID}"

    done

else

    echo "[INFO] No object versions found"

fi

###############################################################################
# STEP 4 — REMOVE DELETE MARKERS
###############################################################################

echo
echo "[STEP 4] Remove delete markers"
echo

DELETE_MARKER_COUNT=$(
jq '.DeleteMarkers | length' "${VERSIONS_JSON}"
)

if [[ "${DELETE_MARKER_COUNT}" -gt 0 ]]
then

    echo "[INFO] Removing ${DELETE_MARKER_COUNT} delete markers"

    jq -r '
    .DeleteMarkers[] |
    @base64
    ' "${VERSIONS_JSON}" \
    | while read -r MARKER
    do

        _jq() {
            echo "${MARKER}" | base64 --decode | jq -r "${1}"
        }

        KEY="$(_jq '.Key')"

        VERSION_ID="$(_jq '.VersionId')"

        echo "[INFO] Removing delete marker:"
        echo "       Key       : ${KEY}"
        echo "       VersionId : ${VERSION_ID}"

        aws s3api delete-object \
        --bucket "${BUCKET_NAME}" \
        --key "${KEY}" \
        --version-id "${VERSION_ID}"

    done

else

    echo "[INFO] No delete markers found"

fi

###############################################################################
# STEP 5 — VALIDATE BUCKET EMPTY
###############################################################################

echo
echo "[STEP 5] Validate bucket empty"
echo

aws s3 ls \
"s3://${BUCKET_NAME}" \
--recursive

REMAINING_OBJECTS=$(
aws s3api list-object-versions \
--bucket "${BUCKET_NAME}" \
| jq '
    (
        (.Versions // []) +
        (.DeleteMarkers // [])
    ) | length
'
)

if [[ "${REMAINING_OBJECTS}" -gt 0 ]]
then

    echo "[ERROR] Bucket still contains versions or delete markers"

    exit 1

fi

echo "[OK] Bucket fully emptied"

###############################################################################
# STEP 6 — DELETE BUCKET
###############################################################################

echo
echo "[STEP 6] Delete bucket"
echo

aws s3api delete-bucket \
--bucket "${BUCKET_NAME}"

echo "[OK] Bucket deleted"

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " S3 BACKUP CLEANUP COMPLETE"
echo "=================================================="

