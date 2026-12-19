#!/usr/bin/env bash
set -Eeuo pipefail
set -o errtrace

REGION="${AWS_REGION:-eu-west-2}"

# Definitive list of your target backup buckets
BUCKETS=(
    "mongodb-db-backups-772054156942-1785249625"
    "mysql-db-backups-772054156942-1785238733"
    "postgres-db-backups-772054156942-1785225079"
)

echo "=================================================="
echo " AWS S3 COST OPTIMIZATION: BACKUP PURGE ROUTINE"
echo "=================================================="

for BUCKET in "${BUCKETS[@]}"; do
    echo -e "\n[TARGET] Processing bucket: s3://${BUCKET}"

    # 1. Verify bucket existence to prevent script syntax bailing
    if ! aws s3api head-bucket --bucket "${BUCKET}" 2>/dev/null; then
        echo "[SKIP] Bucket does not exist or access is restricted. Moving to next target."
        continue
    fi

    echo "[STEP 1] Checking and erasing hidden object versions/delete markers..."
    # Loop to clear object versions (essential for PXC/Galera/PITR binary tracking buckets)
    while true; do
        VERSIONS=$(aws s3api list-object-versions --bucket "${BUCKET}" --max-items 1000 --output json --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}')
        if [[ "${VERSIONS}" != "null" && $(echo "${VERSIONS}" | grep -c "Key") -gt 0 ]]; then
            echo "Removing up to 1000 object versions..."
            aws s3api delete-objects --bucket "${BUCKET}" --delete "${VERSIONS}" >/dev/null
        else
            break
        fi
    done

    # Loop to clear version delete markers
    while true; do
        MARKERS=$(aws s3api list-object-versions --bucket "${BUCKET}" --max-items 1000 --output json --query '{Objects: DeleteMarkers[].{Key:Key,VersionId:VersionId}}')
        if [[ "${MARKERS}" != "null" && $(echo "${MARKERS}" | grep -c "Key") -gt 0 ]]; then
            echo "Removing up to 1000 version delete markers..."
            aws s3api delete-objects --bucket "${BUCKET}" --delete "${MARKERS}" >/dev/null
        else
            break
        fi
    done

    # 2. Force-empty standard objects if any remaining stragglers exist
    echo "[STEP 2] Executing standard object sync eviction pass..."
    aws s3 rm "s3://${BUCKET}" --recursive 2>/dev/null

    # 3. Perform final bucket destruction
    echo "[STEP 3] Deleting bucket structural entity..."
    if aws s3api delete-bucket --bucket "${BUCKET}" 2>/dev/null; then
        echo -e "\033[0;32m[OK] Successfully removed s3://${BUCKET}\033[0m"
    else
        # Fallback to standard rb command if structural hooks are locked
        aws s3 rb "s3://${BUCKET}" --force
    fi
done

echo -e "\n=================================================="
echo " PURGE COMPLETE: Current Active S3 Footprint:"
echo "=================================================="
aws s3 ls
echo "=================================================="
