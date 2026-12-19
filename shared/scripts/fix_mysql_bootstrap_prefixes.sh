#!/usr/bin/env bash

set -euo pipefail

BASE="${HOME}/platform-orchestration-next/databases/mysql/bootstrap"

echo "=========================================="
echo "MYSQL BOOTSTRAP PREFIX NORMALIZATION"
echo "=========================================="

echo "[INFO] Bootstrap directory:"
echo "${BASE}"

if [ ! -d "${BASE}" ]; then
  echo "[ERROR] Bootstrap directory not found"
  exit 1
fi

echo
echo "[STEP] Renaming non-numbered bootstrap scripts"

if [ -f "${BASE}/deploy_mysql.sh" ]; then
  mv "${BASE}/deploy_mysql.sh" \
     "${BASE}/00_deploy_mysql.sh"

  echo "[OK] deploy_mysql.sh -> 00_deploy_mysql.sh"
fi

if [ -f "${BASE}/prepare_pxc.sh" ]; then
  mv "${BASE}/prepare_pxc.sh" \
     "${BASE}/00_prepare_pxc.sh"

  echo "[OK] prepare_pxc.sh -> 00_prepare_pxc.sh"
fi

echo
echo "=========================================="
echo "FINAL BOOTSTRAP TREE"
echo "=========================================="

find "${BASE}" -maxdepth 1 -type f | sort

echo
echo "[OK] Prefix normalization complete"

