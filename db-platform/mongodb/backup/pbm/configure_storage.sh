#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/db-platform/mongodb/shared/env/mongodb.env"
source "${ROOT_DIR}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${ROOT_DIR}" || exit 1

echo
echo "=================================================="
echo " PBM STORAGE CONFIGURATION"
echo "=================================================="
echo

PBM_CONTAINER="${PBM_CONTAINER:-pbm-agent}"
MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"

mkdir -p "${ROOT_DIR}/runtime"
TMP_CONFIG="/tmp/pbm-storage-config.yaml"

echo "[INFO] Constructing local storage descriptor schema payload..."
cat <<EOF > "${TMP_CONFIG}"
storage:
  type: s3
  s3:
    region: us-east-1
    endpointUrl: http://minio:9000
    forcePathStyle: true
    bucket: mongodb-backups
    credentials:
      access-key-id: ${MINIO_ROOT_USER}
      secret-access-key: ${MINIO_ROOT_PASSWORD}
    maxUploadParts: 10000
    storageClass: STANDARD
    insecureSkipTLSVerify: true
pitr:
  enabled: true
EOF

echo "[INFO] Syncing configuration profile file over to the agent..."
docker cp "${TMP_CONFIG}" "${PBM_CONTAINER}:/tmp/storage.yaml"
rm -f "${TMP_CONFIG}"

echo "[INFO] Wiping broken configuration elements from cluster tracking namespace..."
docker exec -i "${MONGODB_CONTAINER}" mongosh \
  -u "${MONGODB_USER}" -p "${MONGODB_PASSWORD}" --authenticationDatabase admin --quiet <<EOF
db = db.getSiblingDB("admin");
db.getCollection("pbmConfig").deleteMany({});
db.getCollection("pbmLock").deleteMany({});
db.getCollection("pbmLockOp").deleteMany({});

let cfg = rs.conf();
cfg.settings = cfg.settings || {};
cfg.settings.getLastErrorDefaults = { w: 1, wtimeout: 0 };
rs.reconfig(cfg, { force: true });
EOF

echo "[INFO] Restarting PBM Agent thread to initialize empty memory states..."
docker restart "${PBM_CONTAINER}" >/dev/null
sleep 3

echo "[INFO] Applying physical configuration variables natively using the PBM engine..."
docker exec "${PBM_CONTAINER}" pbm config --file /tmp/storage.yaml

echo "[INFO] Forcing active agent catalog tracking re-synchronization loop..."
docker exec "${PBM_CONTAINER}" pbm config --force-resync >/dev/null 2>&1 || true
sleep 2

echo "=================================================="
echo " STORAGE DEPLOYMENT SECURED"
echo "=================================================="
echo
docker exec "${PBM_CONTAINER}" pbm status
echo

