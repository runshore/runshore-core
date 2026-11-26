#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

ROOT_DIR="$(
cd "${SCRIPT_DIR}/../../.." && pwd
)"

ENV_FILE="${ROOT_DIR}/shared/env/cloudwatch.env"

source "${ENV_FILE}"

echo
echo "=================================================="
echo " DEPLOY CLOUDWATCH STACK"
echo "=================================================="

echo
echo "[STEP 1] Deploy CloudWatch"

"${SCRIPT_DIR}/deploy_cloudwatch.sh" "${1:-full}"

echo
echo "[STEP 2] Validate CloudWatch"

"${ROOT_DIR}/observability/cloudwatch/validation/validate_cloudwatch.sh" "${1:-full}"

echo
echo "[OK] CloudWatch stack deployment complete"

