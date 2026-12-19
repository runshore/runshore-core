#!/usr/bin/env bash

set -euo pipefail

BASE="${HOME}/platform-orchestration-next/databases/mysql/bootstrap"
TEARDOWN="${HOME}/platform-orchestration-next/databases/mysql/teardown"

echo "=========================================="
echo "REMOVE MYSQL SCRIPT PREFIXES"
echo "=========================================="

rename_if_exists() {
  local source="$1"
  local target="$2"

  if [ -f "${source}" ]; then
    mv "${source}" "${target}"

    echo "[OK] $(basename "${source}") -> $(basename "${target}")"
  fi
}

echo
echo "[STEP] Removing bootstrap prefixes"

rename_if_exists \
  "${BASE}/00_deploy_mysql.sh" \
  "${BASE}/deploy_mysql.sh"

rename_if_exists \
  "${BASE}/00_prepare_pxc.sh" \
  "${BASE}/prepare_pxc.sh"

rename_if_exists \
  "${BASE}/01_deploy_operator.sh" \
  "${BASE}/deploy_operator.sh"

rename_if_exists \
  "${BASE}/02_create_secrets.sh" \
  "${BASE}/create_secrets.sh"

rename_if_exists \
  "${BASE}/03_render_manifest.sh" \
  "${BASE}/render_manifest.sh"

rename_if_exists \
  "${BASE}/04_deploy_cluster.sh" \
  "${BASE}/deploy_cluster.sh"

echo
echo "[STEP] Removing teardown prefixes"

rename_if_exists \
  "${TEARDOWN}/99_destroy_mysql.sh" \
  "${TEARDOWN}/destroy_mysql.sh"

echo
echo "=========================================="
echo "FINAL MYSQL TREE"
echo "=========================================="

tree "${HOME}/platform-orchestration-next/databases/mysql"

echo
echo "[OK] Prefix removal complete"

