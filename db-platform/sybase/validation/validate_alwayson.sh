#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"

LOG_DIR="${RESOURCE_LOG_DIR}/alwayson"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/validate_alwayson_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo " VALIDATE SAP ASE ALWAYSON"
echo "=================================================="

cd "${ANSIBLE_DIR}"

ANSIBLE_CONFIG=ansible.cfg \
ansible-playbook \
  -i "${SYBASE_INVENTORY}" \
  playbooks/sybase/validate_alwayson.yml

echo
echo "=================================================="
echo " ALWAYSON VALIDATION COMPLETE"
echo "=================================================="
