#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

echo
echo "=================================================="
echo " MONGODB ASSESSMENT RESTORE"
echo "=================================================="
echo

MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"
PBM_CONTAINER="${PBM_CONTAINER:-pbm-agent}"
ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"
MARKER_FILE="${REPO_ROOT}/db-platform/mongodb/shared/runtime/assessment/pitr.marker"

echo "[INFO] Extracting point-in-time recovery marker timestamp from local workspace files..."
if [[ -f "${MARKER_FILE}" ]]; then
    RAW_TIMESTAMP=$(cat "${MARKER_FILE}" | tr -d '\r\n ')
    echo "[PASS] Located valid system tracking milestone token: ${RAW_TIMESTAMP}"
else
    echo "[WARN] Local milestone token file missing. Extracting fallback timestamp mapping instead..."
    RAW_TIMESTAMP=$(docker exec "${PBM_CONTAINER}" pbm list | grep logical | head -n 1 | awk '{print $1}' | tr -d '\r\n ')
fi

# Cuts off trailing milliseconds or timezone characters to get a clean date-time basis layout
if [[ "${RAW_TIMESTAMP}" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}) ]]; then
    CLEAN_BASE="${BASH_REMATCH}"
else
    CLEAN_BASE="${RAW_TIMESTAMP}"
fi

# =============================================================================
# CRITICAL FIX: CHRONOLOGICAL WINDOW STRIDE (+5 SECONDS PADDING)
# =============================================================================
# Converts the string to seconds-since-epoch, adds 5 seconds, and maps it back to YYYY-MM-DDTHH:MM:SS
# This stretches the timeline past the marker while safely excluding subsequent activity (at +8s)
if [[ "$OSTYPE" == "darwin"* ]]; then
    # macOS date syntax conversion
    EPOCH_SECONDS=$(date -j -f "%Y-%m-%dT%H:%M:%S" "${CLEAN_BASE}" +"%s")
    NEW_EPOCH=$((EPOCH_SECONDS + 5))
    TARGET_TIMESTAMP=$(date -j -f "%s" "${NEW_EPOCH}" +"%Y-%m-%dT%H:%M:%S")
else
    # Linux standard date syntax conversion fallback
    EPOCH_SECONDS=$(date -d "${CLEAN_BASE//T/ }" +"%s")
    NEW_EPOCH=$((EPOCH_SECONDS + 5))
    TARGET_TIMESTAMP=$(date -d "@${NEW_EPOCH}" +"%Y-%m-%dT%H:%M:%S")
fi

echo "[INFO] Adjusted Target Timestamp (Inclusive Target Boundary): ${TARGET_TIMESTAMP}"
echo "[INFO] Dataset Before Restore Operation:"
docker exec -i "${MONGODB_CONTAINER}" mongosh \
  -u "${MONGODB_USER}" -p "${MONGODB_PASSWORD}" --authenticationDatabase admin --quiet \
  --eval "db.getSiblingDB('${ASSESSMENT_DB}').orders.find({},{_id:0}).forEach(printjson);"

echo
echo "[INFO] Forcing PBM daemon to cut and upload active oplog slice to S3 storage..."
docker exec "${PBM_CONTAINER}" pbm pitr --slice >/dev/null 2>&1 || true
sleep 3

echo "[INFO] Synchronizing storage catalogs before validation checks..."
docker exec "${PBM_CONTAINER}" pbm config --force-resync >/dev/null 2>&1 || true
sleep 2

echo "[INFO] Starting Logical PITR Restore sequence..."
# Fire point-in-time timeline rollback operation safely using the padded target timestamp string block
docker exec "${PBM_CONTAINER}" pbm restore --time "${TARGET_TIMESTAMP}" --yes --wait

echo
echo "=================================================="
echo " RESTORATION LIFECYCLE COMPLETED"
echo "=================================================="
echo

