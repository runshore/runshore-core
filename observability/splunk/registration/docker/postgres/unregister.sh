#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# POSTGRES -> SPLUNK DOCKER UNREGISTER
#
# Removes:
#   1. PostgreSQL Docker log collector
#   2. PostgreSQL Splunk OTel collector
#
# Persistent OTel state is deliberately retained so a subsequent registration
# reuses the existing monitoring credential and converges deterministically.
#
# Docker scope only.
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../.." && pwd)"

STATE_DIR="${ROOT_DIR}/shared/state/splunk/postgres"

LOG_COLLECTOR_CONTAINER="${LOG_COLLECTOR_CONTAINER:-postgres-splunk-collector}"
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-postgres-splunk-otel}"

###############################################################################
# Preconditions
###############################################################################

command -v docker >/dev/null 2>&1 || {
    echo "[ERROR] docker is unavailable."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[ERROR] Docker daemon is unavailable."
    exit 1
}

###############################################################################
# Header
###############################################################################

echo
echo "=================================================="
echo " UNREGISTER POSTGRES FROM SPLUNK"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[STEP 1] Remove PostgreSQL Docker log collector"

if docker ps -a --format '{{.Names}}' |
    grep -qx "${LOG_COLLECTOR_CONTAINER}"
then
    docker rm -f -v "${LOG_COLLECTOR_CONTAINER}" >/dev/null
    echo "[PASS] ${LOG_COLLECTOR_CONTAINER} removed"
else
    echo "[INFO] ${LOG_COLLECTOR_CONTAINER} already absent"
fi

###############################################################################
# STEP 2
###############################################################################

echo
echo "[STEP 2] Remove PostgreSQL OTel collector"

if docker ps -a --format '{{.Names}}' |
    grep -qx "${OTEL_COLLECTOR_CONTAINER}"
then
    docker rm -f -v "${OTEL_COLLECTOR_CONTAINER}" >/dev/null
    echo "[PASS] ${OTEL_COLLECTOR_CONTAINER} removed"
else
    echo "[INFO] ${OTEL_COLLECTOR_CONTAINER} already absent"
fi

###############################################################################
# STEP 3
###############################################################################

echo
echo "[STEP 3] Verify PostgreSQL runtime collectors are absent"

for container in \
    "${LOG_COLLECTOR_CONTAINER}" \
    "${OTEL_COLLECTOR_CONTAINER}"
do
    if docker ps -a --format '{{.Names}}' |
        grep -qx "${container}"
    then
        echo "[ERROR] Runtime collector still exists:"
        echo "        ${container}"
        exit 1
    fi
done

echo "[PASS] PostgreSQL Splunk runtime collectors removed."

###############################################################################
# STEP 4
###############################################################################

echo
echo "[STEP 4] Verify persistent PostgreSQL OTel state"

if [[ -d "${STATE_DIR}" ]]; then
    echo "[PASS] Persistent PostgreSQL Splunk state retained:"
    echo "       ${STATE_DIR}"
else
    echo "[INFO] No persistent PostgreSQL Splunk state exists."
fi

###############################################################################
# COMPLETE
###############################################################################

echo
echo "=================================================="
echo " POSTGRES SPLUNK UNREGISTER COMPLETE"
echo "=================================================="
echo
echo "Removed:"
echo "  ${LOG_COLLECTOR_CONTAINER}"
echo "  ${OTEL_COLLECTOR_CONTAINER}"
echo
echo "Persistent state retained:"
echo "  ${STATE_DIR}"
echo
