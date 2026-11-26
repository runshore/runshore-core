#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

MONGODB_CONTAINER="mongodb-assessment"
INT_CONTAINER="newrelic-mongodb-integration"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"
NEWRELIC_ENV="${ROOT_DIR}/shared/env/newrelic.env"

[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"
if [ -f "${SETTINGS_ENV}" ]; then set -a; source "${SETTINGS_ENV}"; set +a; fi
[ -f "${NEWRELIC_ENV}" ] && source "${NEWRELIC_ENV}"

# New Relic licence key: one shared lookup (ADMIN, setup, settings files)
# shellcheck disable=SC1090
source "${ROOT_DIR}/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence || exit 1   # dbplat-newrelic-licence-shared
: "${MONGODB_MONITOR_PASSWORD:=NewRelicPass123}"
: "${NEWRELIC_MEMORY_LIMIT:=256m}"
: "${NEWRELIC_CPU_LIMIT:=0.50}"

echo "==> Purging and provisioning fresh MongoDB monitoring credentials..."
docker exec -i "${MONGODB_CONTAINER}" mongosh admin --quiet <<EOF
use admin;
db.dropUser("newrelic_monitor");
try {
  db.createUser({
    user: "newrelic_monitor",
    pwd:  "${MONGODB_MONITOR_PASSWORD}",
    roles: [ 
      { role: "clusterMonitor", db: "admin" },
      { role: "readAnyDatabase", db: "admin" }
    ]
  });
  print("[SUCCESS] User account synced with active platform password context.");
} catch (e) {
  print("[FATAL] User creation failed: " + e.message);
  quit(1);
}
EOF

echo "==> Converging MongoDB Prometheus exporter..."
bash "${SCRIPT_DIR}/../../../deploy/docker/mongodb_exporter.sh"
docker rm -f -v "${INT_CONTAINER}" >/dev/null 2>&1 || true

echo "==> Spawning official New Relic MongoDB native integration container..."
# Runs cleanly over the assessment-net network bridge utilizing our updated image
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
  -c "rm -f /etc/newrelic-infra/integrations.d/mysql-config.yml /etc/newrelic-infra/integrations.d/postgresql-config.yml && exec /usr/bin/newrelic-infra"

echo "==> Allowing native discovery integration engines to process metrics..."
sleep 15

cd "${SCRIPT_DIR}"
bash validate.sh

