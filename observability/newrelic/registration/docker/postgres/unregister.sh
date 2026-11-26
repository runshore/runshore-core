#!/usr/bin/env bash

set -Eeuo pipefail

INT_CONTAINER="newrelic-postgres-integration"

echo
echo "=================================================="
echo " UNREGISTER NEW RELIC POSTGRESQL INTEGRATION"
echo "=================================================="
echo

if docker ps -a --format '{{.Names}}' | grep -q "^${INT_CONTAINER}$"
then
    docker rm -f -v "${INT_CONTAINER}" >/dev/null
    echo "[PASS] Integration container removed"
else
    echo "[INFO] Integration container already absent"
fi

if docker ps --format '{{.Names}}' | grep -q "^${INT_CONTAINER}$"
then
    echo "[ERROR] Integration container still running"
    exit 1
fi

echo "[PASS] Integration successfully unregistered"

echo
echo "=================================================="
echo " UNREGISTER COMPLETE"
echo "=================================================="
echo
