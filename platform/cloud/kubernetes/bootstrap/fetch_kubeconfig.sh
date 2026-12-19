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
source "${RUNTIME_ROOT}/inventory/runtime.env"

mkdir -p "${HOME}/.kube"

CONTROL_PLANE_USER="${DEFAULT_REMOTE_USER}"

echo
echo "[INFO] Fetch kubeconfig from control plane"
echo

scp \
-o StrictHostKeyChecking=no \
-i "${SSH_KEY_PATH}" \
"${CONTROL_PLANE_USER}@${CONTROL_PLANE_IP}:/home/${CONTROL_PLANE_USER}/.kube/config" \
/tmp/kubeconfig

echo
echo "[INFO] Replace private IP with public control plane IP"
echo

PRIVATE_IP=$(
grep server /tmp/kubeconfig | \
sed 's#.*https://##' | \
sed 's#:6443##'
)

sed -i.bak \
"s/${PRIVATE_IP}/${CONTROL_PLANE_IP}/g" \
/tmp/kubeconfig

mv /tmp/kubeconfig "${HOME}/.kube/config"

chmod 600 "${HOME}/.kube/config"

echo
echo "[OK] kubeconfig updated"
echo
