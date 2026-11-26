#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

echo
echo "=================================================="
echo " MYSQL ADVANCED ANALYTICS ENABLE"
echo "=================================================="
echo

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "
SET PERSIST slow_query_log = ON;
SET PERSIST long_query_time = 1;
"

echo
echo "=================================================="
echo " MYSQL ADVANCED ANALYTICS ENABLED"
echo "=================================================="
echo
