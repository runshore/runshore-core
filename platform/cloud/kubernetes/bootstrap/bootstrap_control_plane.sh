#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${RUNTIME_ROOT}/inventory/runtime.env"

CONTROL_PLANE_USER="${DEFAULT_REMOTE_USER}"

LOG_FILE="${RUNTIME_ROOT}/logs/bootstrap_control_plane.log"

mkdir -p "${RUNTIME_ROOT}/logs"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " CONTROL PLANE BOOTSTRAP"
echo "=================================================="

echo
echo "[INFO] Remove stale join artifacts"
echo

rm -f /tmp/kubeadm_join_cmd.sh || true

echo
echo "[INFO] Copy prerequisite installer"
echo

scp \
-i "${SSH_KEY_PATH}" \
-o StrictHostKeyChecking=no \
./platform/cloud/kubernetes/bootstrap/scripts/install_kubernetes_prereqs.sh \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}:/tmp/install_kubernetes_prereqs.sh"

echo
echo "[INFO] Install Kubernetes prerequisites"
echo

ssh \
-i "${SSH_KEY_PATH}" \
-o StrictHostKeyChecking=no \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}" \
"chmod +x /tmp/install_kubernetes_prereqs.sh && sudo /tmp/install_kubernetes_prereqs.sh"

echo
echo "[INFO] Copy bootstrap script to control plane"
echo

scp \
-i "${SSH_KEY_PATH}" \
-o StrictHostKeyChecking=no \
./platform/cloud/kubernetes/bootstrap/scripts/bootstrap_cluster.sh \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}:/tmp/bootstrap_cluster.sh"

echo
echo "[INFO] Execute control plane bootstrap"
echo

ssh \
-i "${SSH_KEY_PATH}" \
-o StrictHostKeyChecking=no \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}" \
"chmod +x /tmp/bootstrap_cluster.sh && sudo APISERVER_ENDPOINT=${CONTROL_PLANE_IP} bash /tmp/bootstrap_cluster.sh"

echo
echo "[INFO] Retrieve kubeadm join command"
echo

scp \
-i "${SSH_KEY_PATH}" \
-o StrictHostKeyChecking=no \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}:/tmp/kubeadm_join_cmd.sh" \
/tmp/kubeadm_join_cmd.sh

chmod +x /tmp/kubeadm_join_cmd.sh

echo
echo "=================================================="
echo " CONTROL PLANE READY"
echo "=================================================="
