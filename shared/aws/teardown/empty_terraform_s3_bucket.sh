#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

cd "${ROOT_DIR}"

BUCKET_NAME="${1:-}"

if [[ -z "${BUCKET_NAME}" ]]
then
    echo "[ERROR] Usage: $0 <bucket-name>"
    exit 1
fi

EVIDENCE_DIR="${ROOT_DIR}/evidence/postgres"

echo "=================================================="
echo " EMPTY VERSIONED S3 BUCKET"
echo "=================================================="

echo
echo "[INFO] Bucket: ${BUCKET_NAME}"

echo
echo "[STEP 1] Validate tooling"

command -v aws >/dev/null
command -v jq >/dev/null

echo "[OK] AWS CLI available"
echo "[OK] jq available"

echo
echo "[STEP 2] Validate bucket existence"

BUCKET_MATCH="$(
    aws s3api list-buckets \
        --query "Buckets[?Name=='${BUCKET_NAME}'].Name" \
        --output text
)"

if [[ -z "${BUCKET_MATCH}" ]]
then
    echo "[OK] Bucket already absent"
    exit 0
fi

echo "[OK] Bucket exists"

echo
echo "[STEP 3] Capture WAL archive evidence"

mkdir -p "${EVIDENCE_DIR}"

aws s3 ls "s3://${BUCKET_NAME}" \
    --recursive \
    > "${EVIDENCE_DIR}/${BUCKET_NAME}-wal-archive.txt" \
    2>/dev/null || true

echo "[OK] WAL archive evidence captured"

echo
echo "[STEP 4] Delete object versions"

VERSIONS="$(
    aws s3api list-object-versions \
        --bucket "${BUCKET_NAME}" \
        --output json |
    jq -r '.Versions[]? | [.Key,.VersionId] | @tsv'
)"

while IFS=$'\t' read -r KEY VERSION
do
    [[ -n "${KEY}" ]] || continue

    echo "[INFO] Removing version ${KEY} ${VERSION}"

    aws s3api delete-object \
        --bucket "${BUCKET_NAME}" \
        --key "${KEY}" \
        --version-id "${VERSION}" \
        >/dev/null
done <<< "${VERSIONS}"

echo "[OK] Object versions removed"

echo
echo "[STEP 5] Delete delete markers"

DELETE_MARKERS="$(
    aws s3api list-object-versions \
        --bucket "${BUCKET_NAME}" \
        --output json |
    jq -r '.DeleteMarkers[]? | [.Key,.VersionId] | @tsv'
)"

while IFS=$'\t' read -r KEY VERSION
do
    [[ -n "${KEY}" ]] || continue

    echo "[INFO] Removing delete marker ${KEY} ${VERSION}"

    aws s3api delete-object \
        --bucket "${BUCKET_NAME}" \
        --key "${KEY}" \
        --version-id "${VERSION}" \
        >/dev/null
done <<< "${DELETE_MARKERS}"

echo "[OK] Delete markers removed"

echo
echo "[STEP 6] Remove bucket"

aws s3 rb "s3://${BUCKET_NAME}"

echo "[OK] Bucket removal requested"

echo
echo "[STEP 7] Validate bucket removal"

BUCKET_MATCH="$(
    aws s3api list-buckets \
        --query "Buckets[?Name=='${BUCKET_NAME}'].Name" \
        --output text
)"

if [[ -n "${BUCKET_MATCH}" ]]
then
    echo "[ERROR] Bucket still exists"
    exit 1
fi

echo "[OK] Bucket removed"

echo
echo "=================================================="
echo " VERSIONED S3 BUCKET REMOVED"
echo "=================================================="
