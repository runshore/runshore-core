#!/usr/bin/env bash

set -Eeuo pipefail

BUCKET="YOUR-BACKUP-BUCKET-NAME"

echo
echo "=================================================="
echo " PURGE S3 VERSIONED BUCKET"
echo "=================================================="

echo
echo "[STEP 1] Delete all object versions"

aws s3api list-object-versions \
  --bucket "${BUCKET}" \
  --output json \
| jq '
{
  Objects:
    (
      [.Versions[]? |
        {Key:.Key,VersionId:.VersionId}]
      +
      [.DeleteMarkers[]? |
        {Key:.Key,VersionId:.VersionId}]
    ),
  Quiet:true
}' > /tmp/delete.json

COUNT=$(jq '.Objects | length' /tmp/delete.json)

echo "[INFO] Objects/versions found: ${COUNT}"

if [[ "${COUNT}" -gt 0 ]]
then
    aws s3api delete-objects \
      --bucket "${BUCKET}" \
      --delete file:///tmp/delete.json
fi

echo
echo "[STEP 2] Verify bucket"

aws s3api list-object-versions \
  --bucket "${BUCKET}"

echo
echo "[OK] Bucket contents removed"
