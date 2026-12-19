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
export PXC_SIZE
export HAPROXY_SIZE
export PXC_STORAGE

echo
echo "=================================================="
echo " RENDER + APPLY MYSQL MINIO DIAGNOSTIC MANIFEST"
echo "=================================================="
echo

envsubst < "${ROOT_DIR}/db-platform/mysql/manifests/pxc-cluster.yaml.minio.tpl" \
    > "${ROOT_DIR}/db-platform/mysql/manifests/pxc-cluster.yaml.minio"

echo "[INFO] Rendered manifest:"
cat "${ROOT_DIR}/db-platform/mysql/manifests/pxc-cluster.yaml.minio"

echo
echo "[STEP] Apply"
kubectl apply -f "${ROOT_DIR}/db-platform/mysql/manifests/pxc-cluster.yaml.minio"

echo
echo "[OK] Applied. Trigger a backup with:"
echo '  kubectl apply -f - <<EOF'
echo '  apiVersion: pxc.percona.com/v1'
echo '  kind: PerconaXtraDBClusterBackup'
echo '  metadata:'
echo "    name: minio-diag-\$(date +%s)"
echo "    namespace: ${MYSQL_NAMESPACE:-mysql}"
echo '  spec:'
echo "    pxcCluster: ${PXC_CLUSTER_NAME:-pxc-db}"
echo '    storageName: minio-backup'
echo '    activeDeadlineSeconds: 150'
echo '  EOF'
