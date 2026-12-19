#!/usr/bin/env bash

set -Eeuo pipefail

BASE_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd
)"

source "${BASE_DIR}/shared/env/sybase.env"

INVENTORY="${SYBASE_INVENTORY}"

cd "${BASE_DIR}/automation/ansible"

ANSIBLE_CONFIG=ansible.cfg \
ansible-playbook \
  -i "${INVENTORY}" \
  playbooks/sybase/teardown_s3_backup_mount.yml

ansible \
  -i "${INVENTORY}" \
  sybase_all \
  -m shell \
  -a '
echo "=== MOUNT ==="
mount | grep s3 || true

echo "=== PROCESS ==="
pgrep -af s3fs || true

echo "=== FSTAB ==="
grep -n s3fs /etc/fstab || true

echo "=== CREDS ==="
ls -l /etc/passwd-s3fs 2>/dev/null || true

echo "=== MOUNTPOINT ==="
ls -ld /mnt/backups 2>/dev/null || true
'
