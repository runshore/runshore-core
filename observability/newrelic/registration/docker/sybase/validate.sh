#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

NRI_DB_CONTAINER="newrelic-sybase-nridb"
STATE_FILE="${ROOT_DIR}/runtime/state/newrelic-registration/sybase-docker.json"

echo "=================================================="
echo " VALIDATE SYBASE NEW RELIC REGISTRATION (nri-db)"
echo "=================================================="
echo

FAIL_REASON=""

if ! docker ps --format '{{.Names}}' | grep -qx "${NRI_DB_CONTAINER}"; then
    FAIL_REASON="Container ${NRI_DB_CONTAINER} is not running."
fi

if [[ -z "${FAIL_REASON}" ]]; then
    RECENT_LOGS="$(docker logs "${NRI_DB_CONTAINER}" --tail 50 2>&1 || true)"

    if echo "${RECENT_LOGS}" | grep -qi "exception\|error\|failed"; then
        echo "[WARN] Recent logs contain error-like text:"
        echo "${RECENT_LOGS}" | grep -i "exception\|error\|failed" | tail -5
    fi

    if [[ -z "${RECENT_LOGS}" ]]; then
        FAIL_REASON="Container produced no log output at all."
    fi
fi

TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

mkdir -p "$(dirname "${STATE_FILE}")"

if [[ -n "${FAIL_REASON}" ]]; then
echo "[FAIL] ${FAIL_REASON}"
cat > "${STATE_FILE}" <<JSON
{
"status": "FAILED",
"reason": "${FAIL_REASON}",
"verified_at": "${TIMESTAMP}"
}
JSON
exit 1
fi

echo "[PASS] Container running and producing log output."
echo
echo "[MANUAL STEP REQUIRED] Confirm real delivery in New Relic by running"
echo "this NRQL query in New Relic's UI:"
echo
# dbplat-workload-live: nri-db sends Sybase data as event type SYBASE
echo "  FROM SYBASE SELECT count(*) SINCE 10 minutes ago"

echo
echo "nri-db's Event API delivery cannot be verified from this script"
echo "alone (New Relic ingest has its own delay, and this script has no"
echo "New Relic query API credentials configured). Once confirmed"
echo "manually, mark this registration REGISTERED by re-running this"
echo "script with CONFIRM_DELIVERY=true."

if [[ "${CONFIRM_DELIVERY:-false}" == "true" ]]; then
  cat > "${STATE_FILE}" <<JSON
  {"status": "REGISTERED",
  "marker": "manual-nrql-confirmation",
  "verified_at": "${TIMESTAMP}"
  }
JSON

echo
echo "[OK] State marked REGISTERED."
fi
