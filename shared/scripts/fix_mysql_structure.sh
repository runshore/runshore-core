#!/usr/bin/env bash

set -euo pipefail

BASE="${HOME}/platform-orchestration-next/databases/mysql"

echo "=========================================="
echo "MYSQL STRUCTURE NORMALIZATION"
echo "=========================================="

echo "[INFO] Base directory:"
echo "${BASE}"

if [ ! -d "${BASE}" ]; then
  echo "[ERROR] Directory does not exist:"
  echo "${BASE}"
  exit 1
fi

echo
echo "[STEP] Removing duplicate operator bootstrap tree"

rm -rf "${BASE}/operator/bootstrap" || true
rm -rf "${BASE}/operator/validation" || true

if [ -d "${BASE}/operator" ]; then
  rmdir "${BASE}/operator" 2>/dev/null || true
fi

echo "[OK] Operator duplicate paths cleaned"

echo
echo "[STEP] Removing duplicate cluster bootstrap tree"

rm -rf "${BASE}/cluster/bootstrap" || true
rm -rf "${BASE}/cluster/validation" || true

if [ -d "${BASE}/cluster" ]; then
  rmdir "${BASE}/cluster" 2>/dev/null || true
fi

echo "[OK] Cluster duplicate paths cleaned"

echo
echo "[STEP] Validating retained canonical structure"

REQUIRED_DIRS=(
  "${BASE}/bootstrap"
  "${BASE}/diagnostics"
  "${BASE}/env"
  "${BASE}/logs"
  "${BASE}/manifests"
  "${BASE}/runtime"
  "${BASE}/teardown"
  "${BASE}/validation"
)

for dir in "${REQUIRED_DIRS[@]}"; do
  if [ ! -d "${dir}" ]; then
    echo "[ERROR] Missing required directory:"
    echo "  ${dir}"
    exit 1
  fi
done

echo "[OK] Canonical structure validated"

echo
echo "=========================================="
echo "FINAL MYSQL TREE"
echo "=========================================="

find "${BASE}" -maxdepth 3 | sort

echo
echo "[OK] Normalization complete"

