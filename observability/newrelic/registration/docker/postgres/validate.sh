#!/usr/bin/env bash

set -Eeuo pipefail

POSTGRES_CONTAINER="postgres-assessment"
export NEWRELIC_CONTAINER="newrelic-postgres-integration"

echo
echo "=================================================="
echo " VALIDATE NEW RELIC POSTGRESQL INTEGRATION"
echo "=================================================="
echo

###############################################################################
# CONFIGURATION
###############################################################################

docker exec "${NEWRELIC_CONTAINER}" \
    test -f /etc/newrelic-infra/integrations.d/postgresql-config.yml

echo "[PASS] Config file present"

###############################################################################
# PG_STAT_STATEMENTS LOADED
###############################################################################

docker exec "${POSTGRES_CONTAINER}" \
    psql -U postgres -d assessmentdb \
    -t -A \
    -c "show shared_preload_libraries;" \
| grep -q pg_stat_statements

echo "[PASS] shared_preload_libraries configured"

###############################################################################
# EXTENSION ACTIVE
###############################################################################

docker exec "${POSTGRES_CONTAINER}" \
    psql -U postgres -d assessmentdb \
    -c "select count(*) from pg_stat_statements;" \
    >/dev/null

echo "[PASS] pg_stat_statements extension active"

###############################################################################
# ROLE EXISTS
###############################################################################

docker exec "${POSTGRES_CONTAINER}" \
    psql -U postgres \
    -t -A \
    -c "select 1 from pg_roles where rolname='newrelic';" \
| grep -q 1

echo "[PASS] newrelic role exists"

###############################################################################
# ROLE CAN ACCESS TELEMETRY
###############################################################################

docker exec "${POSTGRES_CONTAINER}" \
    psql -U newrelic -d assessmentdb \
    -t -A \
    -c "select count(*) from pg_stat_statements;" \
    >/dev/null

echo "[PASS] newrelic can access pg_stat_statements"

###############################################################################
# CONTAINER RUNNING
###############################################################################

docker ps --format '{{.Names}}' \
| grep -q "^${NEWRELIC_CONTAINER}$"

echo "[PASS] New Relic container running"

###############################################################################
# SLOW QUERY TELEMETRY (advisory — informational only, does not fail
# registration. Whether slow-query evidence exists depends on whether a
# workload has recently run against this database, which is unrelated to
# whether the New Relic integration itself is correctly set up. Detection
# is based on real execution time (mean_exec_time), not a specific query's
# text — the previous check hardcoded a search for "pg_sleep", which the
# platform's actual Postgres workload generator has never produced; it
# uses expensive JOIN/aggregate queries instead. Everything above this
# point is a real setup-correctness gate and still fails the script if
# broken; this section deliberately cannot.)
###############################################################################

SLOW_QUERY_COUNT="$(docker exec "${POSTGRES_CONTAINER}" \
    psql -U postgres -d assessmentdb \
    -t -A \
    -c "
        select count(*)
        from pg_stat_statements
        where mean_exec_time > 100;
    " 2>/dev/null || echo 0)"

if [[ "${SLOW_QUERY_COUNT}" =~ ^[1-9] ]]; then
    echo "[PASS] slow query telemetry detected (${SLOW_QUERY_COUNT} queries averaging over 100ms)"
else
    echo "[INFO] No slow-query telemetry yet — not a failure. Run a workload (POST /api/v1/workload/start/postgres), then check New Relic directly to confirm live data."
fi

echo
echo "=================================================="
echo " VALIDATION PASSED"
echo "=================================================="
echo
