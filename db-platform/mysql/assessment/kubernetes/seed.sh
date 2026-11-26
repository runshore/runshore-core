#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Directories
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

###############################################################################
# Environment
###############################################################################

source "${SCRIPT_DIR}/assessment.env"

ASSESSMENT_DIR="${1:-${ROOT_DIR}/db-platform/common/assessments/${ASSESSMENT_NAME}}"
SEED_FILE="${ASSESSMENT_DIR}/mysql/seed.sql"

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " MYSQL PXC KUBERNETES — SEED ASSESSMENT"
echo "=================================================="

###############################################################################
# STEP 1 — Validate prerequisites
###############################################################################

echo
echo "[STEP 1] Validate prerequisites"

command -v kubectl >/dev/null 2>&1 || {
    echo "[ERROR] kubectl unavailable"
    exit 1
}

kubectl get --raw='/readyz' \
    --request-timeout=10s \
    >/dev/null

[[ -f "${SEED_FILE}" ]] || {
    echo "[ERROR] Assessment seed SQL not found:"
    echo "        ${SEED_FILE}"
    exit 1
}

kubectl get namespace "${MYSQL_NAMESPACE}" >/dev/null

kubectl get pxc \
    "${MYSQL_CLUSTER}" \
    -n "${MYSQL_NAMESPACE}" \
    >/dev/null

echo "[OK] Prerequisites available"
echo "[INFO] Assessment : ${ASSESSMENT_NAME}"
echo "[INFO] Database   : ${ASSESSMENT_DATABASE}"
echo "[INFO] Seed SQL   : ${SEED_FILE}"

###############################################################################
# STEP 2 — Validate PXC cluster health
###############################################################################

echo
echo "[STEP 2] Validate PXC cluster health"

PXC_STATE="$(
    kubectl get pxc \
        "${MYSQL_CLUSTER}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.state}' \
        2>/dev/null || true
)"

PXC_COMPONENT_STATUS="$(
    kubectl get pxc \
        "${MYSQL_CLUSTER}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.pxc.status}' \
        2>/dev/null || true
)"

PXC_READY="$(
    kubectl get pxc \
        "${MYSQL_CLUSTER}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.pxc.ready}' \
        2>/dev/null || true
)"

PXC_SIZE="$(
    kubectl get pxc \
        "${MYSQL_CLUSTER}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.pxc.size}' \
        2>/dev/null || true
)"

echo "[INFO] Cluster state : ${PXC_STATE:-unknown}"
echo "[INFO] PXC status    : ${PXC_COMPONENT_STATUS:-unknown}"
echo "[INFO] PXC ready     : ${PXC_READY:-0}/${PXC_SIZE:-0}"

if [[ "${PXC_STATE}" != "ready" ]]; then
    echo "[ERROR] PXC cluster state is not ready"
    exit 1
fi

if [[ "${PXC_COMPONENT_STATUS}" != "ready" ]]; then
    echo "[ERROR] PXC database component is not ready"
    exit 1
fi

if [[ -z "${PXC_READY}" || -z "${PXC_SIZE}" ]]; then
    echo "[ERROR] Unable to determine PXC member readiness"
    exit 1
fi

if [[ "${PXC_READY}" != "${PXC_SIZE}" ]]; then
    echo "[ERROR] Not all PXC members are ready"
    echo "[INFO] Ready: ${PXC_READY}/${PXC_SIZE}"
    exit 1
fi

echo "[OK] PXC operator reports healthy cluster"

###############################################################################
# STEP 3 — Discover and validate running PXC members
###############################################################################

echo
echo "[STEP 3] Validate PXC member pods"

PXC_PODS="$(
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l "app.kubernetes.io/component=pxc" \
        --field-selector=status.phase=Running \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.containerStatuses[0].ready}{"\n"}{end}'
)"

READY_PODS="$(
    printf '%s\n' "${PXC_PODS}" |
        awk '$2 == "true" {count++} END {print count+0}'
)"

echo "${PXC_PODS}"

if [[ "${READY_PODS}" != "${PXC_SIZE}" ]]; then
    echo "[ERROR] Kubernetes pod readiness does not match PXC size"
    echo "[INFO] Ready pods : ${READY_PODS}/${PXC_SIZE}"
    exit 1
fi

PXC_POD="$(
    printf '%s\n' "${PXC_PODS}" |
        awk '$2 == "true" {print $1; exit}'
)"

[[ -n "${PXC_POD}" ]] || {
    echo "[ERROR] Unable to select a ready PXC pod"
    exit 1
}

echo "[OK] All ${READY_PODS} PXC members ready"
echo "[INFO] Selected pod : ${PXC_POD}"

###############################################################################
# STEP 4 — Load PXC root credential
###############################################################################

echo
echo "[STEP 4] Load MySQL administrative credential"

MYSQL_PASSWORD="$(
    kubectl get secret \
        "${MYSQL_SECRET}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.data.root}' |
        base64 --decode
)"

[[ -n "${MYSQL_PASSWORD}" ]] || {
    echo "[ERROR] Unable to obtain PXC root password"
    exit 1
}

echo "[OK] PXC root credential loaded"

###############################################################################
# STEP 5 — Validate assessment database
###############################################################################

echo
echo "[STEP 5] Validate assessment database"

DATABASE_EXISTS="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${MYSQL_PASSWORD}" \
        mysql \
            -u"${MYSQL_USER}" \
            --protocol=socket \
            -Nse \
            "SELECT COUNT(*)
             FROM information_schema.schemata
             WHERE schema_name='${ASSESSMENT_DATABASE}';"
)"

DATABASE_EXISTS="$(printf '%s' "${DATABASE_EXISTS}" | tr -d '[:space:]')"

if [[ "${DATABASE_EXISTS}" != "1" ]]; then
    echo "[ERROR] Assessment database does not exist: ${ASSESSMENT_DATABASE}"
    echo "[INFO] Run schema.sh before seed.sh"
    exit 1
fi

echo "[OK] Assessment database exists"

###############################################################################
# STEP 6 — Validate customer_orders table
###############################################################################

echo
echo "[STEP 6] Validate customer_orders table"

TABLE_EXISTS="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${MYSQL_PASSWORD}" \
        mysql \
            -u"${MYSQL_USER}" \
            --protocol=socket \
            -Nse \
            "SELECT COUNT(*)
             FROM information_schema.tables
             WHERE table_schema='${ASSESSMENT_DATABASE}'
               AND table_name='customer_orders';"
)"

TABLE_EXISTS="$(printf '%s' "${TABLE_EXISTS}" | tr -d '[:space:]')"

if [[ "${TABLE_EXISTS}" != "1" ]]; then
    echo "[ERROR] customer_orders table does not exist"
    echo "[INFO] Run schema.sh before seed.sh"
    exit 1
fi

echo "[OK] customer_orders table exists"

###############################################################################
# STEP 7 — Apply canonical assessment seed
###############################################################################

echo
echo "[STEP 7] Apply canonical customer-order assessment seed"

kubectl exec \
    -i \
    -n "${MYSQL_NAMESPACE}" \
    "${PXC_POD}" -- \
    env MYSQL_PWD="${MYSQL_PASSWORD}" \
    mysql \
        -u"${MYSQL_USER}" \
        --protocol=socket \
        "${ASSESSMENT_DATABASE}" \
    < "${SEED_FILE}"

echo "[OK] Assessment seed applied"

###############################################################################
# STEP 8 — Validate baseline recovery set
###############################################################################

echo
echo "[STEP 8] Validate baseline orders"

VALIDATION_OUTPUT="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${MYSQL_PASSWORD}" \
        mysql \
            -u"${MYSQL_USER}" \
            --protocol=socket \
            -N \
            "${ASSESSMENT_DATABASE}" \
            -e "
SELECT order_id
FROM customer_orders
WHERE order_id IN (5001,5002,5003)
ORDER BY order_id;
"
)"

for ORDER_ID in 5001 5002 5003
do
    if printf '%s\n' "${VALIDATION_OUTPUT}" |
        awk '{print $1}' |
        grep -qx "${ORDER_ID}"
    then
        echo "[OK] Baseline order present: ${ORDER_ID}"
    else
        echo "[ERROR] Baseline order missing: ${ORDER_ID}"
        exit 1
    fi
done

###############################################################################
# STEP 9 — Validate PITR timeline boundary
###############################################################################

echo
echo "[STEP 9] Validate PITR timeline has not started"

TIMELINE_OUTPUT="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${MYSQL_PASSWORD}" \
        mysql \
            -u"${MYSQL_USER}" \
            --protocol=socket \
            -N \
            "${ASSESSMENT_DATABASE}" \
            -e "
SELECT order_id
FROM customer_orders
WHERE order_id IN (9999,10000)
ORDER BY order_id;
"
)"

if [[ -n "$(printf '%s' "${TIMELINE_OUTPUT}" | tr -d '[:space:]')" ]]; then
    echo "[ERROR] Assessment PITR timeline has already started"
    echo
    echo "Unexpected rows:"
    echo "${TIMELINE_OUTPUT}"
    exit 1
fi

echo "[OK] PITR marker absent     : 9999"
echo "[OK] Post-marker row absent : 10000"

###############################################################################
# STEP 10 — Show baseline state
###############################################################################

echo
echo "[STEP 10] Baseline customer-order state"

kubectl exec \
    -n "${MYSQL_NAMESPACE}" \
    "${PXC_POD}" -- \
    env MYSQL_PWD="${MYSQL_PASSWORD}" \
    mysql \
        -u"${MYSQL_USER}" \
        --protocol=socket \
        "${ASSESSMENT_DATABASE}" \
        -e "
SELECT *
FROM customer_orders
ORDER BY order_id;
"

unset MYSQL_PASSWORD

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " MYSQL PXC KUBERNETES SEED COMPLETE"
echo "=================================================="
echo
echo "Recovery contract:"
echo
echo "  5001  Present"
echo "  5002  Present"
echo "  5003  Present"
echo "  9999  Absent"
echo " 10000  Absent"
echo
