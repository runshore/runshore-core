#!/usr/bin/env bash

set -euo pipefail

BASE="${HOME}/platform-orchestration-next/databases/mysql/bootstrap"

echo "=========================================="
echo "REMOVE MYSQL NUMERIC PREFIXES"
echo "=========================================="

echo "[INFO] Bootstrap directory:"
echo "${BASE}"

if [ ! -d "${BASE}" ]; then
  echo "[ERROR] Bootstrap directory not found"
  exit 1
fi

echo
echo "[STEP] Removing numeric prefixes"

rename_file() {
  local old="$1"
  local new="$2"

  if [ -f "${BASE}/${old}" ]; then
    mv "${BASE}/${old}" "${BASE}/${new}"

    echo "[OK] ${old} -> ${new}"
  fi
}

rename_file "00_deploy_mysql.sh" "deploy_mysql.sh"
rename_file "00_prepare_pxc.sh" "prepare_pxc.sh"
rename_file "01_deploy_operator.sh" "deploy_operator.sh"
rename_file "02_create_secrets.sh" "create_secrets.sh"
rename_file "03_render_manifest.sh" "render_manifest.sh"
rename_file "04_deploy_cluster.sh" "deploy_cluster.sh"

echo
echo "=========================================="
echo "FINAL BOOTSTRAP TREE"
echo "=========================================="

find "${BASE}" -maxdepth 1 -type f | sort

echo
echo "[OK] Numeric prefixes removed"

