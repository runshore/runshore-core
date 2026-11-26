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

LOG_FILE="${LOG_DIR}/deploy_kubernetes.log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " KUBERNETES DEPLOYMENT"
echo "=================================================="

validate_aws

bash "${ROOT_DIR}/platform/cloud/kubernetes/bootstrap/deploy_kubernetes.sh"

bash "${ROOT_DIR}/platform/cloud/kubernetes/storage/bootstrap/deploy_storage.sh"

bash "${ROOT_DIR}/platform/cloud/kubernetes/validation/validate_cluster.sh"

echo
echo "=================================================="
echo " KUBERNETES DEPLOYMENT COMPLETE"
echo "=================================================="
