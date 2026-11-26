#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
OBSERVABILITY_ROOT="${ROOT_DIR}/observability"

cd "${ROOT_DIR}"

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/splunk.env"

INTEGRATION="${OBSERVABILITY_ROOT}/splunk/mysql-splunk-integration/deploy/configure.sh"

echo
echo "=================================================="
echo " UNREGISTER MYSQL FROM SPLUNK"
echo "=================================================="

[[ -x "${INTEGRATION}" ]] || {
    echo "[ERROR] MySQL Splunk integration script is missing or not executable:"
    echo "        ${INTEGRATION}"
    exit 1
}

bash "${INTEGRATION}" reset

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/mysql-kubernetes.json"

rm -f "${STATE_FILE}" "${STATE_FILE}.tmp"

echo
echo "[OK] MySQL -> Splunk OTel registration removed"
echo "[OK] Registration state cleared"
