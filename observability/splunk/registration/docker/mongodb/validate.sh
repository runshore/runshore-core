#!/usr/bin/env bash

set -Eeuo pipefail

MONGODB_CONTAINER="mongodb-assessment"
COLLECTOR_CONTAINER="mongodb-splunk-collector"
SPLUNK_CONTAINER="splunk-assessment"

echo
echo "=================================================="
echo " VALIDATE MONGODB -> SPLUNK DOCKER REGISTRATION"
echo "=================================================="
echo

echo "[STEP 1] MongoDB"

docker ps --format '{{.Names}}' |
    grep -q "^${MONGODB_CONTAINER}$"

echo "[PASS] MongoDB container running"

echo
echo "[STEP 2] Splunk"

docker ps --format '{{.Names}}' |
    grep -q "^${SPLUNK_CONTAINER}$"

echo "[PASS] Splunk container running"

echo
echo "[STEP 3] MongoDB collector"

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

echo "[PASS] Collector is attached to MongoDB log stream"

echo
echo "=================================================="
echo " VALIDATION PASSED"
echo "=================================================="
echo
