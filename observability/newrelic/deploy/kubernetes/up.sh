#!/usr/bin/env bash

set -Eeuo pipefail

# Force absolute context path resolution independent of script execution location
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

# Define application workspace config file paths
PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"
NEWRELIC_ENV="${ROOT_DIR}/observability/newrelic/shared/env/newrelic.env"

# Source environment parameters safely
[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"
if [ -f "${SETTINGS_ENV}" ]; then set -a; source "${SETTINGS_ENV}"; set +a; fi
[ -f "${NEWRELIC_ENV}" ] && source "${NEWRELIC_ENV}"

# Enforce required parameter fallbacks to prevent execution runtime panics
: "${NRIA_LICENSE_KEY:?NRIA_LICENSE_KEY environment variable must be set}"
: "${MONGODB_MONITOR_PASSWORD:=NewRelicPass123}"
: "${NEWRELIC_MEMORY_LIMIT:=256m}"
: "${NEWRELIC_CPU_LIMIT:=0.50}"

echo "=================================================="
echo " LAUNCHING UNIFIED NEW RELIC OBSERVABILITY STACK"
echo "=================================================="

# 1. Idempotent Network Layer Guard
echo "==> Reconciling isolated platform network bridge..."
if docker network inspect assessment-net >/dev/null 2>&1; then
    echo "  [PASS] Network 'assessment-net' already exists and is active."
else
    echo "  [INFO] Initializing fresh bridge network layer..."
    docker network create --driver bridge assessment-net
fi

# 2. Recompile Master Image Parity Layers
BUILD_SCRIPT="${ROOT_DIR}/observability/newrelic/docker/build_image.sh"
if [ -f "${BUILD_SCRIPT}" ]; then
    echo "==> Compiling stable multi-engine configuration image layers..."
    bash "${BUILD_SCRIPT}"
else
    echo "[ERROR] Master build script missing at ${BUILD_SCRIPT}!"
    exit 1
fi

# 3. Synchronize Centralized Infrastructure Daemon
echo "==> Deploying centralized host monitoring daemon container..."
docker rm -f newrelic-infra-monitor >/dev/null 2>&1 || true
docker run -d \
  --name newrelic-infra-monitor \
  --hostname newrelic-infra-monitor \
  --network assessment-net \
  --cap-add SYS_PTRACE \
  --privileged \
  --pid host \
  -v /proc:/host/proc:ro \
  -v /sys:/host/sys:ro \
  -v /etc:/host/etc:ro \
  -v /var/run/docker.sock:/var/run/docker.sock:ro \
  --entrypoint /bin/sh \
  -e TINI_SUBREAPER=1 \
  -e NRIA_LICENSE_KEY="${NRIA_LICENSE_KEY}" \
  -e NRIA_DISPLAY_NAME="$(hostname)-central-monitor" \
  -e NRIA_METRICS_STORAGE_SAMPLE_RATE="-1" \
  dbplat/newrelic-assessment:stable \
  -c "sed -i 's/{{MONGODB_MONITOR_PASSWORD}}/${MONGODB_MONITOR_PASSWORD}/g' /etc/newrelic-infra/integrations.d/mongodb-config.yml && exec /usr/bin/newrelic-infra"

# 4. Synchronize Relational Databases (MySQL & PostgreSQL)
echo "==> Launching active relational database tracking loops..."
for engine in mysql postgres; do
    REG_SCRIPT="${ROOT_DIR}/observability/newrelic/registration/${engine}/register.sh"
    if [ -f "${REG_SCRIPT}" ]; then
        echo "  [LAUNCH] Triggering ${engine} registration profile..."
        bash "${REG_SCRIPT}"
    else
        echo "  [WARN] Registration script missing for ${engine}. Skipping."
    fi
done

# 5. Synchronize MongoDB 8.0 Primary Node Credentials
echo "==> Aligning replica-set catalog data boundaries for MongoDB..."
MONGODB_CONTAINER="mongodb-assessment"
INT_CONTAINER="newrelic-mongodb-integration"

if docker ps --format '{{.Names}}' | grep -q "^${MONGODB_CONTAINER}$"; then
    echo "  [INFO] MongoDB container discovered. Polling topology election state..."
    
    # Modern MongoDB 8.0 compatibility election status polling loop
    for i in {1..30}; do
        IS_PRIMARY=$(docker exec -i "${MONGODB_CONTAINER}" mongosh --eval "db.hello().isWritablePrimary" --quiet | tr -d '\r\n ')
        if [ "${IS_PRIMARY}" = "true" ]; then
            echo "  [PASS] Node successfully elected as PRIMARY. Injecting monitoring account data..."
            docker exec -i "${MONGODB_CONTAINER}" mongosh admin --quiet <<EOF
try {
  db.createUser({
    user: "newrelic_monitor",
    pwd:  "${MONGODB_MONITOR_PASSWORD}",
    roles: [ 
      { role: "clusterMonitor", db: "admin" },
      { role: "readAnyDatabase", db: "admin" },
      { role: "readWriteAnyDatabase", db: "admin" }
    ]
  });
  print("    [PASS] Credentials written cleanly inside catalog.");
} catch(e) {
  print("    [INFO] Credentials already present or initialized.");
}
EOF
            break
        fi
        if [ "$i" -eq 30 ]; then
            echo "  [WARN] Timed out waiting for PRIMARY election. User provisioning skipped."
        fi
        sleep 1
    done

    # Deploy the optimized MongoDB tracking container container instance
    echo "  [LAUNCH] Deploying realaligned MongoDB integration container..."
    docker rm -f -v "${INT_CONTAINER}" >/dev/null 2>&1 || true
    docker run \
      -d \
      --memory "${NEWRELIC_MEMORY_LIMIT}" \
      --cpus "${NEWRELIC_CPU_LIMIT}" \
      --name "${INT_CONTAINER}" \
      --network assessment-net \
      --pid host \
      --privileged \
      -v /proc:/host/proc:ro \
      -v /sys:/host/sys:ro \
      -v /etc:/host/etc:ro \
      -v /var/run/docker.sock:/var/run/docker.sock:ro \
      --entrypoint /bin/sh \
      -e TINI_SUBREAPER=1 \
      -e NRIA_LICENSE_KEY="${NRIA_LICENSE_KEY}" \
      -e NRIA_DISPLAY_NAME="$(hostname)-mongodb" \
      -e NRIA_METRICS_STORAGE_SAMPLE_RATE="-1" \
      dbplat/newrelic-assessment:stable \
      -c "rm -f /etc/newrelic-infra/integrations.d/mysql-config.yml /etc/newrelic-infra/integrations.d/postgresql-config.yml && sed -i 's/{{MONGODB_MONITOR_PASSWORD}}/${MONGODB_MONITOR_PASSWORD}/g' /etc/newrelic-infra/integrations.d/mongodb-config.yml && exec /usr/bin/newrelic-infra"
else
    echo "  [WARN] Container ${MONGODB_CONTAINER} not running. Skipping MongoDB monitoring layer deployment."
fi

# 6. Execute Stack Verification Validation Loops
echo -e "\n==> Allowing native discovery engines to finalize metric allocations..."
sleep 5

VALIDATE_SCRIPT="${ROOT_DIR}/observability/newrelic/monitor/docker/validate.sh"
if [ -f "${VALIDATE_SCRIPT}" ]; then
    cd "${ROOT_DIR}/observability/newrelic/monitor/docker"
    bash validate.sh
fi

echo -e "\n=================================================="
echo " OBSERVABILITY PLATFORM INITIALIZED SUCCESSFUL"
echo "=================================================="

