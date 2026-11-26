#!/usr/bin/env bash

set -Eeuo pipefail

export SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE}")" && pwd)"
export ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

export CURR_DIR=${SCRIPT_DIR} 

MYSQL_CONTAINER="mysql-assessment"
INT_CONTAINER="newrelic-mysql-integration"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"
NEWRELIC_ENV="${ROOT_DIR}/shared/env/newrelic.env"
MYSQL_ENV="${ROOT_DIR}/shared/env/mysql.env"

[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"
if [ -f "${SETTINGS_ENV}" ]; then set -a; source "${SETTINGS_ENV}"; set +a; fi
[ -f "${NEWRELIC_ENV}" ] && source "${NEWRELIC_ENV}"
[ -f "${MYSQL_ENV}" ] && source "${MYSQL_ENV}"

# New Relic licence key: one shared lookup (ADMIN, setup, settings files)
# shellcheck disable=SC1090
source "${ROOT_DIR}/observability/newrelic/lib/licence.sh"
dbplat_newrelic_licence || exit 1   # dbplat-newrelic-licence-shared
: "${NEWRELIC_MEMORY_LIMIT:=256m}"
: "${NEWRELIC_CPU_LIMIT:=0.50}"

echo "==> Purging and provisioning fresh MySQL monitoring credentials..."
docker exec -i "${MYSQL_CONTAINER}" mysql -uroot -p"${MYSQL_ROOT_PASSWORD:-mysql}" <<SQL
DROP USER IF EXISTS 'newrelic'@'%';
CREATE USER 'newrelic'@'%' IDENTIFIED BY 'NewRelicPass123';
GRANT PROCESS, REPLICATION CLIENT ON *.* TO 'newrelic'@'%';
GRANT SELECT ON performance_schema.* TO 'newrelic'@'%';
FLUSH PRIVILEGES;
SQL

docker rm -f -v "${INT_CONTAINER}" >/dev/null 2>&1 || true

echo "==> Spawning official New Relic MySQL native integration container..."
# Overriding the entrypoint shell block removes irrelevant config targets to stop cross-parsing drop panics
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
  -e NRIA_DISPLAY_NAME="$(hostname)-mysql" \
  -e NRIA_METRICS_STORAGE_SAMPLE_RATE="-1" \
  dbplat/newrelic-assessment:stable \
  -c "rm -f /etc/newrelic-infra/integrations.d/mongodb-config.yml /etc/newrelic-infra/integrations.d/mongodb-prometheus-config.yml /etc/newrelic-infra/integrations.d/postgresql-config.yml && exec /usr/bin/newrelic-infra"

echo "==> Allowing native discovery integration engines to process metrics..."
sleep 15

echo SCRIPT_DIR = ${SCRIPT_DIR} 
${CURR_DIR}/validate.sh
