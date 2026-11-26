#!/usr/bin/env bash

set -Eeuo pipefail

###############################################################################
# Repository
###############################################################################

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../../../" && pwd)"

###############################################################################
# Runtime Configuration
###############################################################################

source "${ROOT_DIR}/shared/env/runtime.env"

echo
echo "=================================================="
echo " MYSQL VALIDATION"
echo "=================================================="
echo

###############################################################################
# CONTAINER VALIDATION
###############################################################################

if docker ps --format '{{.Names}}' | grep -q "^${MYSQL_CONTAINER}$"
then
    echo "[PASS] Container Running"
    echo
else
    echo "[FAIL] Container NOT Running"
    echo
    exit 1
fi

###############################################################################
# DATABASE VALIDATION
###############################################################################

if docker exec "${MYSQL_CONTAINER}" \
    mysql \
        -u"${MYSQL_USER}" \
        -p"${MYSQL_PASSWORD}" \
        -e "SELECT VERSION();" \
        >/tmp/mysql_validate.out 2>&1
then
    echo "[PASS] Database Reachable"
    echo
    cat /tmp/mysql_validate.out
    echo
else
    echo "[FAIL] Database Reachable"
    echo
    cat /tmp/mysql_validate.out
    echo
    exit 1
fi

echo
echo "=================================================="
echo " MYSQL VALIDATION COMPLETE"
echo "=================================================="
echo
