#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd
)"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"

mkdir -p "${RESOURCE_LOG_DIR}/ase"

LOG_FILE="${RESOURCE_LOG_DIR}/ase/validate_ase_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo
echo "=================================================="
echo " VALIDATE SAP ASE"
echo "=================================================="

cd "${ANSIBLE_DIR}"

ANSIBLE_CONFIG=ansible.cfg \
ansible-playbook \
  -i "${SYBASE_INVENTORY}" \
  playbooks/sybase/validate_sapase.yml

echo
echo "=================================================="
echo " ASE VALIDATION COMPLETE"
echo "=================================================="
