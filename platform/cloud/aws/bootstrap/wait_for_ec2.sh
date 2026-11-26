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
source "${ROOT_DIR}/shared/bashlib/ssh.sh"
source "${RUNTIME_ROOT}/inventory/runtime.env"

echo
echo "[INFO] Waiting for control plane SSH"
echo

wait_for_ssh \
"${CONTROL_PLANE_IP}" \
"${DEFAULT_REMOTE_USER}" \
"${SSH_KEY_PATH}"

echo
echo "[INFO] Waiting for worker SSH"
echo

for NODE in ${WORKER_IPS}
do
    wait_for_ssh \
    "${NODE}" \
    "${DEFAULT_REMOTE_USER}" \
    "${SSH_KEY_PATH}"
done

echo
echo "[OK] All nodes reachable"
