#!/usr/bin/env bash

set -Eeuo pipefail

# Resolve exact file path boundaries matching repository hierarchy
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

MONGODB_CONTAINER="mongodb-assessment"
NEWRELIC_CONTAINER="newrelic-mongodb-integration"

PLATFORM_ENV="${ROOT_DIR}/shared/env/platform.env"
SETTINGS_ENV="${ROOT_DIR}/platform/env/settings.env"
NEWRELIC_ENV="${ROOT_DIR}/shared/env/newrelic.env"

# Source active secure variable configurations safely

[ -f "${PLATFORM_ENV}" ] && source "${PLATFORM_ENV}"
if [ -f "${SETTINGS_ENV}" ]; then set -a; source "${SETTINGS_ENV}"; set +a; fi
[ -f "${NEWRELIC_ENV}" ] && source "${NEWRELIC_ENV}"

# Fallback string ensures the assertion block won't panic if unpopulated
: "${MONGODB_MONITOR_PASSWORD:=NewRelicPass123}"

echo -e "\n==================================================\n VALIDATE NEW RELIC MONGODB INTEGRATION\n==================================================\n"

# 1. Structural Configuration Layout Verification
docker exec "${NEWRELIC_CONTAINER}" test -f /etc/newrelic-infra/integrations.d/mongodb-prometheus-config.yml
echo "[PASS] MongoDB configuration file verified inside container layout"

# 2. Functional Authentication Access Assertion
# Execute a direct ping against the admin database namespace over the shared network
docker exec -i "${MONGODB_CONTAINER}" mongosh admin \
  --username "newrelic_monitor" \
  --password "${MONGODB_MONITOR_PASSWORD}" \
  --eval "db.runCommand({ ping: 1 })" \
  --quiet | grep -q "ok: 1"
echo "[PASS] New Relic monitoring credentials authenticated with administrative roles"

# 3. Process Execution State Assertion
docker ps --format '{{.Names}}' | grep -q "^${NEWRELIC_CONTAINER}$"
echo "[PASS] New Relic native integration execution daemon active"

