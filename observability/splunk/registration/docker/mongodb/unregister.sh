#!/usr/bin/env bash

set -Eeuo pipefail

# Must match register.sh (OTEL_COLLECTOR_CONTAINER) and destroy.sh's pre-flight list.
OTEL_COLLECTOR_CONTAINER="${OTEL_COLLECTOR_CONTAINER:-mongodb-splunk-otel}"
# Legacy log collector name from before the OTel migration; still removed for older installs.
LEGACY_COLLECTOR_CONTAINER="mongodb-splunk-collector"

COLLECTORS=("${OTEL_COLLECTOR_CONTAINER}" "${LEGACY_COLLECTOR_CONTAINER}")

container_exists()
{
    docker ps -a --format '{{.Names}}' | grep -qx "$1"
}

echo
echo "=================================================="
echo " UNREGISTER MONGODB FROM SPLUNK"
echo "=================================================="
echo

echo "[STEP 1] Remove MongoDB Splunk collectors"

for c in "${COLLECTORS[@]}"
do
    if container_exists "${c}"
    then
        docker rm -f -v "${c}" >/dev/null
        echo "[PASS] ${c} removed"
    else
        echo "[INFO] ${c} already absent"
    fi
done

echo
echo "[STEP 2] Verify registration resources are absent"

for c in "${COLLECTORS[@]}"
do
    if container_exists "${c}"
    then
        echo "[ERROR] ${c} still exists"
        exit 1
    fi
done

echo "[PASS] MongoDB Splunk registration removed"

echo
echo "=================================================="
echo " MONGODB SPLUNK UNREGISTER COMPLETE"
echo "=================================================="
echo
