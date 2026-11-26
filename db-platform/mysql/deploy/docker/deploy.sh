#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"

source "${SCRIPT_DIR}/runtime.env"
source "${ROOT_DIR}/shared/lib/docker_network.sh"

MYSQL_ENV="${ROOT_DIR}/shared/env/mysql.env"
[ -f "${MYSQL_ENV}" ] && source "${MYSQL_ENV}"

ensure_assessment_network

docker rm -f mysql-assessment >/dev/null 2>&1 || true

docker run -d \
--network assessment-net \
--name mysql-assessment \
-e MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD:-mysql}" \
-e MYSQL_DATABASE=assessmentdb \
-p 3306:3306 \
mysql:8.4 \
--slow-query-log=ON \
--slow-query-log-file=/var/lib/mysql/slow.log \
--long-query-time=2

echo "==> Waiting for MySQL to accept connections..."
MYSQL_READY=false
for i in {1..60}; do
    if docker exec mysql-assessment mysqladmin ping -uroot -p"${MYSQL_ROOT_PASSWORD:-mysql}" --silent >/dev/null 2>&1; then
        echo "[SUCCESS] MySQL is fully online!"
        MYSQL_READY=true
        break
    fi
    sleep 1
done

if [ "${MYSQL_READY}" != "true" ]; then
    echo "[FAIL] MySQL did not become ready within 60s." >&2
    exit 1
fi

echo "MYSQL DEPLOYED"
