#!/usr/bin/env bash
set -Eeuo pipefail
set -o errtrace

REGION="${AWS_REGION:-eu-west-2}"


# This script deletes backup objects and buckets: require explicit cloud intent.
if [[ "${SCOPE:-}" != "aws" || "${ALLOW_CLOUD_BACKUP_PURGE:-}" != "YES" ]]; then
    echo "[ERROR] Refusing cloud backup purge. Invoke explicitly with SCOPE=aws ALLOW_CLOUD_BACKUP_PURGE=YES." >&2
    exit 2
fi
CURRENT_KUBE_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
case "$CURRENT_KUBE_CONTEXT" in
    *database-assessment-platform-eks*) ;;
    *) echo "[ERROR] Refusing purge outside the expected EKS context: ${CURRENT_KUBE_CONTEXT:-unavailable}" >&2; exit 2 ;;
esac
CONTEXT_ACCOUNT="$(printf '%s' "$CURRENT_KUBE_CONTEXT" | sed -nE 's#^arn:aws:eks:[^:]+:([0-9]{12}):cluster/.*#\1#p')"
AWS_ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" || { echo "[ERROR] Cannot verify AWS account." >&2; exit 2; }
if [[ -z "$CONTEXT_ACCOUNT" || "$AWS_ACCOUNT" != "$CONTEXT_ACCOUNT" ]]; then
    echo "[ERROR] AWS account does not match EKS context; refusing purge." >&2
    exit 2
fi
# Fail closed if Kubernetes cannot prove whether a PXC cluster still uses the bucket.
PXC_QUERY=""
if PXC_JSON="$(kubectl -n mysql get pxc pxc-db -o json 2>&1)"; then
    LIVE_PXC_BUCKET="$(printf '%s' "$PXC_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("spec",{}).get("backup",{}).get("storages",{}).get("s3-backup",{}).get("s3",{}).get("bucket", ""))')"
else
    case "$PXC_JSON" in
        *NotFound*|*"not found"*) LIVE_PXC_BUCKET="" ;;
        *) echo "[ERROR] Cannot verify live PXC usage (${PXC_JSON}); refusing purge." >&2; exit 2 ;;
    esac
fi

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
    if [[ -n "${LIVE_PXC_BUCKET:-}" && "${BUCKET}" == "${LIVE_PXC_BUCKET}" ]]; then
        echo "[SKIP] Bucket is referenced by the live PXC resource: ${BUCKET}"
        continue
    fi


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
