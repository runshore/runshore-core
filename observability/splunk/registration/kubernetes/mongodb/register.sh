#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"
INTEGRATION="${ROOT_DIR}/observability/splunk/mongodb-splunk-integration/deploy/configure.sh"

cd "${ROOT_DIR}"

STATE_DIR="${ROOT_DIR}/runtime/state/splunk-registration"
STATE_FILE="${STATE_DIR}/mongodb-kubernetes.json"

mkdir -p "${STATE_DIR}"

# Registration is not TRUE merely because the integration has begun
# converging. Remove any previous success marker before a new attempt.
rm -f "${STATE_FILE}"

echo
echo "=================================================="
echo " REGISTER MONGODB LOGS INTO SPLUNK"
echo "=================================================="

[[ -x "${INTEGRATION}" ]] || {
    echo "[ERROR] MongoDB Splunk integration script is missing or not executable:"
    echo "        ${INTEGRATION}"
    exit 1
}

echo
echo "[STEP 1] Converge complete MongoDB -> Splunk lifecycle"

bash "${INTEGRATION}" all

# The complete MongoDB -> Splunk registration workflow has now succeeded.
# Only now is registration considered complete.
TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

cat > "${STATE_FILE}.tmp" <<JSON
{
  "status": "REGISTERED",
  "marker": "mongodb",
  "verified_at": "${TIMESTAMP}"
}
JSON

chmod 600 "${STATE_FILE}.tmp"
mv "${STATE_FILE}.tmp" "${STATE_FILE}"

echo
echo "[OK] MongoDB logs successfully registered into Splunk"
echo "[OK] Registration state recorded: REGISTERED"
