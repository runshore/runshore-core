#!/usr/bin/env bash

set -euo pipefail

DB_NAME="assessmentdb"
DB_USER="root"
DB_PASSWORD="${MYSQL_ROOT_PASSWORD:-mysql}"
CONTAINER_NAME="mysql-assessment"
WORKLOAD_CONTAINER="mysql-sysbench-workload"
PID_FILE="/tmp/mysql_workload.pid"
LOG_FILE="/tmp/mysql_workload.log"

# MariaDB Connector/C (used by Alpine's sysbench 1.0.20-r5, linked against
# libmariadb.so.3) requires this to accept MySQL 8.x's self-signed cert
# without treating it as a verification failure. Every docker exec that
# runs sysbench against mysql-assessment must carry this env var.
TLS_ENV="MARIADB_TLS_DISABLE_PEER_VERIFICATION=1"

if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
    echo "STATUS: IDLE"
    exit 1
fi

if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        echo "STATUS: RUNNING"
        exit 0
    fi
    rm -f "$PID_FILE"
fi

# CONFIRMED via direct testing: mysql:8.4's Oracle Linux 9 base has no
# EPEL configured, and sysbench is not present in any of its default repos
# under any package manager (dnf/microdnf/yum all fail identically with
# "No package matches 'sysbench'"). This is not a transient/network issue
# -- the package genuinely isn't available inside that image, so no amount
# of retrying or package-manager detection fixes it.
#
# Fix: run sysbench from a separate, persistent sidecar container on the
# same Docker network instead of installing it inside mysql-assessment.
# Alpine's main repo does carry sysbench, so a small dedicated container
# sidesteps the missing-EPEL problem entirely. The sidecar is created once
# and reused across invocations rather than rebuilt on every workload run.
ensure_workload_container() {
    if docker ps --format '{{.Names}}' | grep -q "^${WORKLOAD_CONTAINER}$"; then
        return 0
    fi

    docker rm -f -v "${WORKLOAD_CONTAINER}" >/dev/null 2>&1 || true

    INSTALL_OUTPUT="$(
        docker run -d \
            --name "${WORKLOAD_CONTAINER}" \
            --network assessment-net \
            alpine:latest \
            sh -c "apk add --no-cache sysbench >/dev/null 2>&1 && sleep infinity" \
        2>&1
    )" && INSTALL_STATUS=0 || INSTALL_STATUS=$?

    if [ "${INSTALL_STATUS}" -ne 0 ]; then
        echo "${INSTALL_OUTPUT}" >> "$LOG_FILE"
        return 1
    fi

    # Give the container a moment to finish apk add before anything tries
    # to exec sysbench inside it.
    for _ in $(seq 1 10); do
        if docker exec "${WORKLOAD_CONTAINER}" sh -c 'command -v sysbench >/dev/null 2>&1'; then
            return 0
        fi
        sleep 1
    done

    echo "[ERROR] sysbench did not become available inside ${WORKLOAD_CONTAINER} in time." >> "$LOG_FILE"
    return 1
}

if ! ensure_workload_container; then
    echo "STATUS: ERROR (sysbench install failed, see $LOG_FILE)"
    exit 1
fi

# Deterministic convergence: sysbench's prepare issues CREATE TABLE and
# fails with error 1050 if sbtest1..sbtest4 already exist from a prior
# run. cleanup drops them first (sysbench's cleanup uses DROP TABLE IF
# EXISTS internally, so it's safe to run even on a container that has
# never been prepared before). Neither step is masked with `|| true` --
# a genuine failure here means the dataset is in an unknown state, and
# reporting RUNNING or starting the background workload against that
# would be worse than failing loudly now.
echo "[INFO] Running sysbench cleanup (dropping sbtest1..sbtest4 if present)..." >> "$LOG_FILE"
CLEANUP_OUTPUT="$(
    docker exec \
        -e "${TLS_ENV}" \
        "${WORKLOAD_CONTAINER}" \
        sysbench oltp_read_write \
        --db-driver=mysql \
        --mysql-host="${CONTAINER_NAME}" \
        --mysql-port=3306 \
        --mysql-user="${DB_USER}" \
        --mysql-password="${DB_PASSWORD}" \
        --mysql-db="${DB_NAME}" \
        --mysql-ssl=off \
        --tables=4 --table-size=10000 \
        cleanup 2>&1
)" && CLEANUP_STATUS=0 || CLEANUP_STATUS=$?

echo "${CLEANUP_OUTPUT}" >> "$LOG_FILE"

if [ "${CLEANUP_STATUS}" -ne 0 ]; then
    echo "[ERROR] sysbench cleanup failed (exit ${CLEANUP_STATUS}). See $LOG_FILE." >> "$LOG_FILE"
    echo "STATUS: ERROR (sysbench cleanup failed, see $LOG_FILE)"
    exit 1
fi

echo "[INFO] Running sysbench prepare (creating and populating sbtest1..sbtest4)..." >> "$LOG_FILE"
PREPARE_OUTPUT="$(
    docker exec \
        -e "${TLS_ENV}" \
        "${WORKLOAD_CONTAINER}" \
        sysbench oltp_read_write \
        --db-driver=mysql \
        --mysql-host="${CONTAINER_NAME}" \
        --mysql-port=3306 \
        --mysql-user="${DB_USER}" \
        --mysql-password="${DB_PASSWORD}" \
        --mysql-db="${DB_NAME}" \
        --mysql-ssl=off \
        --tables=4 --table-size=10000 \
        prepare 2>&1
)" && PREPARE_STATUS=0 || PREPARE_STATUS=$?

echo "${PREPARE_OUTPUT}" >> "$LOG_FILE"

if [ "${PREPARE_STATUS}" -ne 0 ]; then
    echo "[ERROR] sysbench prepare failed (exit ${PREPARE_STATUS}). See $LOG_FILE." >> "$LOG_FILE"
    echo "STATUS: ERROR (sysbench prepare failed, see $LOG_FILE)"
    exit 1
fi

# Background workload loop, detached via nohup (setsid is unavailable on
# macOS) and self-writing its own PID so the parent script never has to
# rely on $! timing across the nohup boundary. Each individual `run`
# cycle IS allowed to fail (`|| true`) without killing the loop -- that's
# a deliberate, separate decision from cleanup/prepare above: a single
# noisy 60s benchmark cycle failing shouldn't take down an otherwise
# healthy recurring workload.
nohup bash -c '
    echo "$$" > "'"${PID_FILE}"'"
    while true; do
        docker exec \
            -e "'"${TLS_ENV}"'" \
            "'"${WORKLOAD_CONTAINER}"'" sysbench oltp_read_write \
            --db-driver=mysql \
            --mysql-host="'"${CONTAINER_NAME}"'" \
            --mysql-port=3306 \
            --mysql-user="'"${DB_USER}"'" \
            --mysql-password="'"${DB_PASSWORD}"'" \
            --mysql-db="'"${DB_NAME}"'" \
            --mysql-ssl=off \
            --tables=4 --table-size=10000 \
            --threads=4 --time=60 \
            --report-interval=1 \
            run >> "'"${LOG_FILE}"'" 2>&1 || true
        sleep 1
    done
' </dev/null >> "$LOG_FILE" 2>&1 &
disown

# Confirm the workload process is genuinely alive before reporting
# RUNNING -- not merely that a background shell was spawned. First wait
# for the process to write its own PID, then explicitly verify that PID
# is a live process via kill -0.
PID_WRITTEN=false
for _ in $(seq 1 20); do
    if [ -s "$PID_FILE" ]; then
        PID_WRITTEN=true
        break
    fi
    sleep 0.25
done

if [ "$PID_WRITTEN" != "true" ]; then
    echo "[ERROR] Background workload process did not start (no PID written within 5s)." >> "$LOG_FILE"
    echo "STATUS: ERROR (workload process failed to start, see $LOG_FILE)"
    exit 1
fi

WORKLOAD_PID="$(cat "$PID_FILE")"
if ! kill -0 "$WORKLOAD_PID" 2>/dev/null; then
    echo "[ERROR] Background workload process (PID ${WORKLOAD_PID}) is not alive after starting." >> "$LOG_FILE"
    echo "STATUS: ERROR (workload process died immediately after starting, see $LOG_FILE)"
    exit 1
fi

# Clean return format parsed by Go main.go runner engine
echo "STATUS: RUNNING"
