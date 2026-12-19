#!/usr/bin/env bash

set -euo pipefail

MANIFEST="${HOME}/platform-orchestration-next/db-platform/mysql/manifests/pxc-cluster.yaml"

echo "=========================================="
echo "PREPARE DEV PXC PROFILE"
echo "=========================================="

if [ ! -f "${MANIFEST}" ]; then
  echo "[ERROR] Manifest not found"
  exit 1
fi

cp "${MANIFEST}" "${MANIFEST}.bak"

echo
echo "[STEP] Enable single-node lab mode"

if ! grep -q "unsafeFlags:" "${MANIFEST}"; then

cat <<'BLOCK' >> "${MANIFEST}"

  unsafeFlags:
    pxcSize: true

BLOCK

fi

echo
echo "[STEP] Validate unsafe flags"

grep -A3 "unsafeFlags" "${MANIFEST}"

echo
echo "[OK] Lab profile enabled"

