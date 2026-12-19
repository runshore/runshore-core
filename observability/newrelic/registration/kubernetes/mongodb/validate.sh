#!/usr/bin/env bash
#
# Read-only validation of the New Relic MongoDB registration (kubernetes).
# Called by the RunShore UI: VALIDATE (registration.go). Changes nothing.
# Checks the resources mongodb/register.sh creates and leaves in place.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
STATE_DIR="${ROOT_DIR}/runtime/state/newrelic-registration"
MONGODB_EXPORTER_NAME="${MONGODB_EXPORTER_NAME:-mongodb-newrelic-exporter}"
MONGODB_EXPORTER_PORT="${MONGODB_EXPORTER_PORT:-9216}"
STATE_FILE="${STATE_DIR}/mongodb-kubernetes.json"

echo
echo "=================================================="
echo " VALIDATE MONGODB NEW RELIC REGISTRATION"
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
# PSMDB cluster (discovered the same way register.sh does)
###############################################################################

MONGODB_NAMESPACE="$(kubectl get psmdb -A -o jsonpath='{.items[0].metadata.namespace}' 2>/dev/null || true)"
MONGODB_CLUSTER="$(kubectl get psmdb -A -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [[ -n "${MONGODB_NAMESPACE}" && -n "${MONGODB_CLUSTER}" ]]; then
    PSMDB_STATE="$(kubectl get psmdb "${MONGODB_CLUSTER}" -n "${MONGODB_NAMESPACE}" -o jsonpath='{.status.state}' 2>/dev/null || true)"
    if [[ "${PSMDB_STATE}" == "ready" ]]; then
        pass "PSMDB cluster" "${MONGODB_NAMESPACE}/${MONGODB_CLUSTER} ready"
    else
        fail "PSMDB cluster" "${MONGODB_NAMESPACE}/${MONGODB_CLUSTER} state '${PSMDB_STATE:-unknown}'"
    fi
else
    fail "PSMDB cluster" "not discovered"
    MONGODB_NAMESPACE="${MONGODB_NAMESPACE:-mongodb}"
fi

###############################################################################
# Exporter
###############################################################################

EXP_READY="$(kubectl get deployment "${MONGODB_EXPORTER_NAME}" -n "${MONGODB_NAMESPACE}" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
if [[ -n "${EXP_READY}" && "${EXP_READY}" -ge 1 ]]; then
    pass "MongoDB exporter" "${MONGODB_EXPORTER_NAME} ${EXP_READY} ready"
else
    fail "MongoDB exporter" "${MONGODB_EXPORTER_NAME} not ready"
fi

SCRAPE_LABEL="$(kubectl get service "${MONGODB_EXPORTER_NAME}" -n "${MONGODB_NAMESPACE}" -o jsonpath='{.metadata.labels.newrelic\.com/scrape}' 2>/dev/null || true)"
if [[ "${SCRAPE_LABEL}" == "true" ]]; then
    pass "Exporter service" "labelled newrelic.com/scrape=true"
else
    fail "Exporter service" "absent or not labelled for scraping"
fi

# mongodb_up 1 through a short port-forward. The response is large, so it goes
# to a file, not a variable piped into grep -q (pipefail false failures).
METRICS_FILE="$(mktemp)"
PF_PID=""
cleanup() {
    [[ -n "${PF_PID}" ]] && kill "${PF_PID}" 2>/dev/null || true
    rm -f "${METRICS_FILE}"
}
trap cleanup EXIT

EXP_POD="$(kubectl get pods -n "${MONGODB_NAMESPACE}" -l "app.kubernetes.io/name=${MONGODB_EXPORTER_NAME}" --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [[ -n "${EXP_POD}" ]]; then
    PF_PORT=$((19900 + RANDOM % 90))
    kubectl port-forward -n "${MONGODB_NAMESPACE}" "pod/${EXP_POD}" "${PF_PORT}:${MONGODB_EXPORTER_PORT}" >/dev/null 2>&1 &
    PF_PID=$!
    for _w in 1 2 3 4 5 6 7 8 9 10; do
        curl -s -o /dev/null --max-time 1 "http://127.0.0.1:${PF_PORT}/" 2>/dev/null && break
        sleep 0.5
    done
    curl -s --max-time 60 "http://127.0.0.1:${PF_PORT}/metrics" > "${METRICS_FILE}" 2>/dev/null || true
    kill "${PF_PID}" 2>/dev/null || true
    wait "${PF_PID}" 2>/dev/null || true
    PF_PID=""
fi
if grep -Eq '^mongodb_up(\{[^}]*\})?[[:space:]]+1(\.0+)?$' "${METRICS_FILE}"; then
    pass "Exporter to MongoDB" "mongodb_up 1"
else
    fail "Exporter to MongoDB" "no mongodb_up 1"
fi
if grep -q '^mongodb_ss_' "${METRICS_FILE}"; then
    pass "Activity metrics" "mongodb_ss_* present"
else
    fail "Activity metrics" "mongodb_ss_* absent"
fi

###############################################################################
# nri-prometheus (the New Relic scraper)
###############################################################################

PROM_READY="$(kubectl get pods -n "${NEWRELIC_NAMESPACE}" -l app.kubernetes.io/name=nri-prometheus -o jsonpath='{.items[0].status.containerStatuses[0].ready}' 2>/dev/null || true)"
if [[ "${PROM_READY}" == "true" ]]; then
    pass "nri-prometheus" "ready"
else
    fail "nri-prometheus" "absent or not ready"
fi

###############################################################################
# Registration marker (written by register.sh only after the scrape proof)
###############################################################################

if [[ -s "${STATE_FILE}" ]]; then
    pass "Registration marker" "mongodb-kubernetes.json present"
else
    fail "Registration marker" "mongodb-kubernetes.json absent"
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
    echo "[ERROR] MongoDB New Relic registration validation failed"
    exit 1
fi

echo
echo "[OK] MongoDB New Relic registration validated"
echo
