#!/usr/bin/env bash

set -euo pipefail

PID_FILE="/tmp/mysql_workload.pid"
WORKLOAD_CONTAINER="${WORKLOAD_CONTAINER:-mysql-sysbench-workload}"

container_exists()
{
    docker ps -a --format '{{.Names}}' | grep -qx "${WORKLOAD_CONTAINER}"
}

# 1. Stop the host-side workload driver and its children first,
#    so nothing keeps using or recreating the container.
if [[ -f "${PID_FILE}" ]]; then
    PID="$(cat "${PID_FILE}")"
    if kill -0 "${PID}" 2>/dev/null; then
        pkill -TERM -P "${PID}" 2>/dev/null || true
        kill -TERM "${PID}" 2>/dev/null || true
        sleep 1
        pkill -KILL -P "${PID}" 2>/dev/null || true
        kill -KILL "${PID}" 2>/dev/null || true
    fi
    rm -f "${PID_FILE}"
fi

# 2. Remove the container, retrying briefly; an absent container is success.
for attempt in 1 2 3 4 5; do
    container_exists || break
    docker rm -f -v "${WORKLOAD_CONTAINER}" >/dev/null 2>&1 || true
    sleep 1
done

# 3. Verify.
if container_exists; then
    echo "[ERROR] ${WORKLOAD_CONTAINER} could not be removed:"
    docker ps -a --filter "name=^${WORKLOAD_CONTAINER}$" --format '{{.Names}}\t{{.Status}}'
    docker rm -f -v "${WORKLOAD_CONTAINER}" 2>&1 | tail -1
    echo "STATUS: ERROR"
    exit 1
fi

echo "[PASS] ${WORKLOAD_CONTAINER} removed"
echo "STATUS: IDLE"
