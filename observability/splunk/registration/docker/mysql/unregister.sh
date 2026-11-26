#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MYSQL -> SPLUNK DOCKER UNREGISTRATION
#
# Removes all runtime resources created by the MySQL Splunk registration:
#
#   - mysql-splunk-collector
#   - mysql-splunk-otel
#
# Persistent registration state is intentionally retained so that a later
# register operation can converge deterministically using the same monitoring
# credential.
###############################################################################

LOG_COLLECTOR_CONTAINER="${LOG_COLLECTOR_CONTAINER:-mysql-splunk-collector}"
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-mysql-splunk-otel}"

echo
echo "=================================================="
echo " UNREGISTER MYSQL FROM SPLUNK"
echo "=================================================="
echo

###############################################################################
# STEP 1
###############################################################################

echo "[STEP 1] Remove MySQL Docker log collector"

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
echo "[STEP 2] Remove MySQL OTel collector"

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
echo "[STEP 3] Verify MySQL Splunk registration resources are absent"

if docker ps -a --format '{{.Names}}' |
    grep -Eq "^(${LOG_COLLECTOR_CONTAINER}|${OTEL_COLLECTOR_CONTAINER})$"
then
    echo "[ERROR] One or more MySQL Splunk registration resources still exist."
    docker ps -a \
        --filter "name=${LOG_COLLECTOR_CONTAINER}" \
        --filter "name=${OTEL_COLLECTOR_CONTAINER}" \
        --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'
    exit 1
fi

echo "[PASS] MySQL Splunk runtime registration resources removed."

###############################################################################
# STEP 4
#
# Persistent state is deliberately retained:
#
#   shared/state/splunk/mysql/
#
# This preserves the OTel monitoring credential and allows the next register
# operation to converge using the same credential.
###############################################################################

echo
echo "[STEP 4] Verify persistent MySQL Splunk state"

echo "[INFO] Persistent MySQL Splunk state retained."
echo "[INFO] State directory:"
echo "       shared/state/splunk/mysql"

echo
echo "=================================================="
echo " MYSQL SPLUNK UNREGISTER COMPLETE"
echo "=================================================="
echo
