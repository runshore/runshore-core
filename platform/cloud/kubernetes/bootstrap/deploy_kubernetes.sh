#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=================================================="
echo " KUBERNETES BOOTSTRAP"
echo "=================================================="

echo
echo "[STEP 1] Bootstrap control plane"
echo

bash "${SCRIPT_DIR}/bootstrap_control_plane.sh"

echo
echo "[STEP 2] Join worker nodes"
echo

bash "${SCRIPT_DIR}/join_workers.sh"

echo
echo "[STEP 3] Fetch kubeconfig"
echo

bash "${SCRIPT_DIR}/fetch_kubeconfig.sh"

echo
echo "=================================================="
echo " KUBERNETES READY"
echo "=================================================="
