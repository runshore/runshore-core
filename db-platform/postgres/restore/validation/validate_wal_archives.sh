#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"

LOG_DIR="${RESOURCE_LOG_DIR}"

mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"

LOG_FILE="${LOG_DIR}/validate_wal_archives_${TIMESTAMP}.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo " VALIDATE WAL ARCHIVES"
echo "=================================================="

echo "[INFO] Log file: ${LOG_FILE}"

echo
echo "[STEP 1] Discover backup bucket"
echo

BUCKET_NAME=$(
terraform \
-chdir="${CLOUD_ROOT}/terraform/live/dev" \
output -raw backup_bucket_name
)

echo "[OK] Bucket: ${BUCKET_NAME}"

echo
echo "[STEP 2] Display WAL archives"
echo

aws s3 ls \
"s3://${BUCKET_NAME}" \
--recursive

echo
echo "[STEP 3] Validate WAL archive existence"
echo

WAL_COUNT=$(
aws s3 ls \
"s3://${BUCKET_NAME}" \
--recursive \
| grep wals \
| wc -l
)

echo "[INFO] WAL archive count: ${WAL_COUNT}"

if [[ "${WAL_COUNT}" -gt 0 ]]
then
    echo "[OK] WAL archives detected"
else
    echo "[ERROR] No WAL archives detected"
    exit 1
fi

echo
echo "=================================================="
echo " WAL ARCHIVE VALIDATION COMPLETE"
echo "=================================================="

echo
echo "[INFO] Log file: ${LOG_FILE}"
