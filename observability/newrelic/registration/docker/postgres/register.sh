#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

POSTGRES_CONTAINER="postgres-assessment"
INT_CONTAINER="newrelic-postgres-integration"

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
: "${NEWRELIC_MEMORY_LIMIT:=256m}"
: "${NEWRELIC_CPU_LIMIT:=0.50}"

echo "==> Ensuring PostgreSQL monitoring role exists with current credentials..."

docker exec -i "${POSTGRES_CONTAINER}" psql -U postgres -d assessmentdb <<SQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'newrelic') THEN
        CREATE ROLE newrelic LOGIN PASSWORD '${NEWRELIC_POSTGRES_MONITOR_PASSWORD:-NewRelicPass123}';
    ELSE
        ALTER ROLE newrelic LOGIN PASSWORD '${NEWRELIC_POSTGRES_MONITOR_PASSWORD:-NewRelicPass123}';
    END IF;
END
\$\$;
GRANT pg_monitor TO newrelic;
GRANT CONNECT ON DATABASE assessmentdb TO newrelic;
SQL

echo "==> Checking whether pg_stat_statements is already loaded..."

CURRENT_PRELOAD="$(docker exec -i "${POSTGRES_CONTAINER}" psql -U postgres -d assessmentdb -t -A -c "SHOW shared_preload_libraries;")"

if [[ "${CURRENT_PRELOAD}" == *pg_stat_statements* ]]; then
    echo "[OK] pg_stat_statements already loaded — skipping restart to preserve existing query telemetry."
else
    docker exec -i "${POSTGRES_CONTAINER}" psql -U postgres -d assessmentdb \
      -c "ALTER SYSTEM SET shared_preload_libraries='pg_stat_statements';"

    echo "==> Restarting PostgreSQL to load pg_stat_statements..."
    docker restart "${POSTGRES_CONTAINER}" >/dev/null

    echo "==> Waiting for PostgreSQL to be ready to accept connections..."
    for i in {1..30}; do
        if docker exec -i "${POSTGRES_CONTAINER}" pg_isready -U postgres -d assessmentdb >/dev/null 2>&1; then
            echo "[SUCCESS] PostgreSQL is fully online!"
            break
        fi
        sleep 1
    done
fi

docker exec -i "${POSTGRES_CONTAINER}" psql -U postgres -d assessmentdb \
  -c "CREATE EXTENSION IF NOT EXISTS pg_stat_statements;"

docker rm -f -v "${INT_CONTAINER}" >/dev/null 2>&1 || true

echo "==> Spawning official New Relic PostgreSQL native integration container..."

# FIX (this session): confirmed live, real root cause -- when
# postgresql-config.yml ran bundled alongside mongodb-config.yml and
# docker-config.yml in the same agent process (this container's
# previous behavior), nri-postgresql executed successfully exactly
# once at startup and was never rescheduled again, despite its own
# interval: 15s being correctly set and identical to the other two
# integrations, which DID keep re-running reliably on schedule in the
# same container. No error, no hung process (confirmed: ps showed no
# nri-postgresql process at all after that first run) -- the agent's
# scheduler simply stopped invoking it. MySQL's own register.sh
# already isolates its container the same way (stripping the other
# integration configs on startup) and has run continuously and
# reliably in every observed check this session. Applying the same,
# now-proven pattern here, per this investigation's own consistency
# requirement (MySQL/PostgreSQL/MongoDB should use a common
# registration/deployment model).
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
  -e NRIA_DISPLAY_NAME="$(hostname)-postgres" \
  -e NRIA_METRICS_STORAGE_SAMPLE_RATE="-1" \
  dbplat/newrelic-assessment:stable \
  -c "rm -f /etc/newrelic-infra/integrations.d/mongodb-config.yml /etc/newrelic-infra/integrations.d/mongodb-prometheus-config.yml /etc/newrelic-infra/integrations.d/mysql-config.yml && exec /usr/bin/newrelic-infra"

sleep 15

bash "${SCRIPT_DIR}/validate.sh"
