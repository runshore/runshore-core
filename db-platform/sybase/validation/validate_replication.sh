#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/sybase.env"

LOG_DIR="${RESOURCE_LOG_DIR}/replication"

mkdir -p "${LOG_DIR}"

LOG_FILE="${LOG_DIR}/validate_replication_$(date +%Y%m%d_%H%M%S).log"

exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo " VALIDATE SAP REPLICATION SERVER"
echo "=================================================="

cd "${ANSIBLE_DIR}"

ANSIBLE_CONFIG=ansible.cfg \
ansible-playbook \
  -i "${SYBASE_INVENTORY}" \
  playbooks/sybase/validate_replication.yml

echo
echo "=================================================="
echo " REPLICATION VALIDATION COMPLETE"
echo "=================================================="
