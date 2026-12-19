#!/usr/bin/env bash
#
# Read-only validation of the New Relic Sybase registration (kubernetes).
# Called by the RunShore UI: VALIDATE (registration.go). Changes nothing.
# Checks the resources sybase/register.sh creates and leaves in place.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
SYBASE_NAMESPACE="${SYBASE_NAMESPACE:-sybase}"
SYBASE_DEPLOYMENT="${SYBASE_DEPLOYMENT:-platform-sybase}"
NRI_DB_DEPLOYMENT="${NRI_DB_DEPLOYMENT:-newrelic-sybase-nridb}"
NRI_DB_ENV_SECRET="${NRI_DB_ENV_SECRET:-newrelic-sybase-nridb-env}"
NRI_DB_CONFIG_SECRET="${NRI_DB_CONFIG_SECRET:-newrelic-sybase-nridb-config}"
STATE_FILE="${STATE_DIR}/newrelic-sybase.json"

echo
echo "=================================================="
echo " VALIDATE SYBASE NEW RELIC REGISTRATION"
echo "=================================================="

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    printf "%-30s %-45s PASS\n" "$1" "$2"
    PASS_COUNT=$((PASS_COUNT + 1))
}

fail() {
    printf "%-30s %-45s FAIL\n" "$1" "$2"
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

echo
printf "%-30s %-45s %s\n" "CHECK" "DETAIL" "RESULT"
printf "%-30s %-45s %s\n" "------------------------------" "---------------------------------------------" "------"

###############################################################################
# Kubernetes API
###############################################################################

if kubectl get --raw='/readyz' >/dev/null 2>&1; then
    pass "Kubernetes API" "reachable"
else
    fail "Kubernetes API" "unreachable"
fi

###############################################################################
# Sybase server
###############################################################################

SYB_AVAIL="$(kubectl get deployment "${SYBASE_DEPLOYMENT}" -n "${SYBASE_NAMESPACE}" -o jsonpath='{.status.availableReplicas}' 2>/dev/null || true)"
if [[ -n "${SYB_AVAIL}" && "${SYB_AVAIL}" -ge 1 ]]; then
    pass "Sybase deployment" "${SYBASE_NAMESPACE}/${SYBASE_DEPLOYMENT} available"
else
    fail "Sybase deployment" "${SYBASE_NAMESPACE}/${SYBASE_DEPLOYMENT} not available"
fi

###############################################################################
# Collector secrets (names only)
###############################################################################

for _s in "${NRI_DB_ENV_SECRET}" "${NRI_DB_CONFIG_SECRET}"; do
    if kubectl get secret "${_s}" -n "${NEWRELIC_NAMESPACE}" >/dev/null 2>&1; then
        pass "Collector secret" "${_s}"
    else
        fail "Collector secret" "${_s} absent"
    fi
done

###############################################################################
# nri-db collector
###############################################################################

NRI_READY="$(kubectl get deployment "${NRI_DB_DEPLOYMENT}" -n "${NEWRELIC_NAMESPACE}" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
if [[ -n "${NRI_READY}" && "${NRI_READY}" -ge 1 ]]; then
    pass "nri-db collector" "${NRI_DB_DEPLOYMENT} ${NRI_READY} ready"
else
    fail "nri-db collector" "${NRI_DB_DEPLOYMENT} not ready"
fi

NRI_POD="$(kubectl get pods -n "${NEWRELIC_NAMESPACE}" -l 'app.kubernetes.io/name=newrelic-nri-db,app.kubernetes.io/instance=sybase' --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [[ -n "${NRI_POD}" ]] && kubectl exec -n "${NEWRELIC_NAMESPACE}" "${NRI_POD}" -c nri-db -- sh -c 'test -s /app/nri-db/config/plugin.json' >/dev/null 2>&1; then
    pass "Collector config" "mounted in ${NRI_POD}"
else
    fail "Collector config" "pod or plugin config absent"
fi

###############################################################################
# Registration marker (written by register.sh only after it succeeds)
###############################################################################

if [[ -s "${STATE_FILE}" ]] && grep -q '"resource": *"newrelic:sybase"' "${STATE_FILE}"; then
    pass "Registration marker" "newrelic-sybase.json present"
else
    fail "Registration marker" "newrelic-sybase.json absent"
fi

###############################################################################
# Summary
###############################################################################

echo
echo "=================================================="
echo " VALIDATION SUMMARY"
echo "=================================================="
echo
echo "PASS : ${PASS_COUNT}"
echo "FAIL : ${FAIL_COUNT}"

if [[ "${FAIL_COUNT}" -ne 0 ]]; then
    echo
    echo "[ERROR] Sybase New Relic registration validation failed"
    exit 1
fi

echo
echo "[OK] Sybase New Relic registration validated"
echo
