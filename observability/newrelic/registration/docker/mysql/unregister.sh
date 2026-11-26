#!/usr/bin/env bash

set -Eeuo pipefail

INT_CONTAINER="newrelic-mysql-integration"

echo
echo "=================================================="
echo " UNREGISTER NEW RELIC MYSQL INTEGRATION"
echo "=================================================="
echo

docker rm -f -v "${INT_CONTAINER}" >/dev/null 2>&1 || true

if docker ps -a --format '{{.Names}}' \
    | grep -q "^${INT_CONTAINER}$"
then
    echo "[ERROR] Integration container still present"
    exit 1
fi

echo "[PASS] Integration container removed"

echo
echo "=================================================="
echo " UNREGISTER COMPLETE"
echo "=================================================="
echo
