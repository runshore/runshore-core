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
echo " REGISTER MYSQL -> SPLUNK (OTEL)"
echo "=================================================="

[[ -x "${INTEGRATION}" ]] || {
    echo "[ERROR] MySQL Splunk integration script is missing or not executable:"
    echo "        ${INTEGRATION}"
    exit 1
}

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/mysql-kubernetes.json"

mkdir -p "${STATE_DIR}"

# Registration is not TRUE merely because the PXC configuration has changed.
# Remove any previous success marker before starting a new registration attempt.
rm -f "${STATE_FILE}"

bash "${INTEGRATION}" all

# configure.sh all has now completed:
#   - prerequisites
#   - discovery
#   - HEC Secret convergence
#   - PXC LogCollector configuration
#   - PXC reconciliation
#   - live Splunk HEC validation
#
# Only now is registration considered complete.
TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

cat > "${STATE_FILE}.tmp" <<JSON
{
  "status": "REGISTERED",
  "marker": "pxc-db",
  "verified_at": "${TIMESTAMP}"
}
JSON

chmod 600 "${STATE_FILE}.tmp"
mv "${STATE_FILE}.tmp" "${STATE_FILE}"

echo
echo "[OK] MySQL -> Splunk OTel registration complete"
echo "[OK] Registration state recorded: REGISTERED"
