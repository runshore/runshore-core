#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../../" && pwd)"

MYSQL_ENV="${ROOT_DIR}/shared/env/mysql.env"
[ -f "${MYSQL_ENV}" ] && source "${MYSQL_ENV}"

MYSQL_CONTAINER="mysql-assessment"
NEWRELIC_CONTAINER="newrelic-mysql-integration"

echo
echo "=================================================="
echo " VALIDATE NEW RELIC MYSQL INTEGRATION"
echo "=================================================="
echo

docker ps --format '{{.Names}}' \
| grep -q "^${NEWRELIC_CONTAINER}$"

echo "[PASS] New Relic container running"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-unewrelic \
-pNewRelicPass123 \
-e "SELECT VERSION();" \
>/dev/null

echo "[PASS] newrelic login successful"

docker exec "${MYSQL_CONTAINER}" \
mysql -uroot -p"${MYSQL_ROOT_PASSWORD:-mysql}" \
-e "SHOW GRANTS FOR 'newrelic'@'%';" \
>/dev/null

echo "[PASS] grants present"

docker exec "${NEWRELIC_CONTAINER}" \
test -f /etc/newrelic-infra/integrations.d/mysql-config.yml

echo "[PASS] config present"

echo
echo "=================================================="
echo " VALIDATION PASSED"
echo "=================================================="
echo
