#!/usr/bin/env bash

set -Eeuo pipefail

INT_CONTAINER="newrelic-mongodb-exporter"

echo
echo "=================================================="
echo " UNREGISTER NEW RELIC MONGODB INTEGRATION"
echo "=================================================="
echo

docker rm -f -v "${INT_CONTAINER}" >/dev/null 2>&1 || true

docker ps -a --format '{{.Names}}' \
| grep -q "^${INT_CONTAINER}$" \
&& exit 1

echo "[PASS] integration container removed"

echo
echo "=================================================="
echo " UNREGISTER COMPLETE"
echo "=================================================="
echo
