#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"

LOG_DIR="${RESOURCE_LOG_DIR}/dataserver"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/validate_dataserver_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " VALIDATE SAP ASE DATASERVER"
echo "=================================================="

cd "${ANSIBLE_DIR}"

ANSIBLE_CONFIG=ansible.cfg \
ansible-playbook \
  -i "${SYBASE_INVENTORY}" \
  playbooks/sybase/validate_sapase.yml

echo
echo "=================================================="
echo " DATASERVER VALIDATION COMPLETE"
echo "=================================================="
