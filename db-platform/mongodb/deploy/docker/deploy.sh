#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# MongoDB Local Platform Deployment
#
# Source of truth for the complete local MongoDB platform:
#
#   MongoDB
#   Replica Set
#   Administrative Identity
#   MinIO
#   Backup Bucket
#   PBM Agent
#   PBM Storage Configuration
#
# Properties:
#
#   - Idempotent
#   - Self-healing
#   - Dependency validating
#   - Safe for repeated execution
#   - Assessment independent
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/db-platform/mongodb/shared/env/mongodb.env"

###############################################################################
# Platform Configuration
###############################################################################

PBM_IMAGE="${PBM_IMAGE:-percona/percona-backup-mongodb:2}"

MINIO_IMAGE="${MINIO_IMAGE:-cgr.dev/chainguard/minio:latest}"
MINIO_MC_IMAGE="${MINIO_MC_IMAGE:-cgr.dev/chainguard/minio-client:latest-dev}"


source "${REPO_ROOT}/scripts/lib/minio_credentials.sh" && dbplat_minio_credentials "${REPO_ROOT}" || exit 1
MINIO_BUCKET="${MINIO_BUCKET:-mongodb-backups}"

MINIO_VOLUME="${MINIO_VOLUME:-minio-data}"

PBM_CONFIG_FILE="${TMP_DIR}/pbm-storage.yaml"

###############################################################################
# Error Handling
###############################################################################

on_error()
{
    local exit_code=$?
    local line_number="${1:-unknown}"

    echo
    echo "=================================================="
    echo " MONGODB PLATFORM DEPLOYMENT FAILED"
    echo "=================================================="
    echo
    echo "[FAIL] Exit code : ${exit_code}"
    echo "[FAIL] Line      : ${line_number}"
    echo

    echo "[INFO] MongoDB container status:"
    docker ps -a \
        --filter "name=^/${MONGODB_CONTAINER}$" \
        --format 'table {{.Names}}\t{{.Status}}' \
        2>/dev/null || true

    echo
    echo "[INFO] PBM container status:"
    docker ps -a \
        --filter "name=^/${PBM_CONTAINER}$" \
        --format 'table {{.Names}}\t{{.Status}}' \
        2>/dev/null || true

    echo
    echo "[INFO] MinIO container status:"
    docker ps -a \
        --filter "name=^/${MINIO_CONTAINER}$" \
        --format 'table {{.Names}}\t{{.Status}}' \
        2>/dev/null || true

    exit "${exit_code}"
}

trap 'on_error ${LINENO}' ERR

###############################################################################
# Helpers
###############################################################################

container_exists()
{
    docker ps -a \
        --format '{{.Names}}' |
        grep -qx "$1"
}

container_running()
{
    docker ps \
        --format '{{.Names}}' |
        grep -qx "$1"
}

wait_for_mongodb()
{
    echo "[INFO] Waiting for MongoDB..."

    local attempt

    for ((attempt=1; attempt<=60; attempt++))
    do
        if docker exec "${MONGODB_CONTAINER}" \
            mongosh \
            --quiet \
            --eval 'db.adminCommand({ping:1}).ok' \
            >/dev/null 2>&1
        then
            echo "[PASS] MongoDB responding."
            return 0
        fi

        sleep 2
    done

    echo "[FAIL] MongoDB failed readiness validation."
    docker logs "${MONGODB_CONTAINER}" || true

    return 1
}

wait_for_primary()
{
    echo "[INFO] Waiting for replica set PRIMARY..."

    local attempt
    local state

    for ((attempt=1; attempt<=60; attempt++))
    do
        state="$(
            docker exec "${MONGODB_CONTAINER}" \
                mongosh \
                --quiet \
                --eval 'try { rs.status().myState } catch(e) { 0 }' \
                2>/dev/null |
                tr -d '\r\n '
        )"

        if [[ "${state}" == "1" ]]
        then
            echo "[PASS] Replica set PRIMARY elected."
            return 0
        fi

        sleep 2
    done

    echo "[FAIL] Replica set failed to elect PRIMARY."

    docker exec "${MONGODB_CONTAINER}" \
        mongosh \
        --quiet \
        --eval 'try { rs.status() } catch(e) { print(e) }' \
        || true

    return 1
}

wait_for_authenticated_mongodb()
{
    echo "[INFO] Validating MongoDB administrative identity..."

    local attempt

    for ((attempt=1; attempt<=30; attempt++))
    do
        if docker exec "${MONGODB_CONTAINER}" \
            mongosh \
            -u "${MONGODB_USER}" \
            -p "${MONGODB_PASSWORD}" \
            --authenticationDatabase "${MONGODB_AUTH_DB}" \
            --quiet \
            --eval 'db.adminCommand({ping:1}).ok' \
            >/dev/null 2>&1
        then
            echo "[PASS] MongoDB authentication verified."
            return 0
        fi

        sleep 2
    done

    echo "[FAIL] MongoDB administrative authentication failed."

    return 1
}

wait_for_minio()
{
    echo "[INFO] Waiting for MinIO..."

    local attempt

    for ((attempt=1; attempt<=60; attempt++))
    do
        if curl -fsS --max-time 3 http://localhost:9000/minio/health/live >/dev/null 2>&1
        then
            echo "[PASS] MinIO responding."
            return 0
        fi

        sleep 2
    done

    echo "[FAIL] MinIO failed readiness validation."
    docker logs "${MINIO_CONTAINER}" || true

    return 1
}

wait_for_pbm()
{
    echo "[INFO] Waiting for PBM Agent..."

    local attempt

    for ((attempt=1; attempt<=60; attempt++))
    do
        if container_running "${PBM_CONTAINER}" &&
           docker exec "${PBM_CONTAINER}" \
               pbm status \
               >/dev/null 2>&1
        then
            echo "[PASS] PBM Agent responding."
            return 0
        fi

        sleep 2
    done

    echo "[FAIL] PBM Agent failed readiness validation."
    docker logs "${PBM_CONTAINER}" || true

    return 1
}

###############################################################################
# Prerequisites
###############################################################################

echo
echo "=================================================="
echo " MONGODB PLATFORM DEPLOYMENT"
echo "=================================================="
echo

echo "[INFO] Validating prerequisites..."

command -v docker >/dev/null 2>&1 || {
    echo "[FAIL] Docker CLI is not installed."
    exit 1
}

docker info >/dev/null 2>&1 || {
    echo "[FAIL] Docker daemon is not available."
    exit 1
}

echo "[PASS] Docker available."

###############################################################################
# Runtime Directories
###############################################################################

echo "[INFO] Ensuring runtime directories..."

mkdir -p \
    "${RUNTIME_DIR}" \
    "${LOG_DIR}" \
    "${TMP_DIR}" \
    "${MONGODB_DB_DIR}" \
    "${MONGODB_CONFIG_DIR}"

echo "[PASS] Repository runtime directories ready."
echo "[PASS] MongoDB persistent data directories ready."

###############################################################################
# Docker Network
###############################################################################

echo "[INFO] Converging Docker network: ${DOCKER_NETWORK}"

docker network inspect "${DOCKER_NETWORK}" >/dev/null 2>&1 || \
    docker network create "${DOCKER_NETWORK}" >/dev/null

echo "[PASS] Docker network ready."

###############################################################################
# MongoDB
###############################################################################

echo
echo "[INFO] Converging MongoDB container..."

if container_exists "${MONGODB_CONTAINER}"
then
    echo "[INFO] Removing existing MongoDB container..."
    docker rm -f -v "${MONGODB_CONTAINER}" >/dev/null
fi

###############################################################################
# Data Directory Ownership
# The mongo image runs mongod as uid 999. If anything writes these bind-mounted
# directories as root, Docker Desktop reports "Operation not permitted" on
# WiredTiger.wt and mongod exits with code 14. Normalize ownership before start.
###############################################################################

echo "[INFO] Normalizing MongoDB data directory ownership..."

docker run --rm \
    --user 0:0 \
    --entrypoint chown \
    -v "${MONGODB_DB_DIR}:/data/db" \
    -v "${MONGODB_CONFIG_DIR}:/data/configdb" \
    "${MONGODB_IMAGE}" \
    -R 999:999 /data/db /data/configdb

if ! docker run --rm \
    --user 999:999 \
    --entrypoint sh \
    -v "${MONGODB_DB_DIR}:/data/db" \
    "${MONGODB_IMAGE}" \
    -c 'test ! -e /data/db/WiredTiger.wt || head -c 1 /data/db/WiredTiger.wt >/dev/null'
then
    echo "[FAIL] MongoDB data directory not readable by uid 999: ${MONGODB_DB_DIR}"
    exit 1
fi

echo "[PASS] MongoDB data directory ownership ready."

# dbplat-mongodb-qan: profiler for PMM Query Analytics -- every operation counts as
# "slow" (--slowms 0) and 1 in 100 is recorded (same rate as Kubernetes rateLimit 100)
docker run -d \
    --name "${MONGODB_CONTAINER}" \
    --hostname "${MONGODB_CONTAINER}" \
    --restart unless-stopped \
    --network "${DOCKER_NETWORK}" \
    -p "${MONGODB_PORT}:27017" \
    -v "${MONGODB_DB_DIR}:/data/db" \
    -v "${MONGODB_CONFIG_DIR}:/data/configdb" \
    "${MONGODB_IMAGE}" \
    mongod \
        --bind_ip_all \
        --replSet "${MONGODB_REPLICA_SET}" \
        --setParameter enableLocalhostAuthBypass=1 \
        --profile 1 \
        --slowms 0 \
        --slowOpSampleRate 0.01 \
    >/dev/null

wait_for_mongodb

###############################################################################
# Replica Set
###############################################################################

echo
echo "[INFO] Converging MongoDB replica set..."

docker exec "${MONGODB_CONTAINER}" \
    mongosh \
    --quiet \
    --eval "
try {
    const status = rs.status();

    if (status.set !== '${MONGODB_REPLICA_SET}') {
        throw new Error(
            'Unexpected replica set: ' + status.set
        );
    }
} catch (e) {
    if (
        e.codeName === 'NotYetInitialized' ||
        /not yet initialized/i.test(e.message)
    ) {
        rs.initiate({
            _id: '${MONGODB_REPLICA_SET}',
            members: [
                {
                    _id: 0,
                    host: '${MONGODB_CONTAINER}:27017'
                }
            ]
        });
    } else {
        throw e;
    }
}
"

wait_for_primary

###############################################################################
# MongoDB Administrative Identity
###############################################################################

echo
echo "[INFO] Converging MongoDB administrative identity..."

docker exec "${MONGODB_CONTAINER}" \
    mongosh \
    --quiet \
    --eval "
const admin = db.getSiblingDB('${MONGODB_AUTH_DB}');

const username = '${MONGODB_USER}';
const password = '${MONGODB_PASSWORD}';

const roles = [
    { role: 'root', db: 'admin' },
    { role: 'clusterAdmin', db: 'admin' },
    { role: 'dbAdminAnyDatabase', db: 'admin' },
    { role: 'readWriteAnyDatabase', db: 'admin' },
    { role: 'backup', db: 'admin' },
    { role: 'restore', db: 'admin' }
];

const existing = admin.getUser(username);

if (existing === null) {
    print('[INFO] Creating MongoDB administrative user.');

    admin.createUser({
        user: username,
        pwd: password,
        roles: roles
    });
} else {
    print('[INFO] Reconciling MongoDB administrative user.');

    admin.updateUser(
        username,
        {
            pwd: password,
            roles: roles
        }
    );
}
"

wait_for_authenticated_mongodb

###############################################################################
# Single Node Replica Set Write Concern
###############################################################################

echo
echo "[INFO] Converging replica set write concern..."

docker exec -i "${MONGODB_CONTAINER}" \
    mongosh \
    -u "${MONGODB_USER}" \
    -p "${MONGODB_PASSWORD}" \
    --authenticationDatabase "${MONGODB_AUTH_DB}" \
    --quiet <<EOF_MONGO
let cfg = rs.conf();

cfg.settings = cfg.settings || {};
cfg.settings.getLastErrorDefaults = {
    w: 1,
    wtimeout: 0
};

rs.reconfig(cfg, { force: true });
EOF_MONGO

wait_for_primary

###############################################################################
# MinIO
###############################################################################

echo
echo "[INFO] Converging MinIO..."

docker volume inspect "${MINIO_VOLUME}" >/dev/null 2>&1 || \
    docker volume create "${MINIO_VOLUME}" >/dev/null

if container_exists "${MINIO_CONTAINER}"
then
    echo "[INFO] Removing existing MinIO container..."
    docker rm -f -v "${MINIO_CONTAINER}" >/dev/null
fi

docker run -d \
    --name "${MINIO_CONTAINER}" \
    --hostname "${MINIO_CONTAINER}" \
    --restart unless-stopped \
    --network "${DOCKER_NETWORK}" \
    -p 9000:9000 \
    -p 9001:9001 \
    -v "${MINIO_VOLUME}:/data" \
    -e "MINIO_ROOT_USER=${MINIO_USER}" \
    -e "MINIO_ROOT_PASSWORD=${MINIO_PASSWORD}" \
    "${MINIO_IMAGE}" \
    server /data \
    --console-address ":9001" \
    >/dev/null

wait_for_minio

###############################################################################
# Backup Bucket
###############################################################################

echo
echo "[INFO] Converging MongoDB backup bucket..."

docker run \
    --rm \
    --network "${DOCKER_NETWORK}" \
    --entrypoint /bin/sh \
    "${MINIO_MC_IMAGE}" \
    -c "
        set -e

        mc alias set \
            local \
            http://${MINIO_CONTAINER}:9000 \
            '${MINIO_USER}' \
            '${MINIO_PASSWORD}'

        mc mb \
            local/${MINIO_BUCKET} \
            --ignore-existing

        mc stat \
            local/${MINIO_BUCKET}
    "

echo "[PASS] Backup bucket ready: ${MINIO_BUCKET}"

###############################################################################
# PBM Agent
###############################################################################

echo
echo "[INFO] Converging PBM Agent..."

if container_exists "${PBM_CONTAINER}"
then
    echo "[INFO] Removing existing PBM Agent..."
    docker rm -f -v "${PBM_CONTAINER}" >/dev/null
fi

docker run -d \
    --name "${PBM_CONTAINER}" \
    --hostname "${PBM_CONTAINER}" \
    --restart unless-stopped \
    --network "${DOCKER_NETWORK}" \
    -e "PBM_MONGODB_URI=${MONGODB_URI}" \
    "${PBM_IMAGE}" \
    >/dev/null

###############################################################################
# PBM Storage Configuration
###############################################################################

echo
echo "[INFO] Constructing PBM storage configuration..."

cat > "${PBM_CONFIG_FILE}" <<EOF_PBM
storage:
  type: s3
  s3:
    region: us-east-1
    endpointUrl: http://${MINIO_CONTAINER}:9000
    forcePathStyle: true
    bucket: ${MINIO_BUCKET}
    credentials:
      access-key-id: ${MINIO_USER}
      secret-access-key: ${MINIO_PASSWORD}
    maxUploadParts: 10000
    storageClass: STANDARD
    insecureSkipTLSVerify: true
pitr:
  enabled: true
EOF_PBM

echo "[INFO] Waiting for PBM process initialization..."

sleep 5

docker cp \
    "${PBM_CONFIG_FILE}" \
    "${PBM_CONTAINER}:/tmp/pbm-storage.yaml"

docker exec "${PBM_CONTAINER}" \
    pbm config \
    --file /tmp/pbm-storage.yaml

docker exec "${PBM_CONTAINER}" \
    pbm config \
    --force-resync \
    >/dev/null 2>&1 || true

wait_for_pbm

###############################################################################
# Platform Validation
###############################################################################

echo
echo "[INFO] Performing final platform validation..."

wait_for_authenticated_mongodb
wait_for_primary
wait_for_minio
wait_for_pbm

echo
echo "[INFO] PBM status:"
docker exec "${PBM_CONTAINER}" pbm status

echo
echo "[INFO] PBM configuration:"
docker exec "${PBM_CONTAINER}" pbm config

###############################################################################
# Summary
###############################################################################

echo
echo "=================================================="
echo " MONGODB PLATFORM READY"
echo "=================================================="
echo
echo "MongoDB Container : ${MONGODB_CONTAINER}"
echo "MongoDB Database  : ${MONGODB_DATABASE}"
echo "Replica Set       : ${MONGODB_REPLICA_SET}"
echo "MongoDB User      : ${MONGODB_USER}"
echo
echo "MongoDB Data Dir  : ${MONGODB_DB_DIR}"
echo "MongoDB Config Dir: ${MONGODB_CONFIG_DIR}"
echo
echo "MinIO Container   : ${MINIO_CONTAINER}"
echo "Backup Bucket     : ${MINIO_BUCKET}"
echo
echo "PBM Container     : ${PBM_CONTAINER}"
echo
echo "Docker Network    : ${DOCKER_NETWORK}"
echo
echo "[PASS] MongoDB backup-capable platform converged."
echo
echo "=================================================="
echo

exit 0
