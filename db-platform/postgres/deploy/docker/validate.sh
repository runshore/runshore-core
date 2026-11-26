#!/usr/bin/env bash

set -Eeuo pipefail

CONTAINER_NAME="postgres-assessment"

echo
echo "=================================================="
echo " POSTGRES VALIDATION"
echo "=================================================="
echo

###############################################################################
# CONTAINER VALIDATION
###############################################################################

if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"
then
    echo "[PASS] Container Running"
    echo
else
    echo "[FAIL] Container NOT Running"
    echo
    echo "POSTGRES VALIDATION FAILED"
    echo
    exit 1
fi

###############################################################################
# DATABASE VALIDATION
###############################################################################

if docker exec "${CONTAINER_NAME}" \
psql \
-U postgres \
-d assessmentdb \
-c "select version();" >/tmp/postgres_validate.out 2>&1
then
    echo "[PASS] Database Reachable"
    echo
    cat /tmp/postgres_validate.out
else
    echo "[FAIL] Database Reachable"
    echo
    cat /tmp/postgres_validate.out
    echo
    echo "POSTGRES VALIDATION FAILED"
    echo
    exit 1
fi

###############################################################################
# TELEMETRY ROLE VALIDATION
###############################################################################

echo "Checking Telemetry Roles..."
echo "--------------------------------------------------"

# Check if the monitoring role exists
if docker exec -i "${CONTAINER_NAME}" psql -U postgres -d assessmentdb -t -A -c "
   SELECT 1 FROM pg_roles WHERE rolname='newrelic';
" | grep -q "1"; then
    echo "[PASS] New Relic database role exists."
    echo
else
    echo "[WARN] New Relic database role is missing."
    echo
fi

echo "--------------------------------------------------"
echo " POSTGRES VALIDATION COMPLETE"
echo "=================================================="
echo
exit 0
