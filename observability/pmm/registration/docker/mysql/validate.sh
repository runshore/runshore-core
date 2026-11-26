#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " MYSQL PMM3 VALIDATION"
echo "=================================================="
echo

echo "--------------------------------------------------"
echo " PMM STATUS"
echo "--------------------------------------------------"

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin status

echo
echo "--------------------------------------------------"
echo " MYSQL SERVICE"
echo "--------------------------------------------------"

docker exec "${PMM_CLIENT_CONTAINER}" \
pmm-admin list | grep -E \
"mysql-assessment|mysqld_exporter|mysql_perfschema_agent" \
|| true

echo
echo "--------------------------------------------------"
echo " SLOW QUERY SETTINGS"
echo "--------------------------------------------------"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "
SHOW VARIABLES LIKE 'slow_query_log';
SHOW VARIABLES LIKE 'long_query_time';
SHOW VARIABLES LIKE 'log_output';
"

echo
echo "--------------------------------------------------"
echo " MYSQL VERSION"
echo "--------------------------------------------------"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "SELECT VERSION();"

echo
echo "=================================================="
echo " MYSQL PMM3 VALIDATED"
echo "=================================================="
echo
