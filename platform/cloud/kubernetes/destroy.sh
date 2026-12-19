#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/lib/platform.sh"

LOG_DIR="${ROOT_DIR}/runtime/logs"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/destroy_kubernetes_wrapper.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " KUBERNETES DESTROY"
echo "=================================================="

bash "${ROOT_DIR}/platform/cloud/kubernetes/destroy/destroy_kubernetes.sh"

echo
echo "=================================================="
echo " KUBERNETES DESTROY COMPLETE"
echo "=================================================="
