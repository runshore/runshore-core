#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Customer Order PITR Marker Manager
#
# Common assessment contract:
#
#   Baseline orders     : 5001, 5002, 5003
#   PITR marker         : 9999
#   Post-PITR activity  : 10000
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

MODE="${1:-marker}"
ASSESSMENT_DIR="${2:-}"

MONGODB_CONTAINER="${MONGODB_CONTAINER:-mongodb-assessment}"
PBM_CONTAINER="${PBM_CONTAINER:-pbm-agent}"
ASSESSMENT_DB="${ASSESSMENT_DB:-customer_order_assessment}"
MONGODB_AUTH_DB="${MONGODB_AUTH_DB:-admin}"

MARKER_ORDER_ID=9999
POST_PITR_ORDER_ID=10000

ASSESSMENT_RUNTIME_DIR="${RUNTIME_DIR}/assessment"
MARKER_FILE="${ASSESSMENT_RUNTIME_DIR}/pitr.marker"

###############################################################################
# ERROR HANDLING
###############################################################################

on_error()
{
    local exit_code=$?
    local line_number="${1:-unknown}"

    echo
    echo "=================================================="
    echo " MONGODB PITR OPERATION FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Line      : ${line_number}"
    echo

    exit "${exit_code}"
}

trap 'on_error ${LINENO}' ERR

###############################################################################
# HELPERS
###############################################################################

require_running_container()
{
    local container="$1"

    docker ps --format '{{.Names}}' |
        grep -qx "${container}" || {
            echo "[FAIL] Required container not running: ${container}"
            exit 1
        }
}

mongodb_eval()
{
    local javascript="$1"

    docker exec "${MONGODB_CONTAINER}" \
        mongosh \
        -u "${MONGODB_USER}" \
        -p "${MONGODB_PASSWORD}" \
        --authenticationDatabase "${MONGODB_AUTH_DB}" \
        --quiet \
        --eval "${javascript}"
}

###############################################################################
# PREREQUISITES
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] Docker CLI is not installed."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[FAIL] Docker daemon is unavailable."
    exit 1
}

require_running_container "${MONGODB_CONTAINER}"
require_running_container "${PBM_CONTAINER}"

mkdir -p "${ASSESSMENT_RUNTIME_DIR}"

echo
echo "=================================================="
echo " MONGODB PITR MARKER MANAGER"
echo "=================================================="
echo

###############################################################################
# MODE
###############################################################################

case "${MODE}" in

marker)

    echo "[INFO] Enabling PBM point-in-time recovery..."

    docker exec "${PBM_CONTAINER}" \
        pbm config \
        --set pitr.enabled=true \
        >/dev/null

    echo "[INFO] Converging PITR marker order ${MARKER_ORDER_ID}..."

    mongodb_eval "
const assessment = db.getSiblingDB('${ASSESSMENT_DB}');

assessment.orders.deleteOne({
    order_id: ${MARKER_ORDER_ID}
});

assessment.orders.insertOne({
    order_id: ${MARKER_ORDER_ID},
    customer_id: ${MARKER_ORDER_ID},
    customer: 'PITR MARKER',
    product: 'MARKER',
    quantity: 1,
    price: 0,
    status: 'MARKER',
    region: 'SYSTEM',
    order_date: new Date()
});
" >/dev/null

    MARKER_COUNT="$(
        mongodb_eval "
const assessment = db.getSiblingDB('${ASSESSMENT_DB}');

print(
    assessment.orders.countDocuments({
        order_id: ${MARKER_ORDER_ID}
    })
);
"
    )"

    MARKER_COUNT="$(
        printf '%s\n' "${MARKER_COUNT}" |
            tr -d '\r' |
            grep -E '^[0-9]+$' |
            tail -1
    )"

    if [[ "${MARKER_COUNT}" != "1" ]]
    then
        echo "[FAIL] PITR marker ${MARKER_ORDER_ID} not verified."
        echo "[FAIL] Marker count: ${MARKER_COUNT:-unavailable}"
        exit 1
    fi

    MARKER_TIME="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

    printf '%s\n' "${MARKER_TIME}" > "${MARKER_FILE}"

    echo
    echo "=================================================="
    echo " PITR MARKER INSERTED"
    echo "=================================================="
    echo
    echo "Order       : ${MARKER_ORDER_ID}"
    echo "Marker Time : ${MARKER_TIME}"
    echo "Marker File : ${MARKER_FILE}"
    echo

    echo "=================================================="
    echo " VERIFY PITR MARKER"
    echo "=================================================="
    echo
    echo "${MARKER_ORDER_ID}"
    echo
    echo "Marker verified"
    ;;

post_pitr)

    echo "[INFO] Converging post-PITR activity order ${POST_PITR_ORDER_ID}..."

    mongodb_eval "
const assessment = db.getSiblingDB('${ASSESSMENT_DB}');

assessment.orders.deleteOne({
    order_id: ${POST_PITR_ORDER_ID}
});

assessment.orders.insertOne({
    order_id: ${POST_PITR_ORDER_ID},
    customer_id: 10001,
    customer: 'Subsequent Activity',
    product: 'Post-Marker Transaction',
    quantity: 2,
    price: 150,
    status: 'NEW',
    region: 'UK',
    order_date: new Date()
});
" >/dev/null

    POST_PITR_COUNT="$(
        mongodb_eval "
const assessment = db.getSiblingDB('${ASSESSMENT_DB}');

print(
    assessment.orders.countDocuments({
        order_id: ${POST_PITR_ORDER_ID}
    })
);
"
    )"

    POST_PITR_COUNT="$(
        printf '%s\n' "${POST_PITR_COUNT}" |
            tr -d '\r' |
            grep -E '^[0-9]+$' |
            tail -1
    )"

    if [[ "${POST_PITR_COUNT}" != "1" ]]
    then
        echo "[FAIL] Post-PITR order ${POST_PITR_ORDER_ID} not verified."
        echo "[FAIL] Order count: ${POST_PITR_COUNT:-unavailable}"
        exit 1
    fi

    echo
    echo "=================================================="
    echo " POST PITR ACTIVITY COMPLETE"
    echo "=================================================="
    ;;

*)

    echo "[FAIL] Unsupported PITR mode: ${MODE}"
    echo
    echo "Supported modes:"
    echo "  marker"
    echo "  post_pitr"
    exit 1
    ;;

esac

echo
echo "=================================================="
echo " PITR OPERATION COMPLETE"
echo "=================================================="
echo
