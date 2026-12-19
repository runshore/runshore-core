#!/usr/bin/env bash
set -Eeuo pipefail
command -v envsubst >/dev/null 2>&1 || envsubst() { python3 "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../shared/bin/envsubst.py" "$@"; }   # dbplat-envsubst-fallback (no gettext needed)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
source "${ROOT_DIR}/shared/env/mysql.env"
source "${ROOT_DIR}/shared/env/platform.env"

export MYSQL_NAMESPACE
export PXC_CLUSTER_NAME
export PXC_OPERATOR_VERSION
export PXC_IMAGE
export PMM_CLIENT_IMAGE
export PMM_SERVER_HOST
export STORAGE_CLASS
export PXC_SIZE
export HAPROXY_SIZE
export PXC_STORAGE

RUNTIME_DIR="${ROOT_DIR}/db-platform/mysql/runtime"
# Local Kubernetes scope uses in-cluster MinIO, not real AWS S3 — same
# policy already applied to Postgres and MongoDB. The AWS-based template
# (pxc-cluster.yaml.tpl) and its ${MYSQL_BACKUP_BUCKET} dependency stay
# available on disk but unused here.
MANIFEST_TEMPLATE="${ROOT_DIR}/db-platform/mysql/manifests/pxc-cluster.yaml.minio.tpl"
MANIFEST_OUTPUT="${ROOT_DIR}/db-platform/mysql/manifests/pxc-cluster.yaml"

mkdir -p "${RUNTIME_DIR}"

echo "======================================"
echo " RENDER PXC MANIFEST"
echo "======================================"
echo
echo "[INFO] Render template"
envsubst < "${MANIFEST_TEMPLATE}" > "${MANIFEST_OUTPUT}"
echo
echo "[INFO] Rendered manifest"
cat "${MANIFEST_OUTPUT}"
echo
echo "[OK] Manifest rendered"
