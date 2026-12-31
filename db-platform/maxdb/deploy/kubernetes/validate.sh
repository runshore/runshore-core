#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# SAP MaxDB Kubernetes Validation
#
# Read-only: validate changes nothing and never reads or prints a password.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
cd "${ROOT_DIR}"

LOG_DIR="${ROOT_DIR}/db-platform/maxdb/runtime/logs"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/validate_kubernetes_$(date '+%Y%m%d_%H%M%S').log"
exec > >(tee -a "${LOG_FILE}") 2>&1

# shellcheck source=db-platform/maxdb/common/maxdb_common.sh
source "${ROOT_DIR}/db-platform/maxdb/common/maxdb_common.sh"

FAILURES=0
pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*"; FAILURES=$((FAILURES + 1)); }

finish()
{
    echo
    echo "=================================================="
    if (( FAILURES == 0 )); then echo " SAP MAXDB VALIDATION PASSED"; else echo " SAP MAXDB VALIDATION FAILED (${FAILURES} problem(s))"; fi
    echo "=================================================="
    echo "Log: ${LOG_FILE}"
    (( FAILURES == 0 )) || exit 1
    exit 0
}

echo
echo "=================================================="
echo " SAP MAXDB KUBERNETES VALIDATION"
echo "=================================================="
echo

echo "[1/6] Kubernetes and namespace..."
kubectl cluster-info >/dev/null 2>&1 || { echo "[FAIL] Kubernetes API is unavailable (context ${KUBE_CONTEXT})."; exit 1; }
pass "Kubernetes available (context ${KUBE_CONTEXT})."
if ! kubectl get namespace "${NAMESPACE}" >/dev/null 2>&1; then
    fail "Namespace ${NAMESPACE} does not exist. Deploy MaxDB first."
    finish
fi
pass "Namespace ${NAMESPACE} exists."

echo
echo "[2/6] Credentials Secret..."
KEYS="$(kubectl get secret "${SECRET}" -n "${NAMESPACE}" -o go-template='{{range $k, $v := .data}}{{$k}}{{"\n"}}{{end}}' 2>/dev/null || true)"
for key in dbm-username dbm-password username password; do
    if grep -qxF "${key}" <<<"${KEYS}"; then pass "Secret key '${key}' is present (value not read)."; else fail "Secret key '${key}' is missing."; fi
done

echo
echo "[3/6] Deployment and pod..."
AVAILABLE="$(kubectl get deployment "${DEPLOYMENT}" -n "${NAMESPACE}" -o jsonpath='{.status.availableReplicas}' 2>/dev/null || true)"
if [[ "${AVAILABLE:-0}" == "1" ]]; then pass "Deployment ${DEPLOYMENT}: 1 available replica."; else fail "Deployment ${DEPLOYMENT} has no available replica."; fi

echo
echo "[4/6] Service and storage..."
ENDPOINT="$(kubectl get endpoints "${SERVICE}" -n "${NAMESPACE}" -o jsonpath='{.subsets[0].addresses[0].ip}' 2>/dev/null || true)"
if [[ -n "${ENDPOINT}" ]]; then pass "Service ${SERVICE} has an endpoint."; else fail "Service ${SERVICE} has no endpoint."; fi
for pvc in maxdb-data maxdb-backup; do
    PHASE="$(kubectl get pvc "${pvc}" -n "${NAMESPACE}" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
    if [[ "${PHASE}" == "Bound" ]]; then pass "PVC ${pvc}: Bound"; else fail "PVC ${pvc}: ${PHASE:-missing}"; fi
done

echo
echo "[5/6] Database state..."
POD="$(maxdb_pod)"
if [[ -z "${POD}" ]]; then
    fail "No running MaxDB pod."
    finish
fi
STATE="$(maxdb_dbm "${POD}" db_state -v 2>/dev/null || true)"
if grep -qw ONLINE <<<"${STATE}"; then
    pass "${DATABASE} is ONLINE."
    echo "${STATE}" | grep -i 'full' || true
else
    fail "${DATABASE} is not ONLINE."
fi

echo
echo "[6/6] SQL..."
if maxdb_sql "${POD}" "SELECT 1 FROM DUAL" >/dev/null 2>&1; then pass "SQL login works."; else fail "SQL login failed."; fi
if maxdb_sql "${POD}" "SELECT COUNT(*) FROM HOTEL.CUSTOMER" >/dev/null 2>&1; then
    pass "SAP tutorial schema HOTEL is loaded."
else
    fail "SAP tutorial table HOTEL.CUSTOMER cannot be read."
fi

finish
