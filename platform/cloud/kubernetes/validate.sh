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

LOG_FILE="${LOG_DIR}/validate_kubernetes.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " KUBERNETES VALIDATION"
echo "=================================================="

validate_kubernetes

bash "${ROOT_DIR}/platform/cloud/kubernetes/validation/validate_cluster.sh"

bash "${ROOT_DIR}/platform/cloud/kubernetes/storage/validation/validate_storage.sh"

echo
echo "=================================================="
echo " KUBERNETES VALIDATION COMPLETE"
echo "=================================================="
