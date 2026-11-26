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

source "${ROOT_DIR}/shared/env/platform.env"
source "${ROOT_DIR}/shared/env/mysql.env"

ASSESSMENT_RUNTIME_ROOT="${RUNTIME_ROOT}/assessments/mysql/kubernetes"
ASSESSMENT_STATE_FILE="${ASSESSMENT_RUNTIME_ROOT}/assessment.env"

###############################################################################
# Helpers
###############################################################################

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

###############################################################################
# Banner
###############################################################################

echo
echo "=================================================="
echo " CREATE MYSQL PXC ASSESSMENT SCHEMA"
echo "=================================================="

###############################################################################
# STEP 1 — Load assessment state
###############################################################################

echo
echo "[STEP 1] Load assessment state"

[[ -f "${ASSESSMENT_STATE_FILE}" ]] ||
    fail "Assessment state unavailable. Run prepare_assessment.sh first."

# shellcheck disable=SC1090
source "${ASSESSMENT_STATE_FILE}"

: "${MYSQL_NAMESPACE:?MYSQL_NAMESPACE missing from assessment state}"
: "${PXC_NAME:?PXC_NAME missing from assessment state}"
: "${PXC_SECRET:?PXC_SECRET missing from assessment state}"
: "${MYSQL_ASSESSMENT_DATABASE:?MYSQL_ASSESSMENT_DATABASE missing from assessment state}"

echo "[OK] Assessment state loaded"
echo "[INFO] Cluster  : ${PXC_NAME}"
echo "[INFO] Database : ${MYSQL_ASSESSMENT_DATABASE}"

###############################################################################
# STEP 2 — Validate PXC availability
###############################################################################

echo
echo "[STEP 2] Validate PXC availability"

PXC_STATUS="$(
    kubectl get pxc \
        "${PXC_NAME}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.status.state}' \
        2>/dev/null || true
)"

[[ "${PXC_STATUS}" == "ready" ]] ||
    fail "PXC cluster is not ready. Current state: ${PXC_STATUS:-unknown}"

PXC_POD="$(
    kubectl get pods \
        -n "${MYSQL_NAMESPACE}" \
        -l app.kubernetes.io/component=pxc \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}' \
        2>/dev/null || true
)"

[[ -n "${PXC_POD}" ]] ||
    fail "No running PXC pod discovered"

echo "[OK] PXC cluster available"
echo "[INFO] Pod : ${PXC_POD}"

###############################################################################
# STEP 3 — Retrieve administrative credential
###############################################################################

echo
echo "[STEP 3] Retrieve PXC administrative credential"

ROOT_PASSWORD="$(
    kubectl get secret \
        "${PXC_SECRET}" \
        -n "${MYSQL_NAMESPACE}" \
        -o jsonpath='{.data.root}' |
    base64 --decode
)"

[[ -n "${ROOT_PASSWORD}" ]] ||
    fail "Unable to retrieve PXC root credential"

echo "[OK] Administrative credential available"

###############################################################################
# STEP 4 — Converge assessment schema
###############################################################################

echo
echo "[STEP 4] Converge assessment schema"

kubectl exec \
    -i \
    -n "${MYSQL_NAMESPACE}" \
    "${PXC_POD}" -- \
    env MYSQL_PWD="${ROOT_PASSWORD}" \
    mysql \
        -uroot \
        --protocol=socket \
        --batch <<SQL
CREATE DATABASE IF NOT EXISTS \`${MYSQL_ASSESSMENT_DATABASE}\`;

DROP TABLE IF EXISTS \`${MYSQL_ASSESSMENT_DATABASE}\`.\`customer_orders\`;

CREATE TABLE \`${MYSQL_ASSESSMENT_DATABASE}\`.\`customer_orders\` (
    order_id BIGINT NOT NULL,
    customer_name VARCHAR(100) NOT NULL,
    order_total DECIMAL(10,2) NOT NULL,
    created_at TIMESTAMP(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    PRIMARY KEY (order_id)
) ENGINE=InnoDB;
SQL

echo "[OK] Assessment schema converged"

###############################################################################
# STEP 5 — Validate database
###############################################################################

echo
echo "[STEP 5] Validate assessment database"

DATABASE_EXISTS="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${ROOT_PASSWORD}" \
        mysql \
            -uroot \
            --protocol=socket \
            -Nse \
            "SELECT SCHEMA_NAME
             FROM information_schema.SCHEMATA
             WHERE SCHEMA_NAME='${MYSQL_ASSESSMENT_DATABASE}';"
)"

[[ "${DATABASE_EXISTS}" == "${MYSQL_ASSESSMENT_DATABASE}" ]] ||
    fail "Assessment database validation failed"

echo "[OK] Database exists: ${MYSQL_ASSESSMENT_DATABASE}"

###############################################################################
# STEP 6 — Validate table
###############################################################################

echo
echo "[STEP 6] Validate customer_orders table"

TABLE_EXISTS="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${ROOT_PASSWORD}" \
        mysql \
            -uroot \
            --protocol=socket \
            -Nse \
            "SELECT TABLE_NAME
             FROM information_schema.TABLES
             WHERE TABLE_SCHEMA='${MYSQL_ASSESSMENT_DATABASE}'
               AND TABLE_NAME='customer_orders';"
)"

[[ "${TABLE_EXISTS}" == "customer_orders" ]] ||
    fail "customer_orders table validation failed"

echo "[OK] Table exists: customer_orders"

###############################################################################
# STEP 7 — Validate storage engine
###############################################################################

echo
echo "[STEP 7] Validate storage engine"

STORAGE_ENGINE="$(
    kubectl exec \
        -n "${MYSQL_NAMESPACE}" \
        "${PXC_POD}" -- \
        env MYSQL_PWD="${ROOT_PASSWORD}" \
        mysql \
            -uroot \
            --protocol=socket \
            -Nse \
            "SELECT ENGINE
             FROM information_schema.TABLES
             WHERE TABLE_SCHEMA='${MYSQL_ASSESSMENT_DATABASE}'
               AND TABLE_NAME='customer_orders';"
)"

[[ "${STORAGE_ENGINE}" == "InnoDB" ]] ||
    fail "Expected InnoDB storage engine, found: ${STORAGE_ENGINE:-unknown}"

echo "[OK] Storage engine: ${STORAGE_ENGINE}"

###############################################################################
# STEP 8 — Show schema
###############################################################################

echo
echo "[STEP 8] Show assessment schema"

kubectl exec \
    -n "${MYSQL_NAMESPACE}" \
    "${PXC_POD}" -- \
    env MYSQL_PWD="${ROOT_PASSWORD}" \
    mysql \
        -uroot \
        --protocol=socket \
        -e "SHOW CREATE TABLE \`${MYSQL_ASSESSMENT_DATABASE}\`.\`customer_orders\`\G"

unset ROOT_PASSWORD

###############################################################################
# Complete
###############################################################################

echo
echo "=================================================="
echo " MYSQL PXC ASSESSMENT SCHEMA READY"
echo "=================================================="
echo
echo "Database : ${MYSQL_ASSESSMENT_DATABASE}"
echo "Table    : customer_orders"
echo "Engine   : ${STORAGE_ENGINE}"
echo
