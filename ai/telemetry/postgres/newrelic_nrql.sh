#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

NEWRELIC_ENV="${ROOT_DIR}/shared/env/newrelic.env"

if [[ ! -f "${NEWRELIC_ENV}" ]]; then
    echo "[ERROR] Missing New Relic environment: ${NEWRELIC_ENV}" >&2
    exit 1
fi

# Load the repository's canonical New Relic credentials.
# Do not duplicate credentials in this AI telemetry script.
source "${NEWRELIC_ENV}"

ACCOUNT_ID="${NEW_RELIC_ACCOUNT_ID:?NEW_RELIC_ACCOUNT_ID is required}"
API_KEY="${NEW_RELIC_API_KEY:?NEW_RELIC_API_KEY is required}"

NRQL_ENDPOINT="https://api.newrelic.com/graphql"
SINCE="${1:-60 minutes ago}"
run_nrql() {
    local name="$1"
    local query="$2"

    echo "=================================================="
    echo "QUERY: ${name}"
    echo "=================================================="

    curl -sS \
        -X POST \
        -H "Content-Type: application/json" \
        -H "API-Key: ${API_KEY}" \
        "${NRQL_ENDPOINT}" \
        --data "$(python3 - "${ACCOUNT_ID}" "${query}" <<'PY'
import json
import sys

account_id = int(sys.argv[1])
query = sys.argv[2]

payload = {
    "query": """
    {
      actor {
        account(id: %d) {
          nrql(query: %s) {
            results
          }
        }
      }
    }
    """ % (account_id, json.dumps(query))
}

print(json.dumps(payload))
PY
)" | python3 -m json.tool
}

run_nrql \
    "PostgreSQL database activity" \
    "SELECT latest(db.connections), latest(db.maxconnections), rate(sum(db.commitsPerSecond), 1 minute), rate(sum(db.rollbacksPerSecond), 1 minute), rate(sum(db.readsPerSecond), 1 minute), rate(sum(db.bufferHitsPerSecond), 1 minute) FROM PostgresqlDatabaseSample SINCE ${SINCE}"

run_nrql \
    "PostgreSQL slow queries" \
    "SELECT count(*), average(avg_elapsed_time_ms), sum(execution_count), average(avg_disk_reads), average(avg_disk_writes) FROM PostgresSlowQueries SINCE ${SINCE}"

run_nrql \
    "PostgreSQL wait events" \
    "SELECT count(*) FROM PostgresWaitEvents FACET wait_event_type, wait_event SINCE ${SINCE}"

run_nrql \
    "PostgreSQL connections" \
    "SELECT latest(db.connections), latest(db.maxconnections) FROM PostgresqlDatabaseSample TIMESERIES 5 minutes SINCE ${SINCE}"

run_nrql \
    "PostgreSQL transaction rate" \
    "SELECT rate(sum(db.commitsPerSecond), 1 minute), rate(sum(db.rollbacksPerSecond), 1 minute) FROM PostgresqlDatabaseSample TIMESERIES 5 minutes SINCE ${SINCE}"

run_nrql \
    "PostgreSQL query latency" \
    "SELECT average(avg_elapsed_time_ms) FROM PostgresSlowQueries TIMESERIES 5 minutes SINCE ${SINCE}"

run_nrql \
    "PostgreSQL errors" \
    "SELECT count(*) FROM Log WHERE message LIKE '%ERROR%' TIMESERIES 5 minutes SINCE ${SINCE}"

run_nrql \
    "PostgreSQL warnings" \
    "SELECT count(*) FROM Log WHERE message LIKE '%WARNING%' TIMESERIES 5 minutes SINCE ${SINCE}"
