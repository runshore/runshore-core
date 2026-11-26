#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

source "${ROOT_DIR}/shared/env/platform.env"

NEWRELIC_NAMESPACE="${NEWRELIC_NAMESPACE:-newrelic}"
POSTGRES_NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"

NR_CONFIGMAP="${NR_CONFIGMAP:-newrelic-bundle-nrk8s-integrations-cfg}"
NR_DAEMONSET="${NR_DAEMONSET:-newrelic-bundle-nrk8s-kubelet}"

POSTGRES_MONITOR_SECRET="${POSTGRES_MONITOR_SECRET:-postgres-monitoring}"
NEWRELIC_POSTGRES_SECRET="${NEWRELIC_POSTGRES_SECRET:-newrelic-postgres-secret}"

echo
echo "=================================================="
echo " VALIDATE POSTGRESQL NEW RELIC REGISTRATION"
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

if kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null 2>&1
then
    pass "Kubernetes API" "reachable"
else
    fail "Kubernetes API" "unreachable"
fi

###############################################################################
# CNPG cluster
###############################################################################

CLUSTER_NAME="$(
    kubectl get cluster.postgresql.cnpg.io \
        -n "${POSTGRES_NAMESPACE}" \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

if [[ -n "${CLUSTER_NAME}" ]]; then
    pass "CNPG cluster" "${CLUSTER_NAME}"
else
    fail "CNPG cluster" "not discovered"
fi

###############################################################################
# Database monitoring secret
###############################################################################

if kubectl get secret \
    "${POSTGRES_MONITOR_SECRET}" \
    -n "${POSTGRES_NAMESPACE}" \
    >/dev/null 2>&1
then
    pass "Monitoring credentials" "${POSTGRES_NAMESPACE}/${POSTGRES_MONITOR_SECRET}"
else
    fail "Monitoring credentials" "secret absent"
fi

###############################################################################
# New Relic telemetry secret
###############################################################################

if kubectl get secret \
    "${NEWRELIC_POSTGRES_SECRET}" \
    -n "${NEWRELIC_NAMESPACE}" \
    >/dev/null 2>&1
then
    pass "New Relic secret" "${NEWRELIC_NAMESPACE}/${NEWRELIC_POSTGRES_SECRET}"
else
    fail "New Relic secret" "secret absent"
fi

###############################################################################
# ConfigMap
###############################################################################

POSTGRES_CONFIG="$(
    kubectl get configmap \
        "${NR_CONFIGMAP}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.data.postgres-config\.yml}' \
        2>/dev/null || true
)"

if [[ -n "${POSTGRES_CONFIG}" ]]; then
    pass "Integration config" "postgres-config.yml present"
else
    fail "Integration config" "postgres-config.yml absent"
fi

if grep -q 'name: nri-postgresql' <<< "${POSTGRES_CONFIG}"; then
    pass "Integration type" "nri-postgresql"
else
    fail "Integration type" "nri-postgresql absent"
fi

if [[ -n "${CLUSTER_NAME}" ]] &&
   grep -q "${CLUSTER_NAME}-rw" <<< "${POSTGRES_CONFIG}"
then
    pass "PostgreSQL endpoint" "${CLUSTER_NAME}-rw"
else
    fail "PostgreSQL endpoint" "RW service absent from config"
fi

###############################################################################
# New Relic DaemonSet
###############################################################################

DESIRED="$(
    kubectl get daemonset \
        "${NR_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.status.desiredNumberScheduled}' \
        2>/dev/null || echo 0
)"

READY="$(
    kubectl get daemonset \
        "${NR_DAEMONSET}" \
        -n "${NEWRELIC_NAMESPACE}" \
        -o jsonpath='{.status.numberReady}' \
        2>/dev/null || echo 0
)"

if [[ "${DESIRED}" != "0" && "${READY}" == "${DESIRED}" ]]; then
    pass "New Relic agents" "${READY}/${DESIRED} ready"
else
    fail "New Relic agents" "${READY}/${DESIRED} ready"
fi

###############################################################################
# Monitoring login
###############################################################################

if [[ -n "${CLUSTER_NAME}" ]] &&
   kubectl get secret "${POSTGRES_MONITOR_SECRET}" \
       -n "${POSTGRES_NAMESPACE}" >/dev/null 2>&1
then

    PG_USER="$(
        kubectl get secret "${POSTGRES_MONITOR_SECRET}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{.data.username}' |
        base64 --decode
    )"

    PG_PASSWORD="$(
        kubectl get secret "${POSTGRES_MONITOR_SECRET}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{.data.password}' |
        base64 --decode
    )"

    PG_DATABASE="$(
        kubectl get secret "${POSTGRES_MONITOR_SECRET}" \
            -n "${POSTGRES_NAMESPACE}" \
            -o jsonpath='{.data.database}' |
        base64 --decode
    )"

    PG_POD="$(
        kubectl get pods \
            -n "${POSTGRES_NAMESPACE}" \
            -l "cnpg.io/cluster=${CLUSTER_NAME}" \
            --field-selector=status.phase=Running \
            -o jsonpath='{.items[0].metadata.name}' \
            2>/dev/null || true
    )"

    if [[ -n "${PG_POD}" ]] &&
       kubectl exec \
           -n "${POSTGRES_NAMESPACE}" \
           "${PG_POD}" \
           -- env PGPASSWORD="${PG_PASSWORD}" \
           psql \
               -h "${CLUSTER_NAME}-rw" \
               -U "${PG_USER}" \
               -d "${PG_DATABASE}" \
               -Atqc 'SELECT 1;' \
           2>/dev/null |
       grep -qx '1'
    then
        pass "Monitoring login" "${PG_USER}@${PG_DATABASE}"
    else
        fail "Monitoring login" "connection failed"
    fi
else
    fail "Monitoring login" "prerequisites unavailable"
fi

echo
echo "=================================================="
echo " VALIDATION SUMMARY"
echo "=================================================="
echo
echo "PASS : ${PASS_COUNT}"
echo "FAIL : ${FAIL_COUNT}"

if [[ "${FAIL_COUNT}" -ne 0 ]]; then
    echo
    echo "[ERROR] PostgreSQL New Relic registration validation failed"
    exit 1
fi

echo
echo "[OK] PostgreSQL New Relic registration validated"
echo
