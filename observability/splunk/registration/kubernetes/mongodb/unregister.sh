#!/usr/bin/env bash

set -euo pipefail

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

echo
echo "=================================================="
echo " UNREGISTER MONGODB LOGS FROM SPLUNK"
echo "=================================================="

echo
echo "[STEP 1] Restore pre-Splunk MongoDB logcollector configuration"

bash "${INTEGRATION_ROOT}/destroy/remove.sh" all

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/mongodb-kubernetes.json"

rm -f "${STATE_FILE}" "${STATE_FILE}.tmp"

echo
echo "[OK] MongoDB Splunk log forwarding removed"
echo "[OK] Registration state cleared"
