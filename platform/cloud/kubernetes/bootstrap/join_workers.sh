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

LOG_FILE="${RUNTIME_ROOT}/logs/join_workers.log"

mkdir -p "${RUNTIME_ROOT}/logs"

exec > >(tee -a "${LOG_FILE}") 2>&1

JOIN_CMD_FILE="/tmp/kubeadm_join_cmd.sh"

if [[ ! -f "${JOIN_CMD_FILE}" ]]
then
    echo
    echo "[ERROR] kubeadm join command missing"
    echo "[INFO] Bootstrap control plane first"
    echo
    exit 1
fi

echo
echo "=================================================="
echo " WORKER NODE JOIN"
echo "=================================================="
echo

for NODE in ${WORKER_IPS}
do

    echo
    echo "[INFO] Processing worker: ${NODE}"
    echo

    echo
    echo "[INFO] Install Kubernetes prerequisites"
    echo

    scp \
    -i "${SSH_KEY_PATH}" \
    -o StrictHostKeyChecking=no \
    ./platform/cloud/kubernetes/bootstrap/scripts/install_kubernetes_prereqs.sh \
    "${CONTROL_PLANE_USER}@${NODE}:/tmp/install_kubernetes_prereqs.sh"

    ssh \
    -i "${SSH_KEY_PATH}" \
    -o StrictHostKeyChecking=no \
    "${CONTROL_PLANE_USER}@${NODE}" \
    "chmod +x /tmp/install_kubernetes_prereqs.sh && sudo /tmp/install_kubernetes_prereqs.sh"

    echo
    echo "[INFO] Copy worker join script"
    echo

    scp \
    -i "${SSH_KEY_PATH}" \
    -o StrictHostKeyChecking=no \
    ./platform/cloud/kubernetes/bootstrap/scripts/join_worker.sh \
    "${CONTROL_PLANE_USER}@${NODE}:/tmp/join_worker.sh"

    echo
    echo "[INFO] Copy kubeadm join command"
    echo

    scp \
    -i "${SSH_KEY_PATH}" \
    -o StrictHostKeyChecking=no \
    "${JOIN_CMD_FILE}" \
    "${CONTROL_PLANE_USER}@${NODE}:/tmp/kubeadm_join_cmd.sh"

    echo
    echo "[INFO] Execute worker join"
    echo

    ssh \
    -i "${SSH_KEY_PATH}" \
    -o StrictHostKeyChecking=no \
    "${CONTROL_PLANE_USER}@${NODE}" \
    "chmod +x /tmp/join_worker.sh && sudo /tmp/join_worker.sh"

    echo
    echo "[OK] Worker joined: ${NODE}"
    echo

done

echo
echo "[INFO] Final cluster status"
echo

ssh \
-i "${SSH_KEY_PATH}" \
-o StrictHostKeyChecking=no \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}" \
"kubectl get nodes -o wide"

echo
echo "=================================================="
echo " WORKER JOIN COMPLETE"
echo "=================================================="
