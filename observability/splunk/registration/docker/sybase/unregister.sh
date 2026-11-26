#!/usr/bin/env bash

set -Eeuo pipefail

COLLECTOR_CONTAINER="sybase-splunk-collector"

echo
echo "=================================================="
echo " UNREGISTER SYBASE LOGS FROM SPLUNK"
echo "=================================================="
echo

echo "[STEP 1] Remove Sybase-specific collector"

if docker ps -a --format '{{.Names}}' |
    grep -q "^${COLLECTOR_CONTAINER}$"
then
    docker rm -f -v "${COLLECTOR_CONTAINER}" >/dev/null
    echo "[PASS] ${COLLECTOR_CONTAINER} removed"
else
    echo "[INFO] ${COLLECTOR_CONTAINER} already absent"
fi

echo
echo "[STEP 2] Verify registration resource is absent"

if docker ps -a --format '{{.Names}}' |
    grep -q "^${COLLECTOR_CONTAINER}$"
then
    echo "[ERROR] ${COLLECTOR_CONTAINER} still exists"
    exit 1
fi

echo "[PASS] Sybase Splunk registration removed"

echo
echo "=================================================="
echo " SYBASE SPLUNK UNREGISTER COMPLETE"
echo "=================================================="
echo
