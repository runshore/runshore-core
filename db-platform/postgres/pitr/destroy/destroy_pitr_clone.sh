#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/postgres.env"

LOG_ROOT="${LOG_ROOT:-${ROOT_DIR}/shared/logs}"   # dbplat-pitr-clone-cleanup: postgres.env does not set it (same as run_pitr_demo.sh)
RESOURCE_LOG_DIR="${LOG_ROOT}/postgres/pitr"
LOG_DIR="${RESOURCE_LOG_DIR}"
mkdir -p "${LOG_DIR}"

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
LOG_FILE="${LOG_DIR}/teardown_pitr_clone_${TIMESTAMP}.log"
exec > >(tee -a "${LOG_FILE}") 2>&1

echo "=================================================="
echo " TEARDOWN PITR CLONE"
echo "=================================================="

kubectl delete cluster \
platform-postgres-pitr \
-n postgres \
--ignore-not-found=true \
--wait=true \
--timeout=120s || true

echo
echo "[OK] PITR clone removed"
echo
echo "=================================================="
echo " PITR CLONE TEARDOWN COMPLETE"
echo "=================================================="
