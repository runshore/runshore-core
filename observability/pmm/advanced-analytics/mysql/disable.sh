#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(
cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
)"

source "${SCRIPT_DIR}/runtime.env"

docker exec "${MYSQL_CONTAINER}" \
mysql \
-u"${MYSQL_USER}" \
-p"${MYSQL_PASSWORD}" \
-e "
SET PERSIST slow_query_log = OFF;
"

echo
echo "=================================================="
echo " MYSQL ADVANCED ANALYTICS DISABLED"
echo "=================================================="
echo
