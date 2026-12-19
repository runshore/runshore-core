#!/usr/bin/env bash

set -Eeuo pipefail

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
export OBSERVABILITY_ROOT="${ROOT_DIR}/observability"
LOG_ROOT="${ROOT_DIR}/shared/logs"

cd "${ROOT_DIR}"
export OBSERVABILITY_ROOT
export LOG_ROOT


source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/splunk.env"

INTEGRATION_ROOT="${OBSERVABILITY_ROOT}/splunk/mongodb-splunk-integration"
MONGODB_NAMESPACE="mongodb"
MONGODB_HEC_SECRET="mongodb-splunk-hec"

echo
echo "=================================================="
echo " VALIDATE MONGODB SPLUNK REGISTRATION"
echo "=================================================="

echo
echo "[STEP 1] Validate MongoDB-local HEC Secret"

kubectl get secret "${MONGODB_HEC_SECRET}" \
  -n "${MONGODB_NAMESPACE}" >/dev/null

echo "[OK] ${MONGODB_HEC_SECRET} secret present"

echo
echo "[STEP 2] Validate MongoDB Splunk integration"

bash "${INTEGRATION_ROOT}/validation/validate.sh" "${1:-all}"

echo
echo "[OK] MongoDB Splunk registration validated"
echo "[INFO] This validates the configured collector path; check Splunk Web"
echo "[INFO] separately to confirm indexed events."
