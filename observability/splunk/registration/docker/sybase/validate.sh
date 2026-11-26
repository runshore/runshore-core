#!/usr/bin/env bash

set -Eeuo pipefail

SYBASE_CONTAINER="sybase-assessment"
COLLECTOR_CONTAINER="sybase-splunk-collector"
SPLUNK_CONTAINER="splunk-assessment"

echo
echo "=================================================="
echo " VALIDATE SYBASE -> SPLUNK DOCKER REGISTRATION"
echo "=================================================="
echo

echo "[STEP 1] Sybase"

docker ps --format '{{.Names}}' |
    grep -q "^${SYBASE_CONTAINER}$"

echo "[PASS] Sybase container running"

echo
echo "[STEP 2] Splunk"

docker ps --format '{{.Names}}' |
    grep -q "^${SPLUNK_CONTAINER}$"

echo "[PASS] Splunk container running"

echo
echo "[STEP 3] Sybase collector"

docker ps --format '{{.Names}}' |
    grep -q "^${COLLECTOR_CONTAINER}$"

echo "[PASS] ${COLLECTOR_CONTAINER} running"

echo
echo "[STEP 4] Docker socket"

docker inspect "${COLLECTOR_CONTAINER}" \
    --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}' |
    grep -q '/var/run/docker.sock'

echo "[PASS] Docker socket mounted"

echo
echo "[STEP 5] Collector logs"

docker logs "${COLLECTOR_CONTAINER}" 2>&1 |
    grep -q 'Following Docker logs'

echo "[PASS] Collector is attached to Sybase log stream"

echo
echo "=================================================="
echo " VALIDATION PASSED"
echo "=================================================="
echo
