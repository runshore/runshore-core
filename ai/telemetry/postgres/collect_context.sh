#!/usr/bin/env bash
set -Eeuo pipefail

NAMESPACE="${POSTGRES_NAMESPACE:-postgres}"
CLUSTER="${CNPG_CLUSTER_NAME:-platform-postgres}"
DATABASE="${POSTGRES_DATABASE:-appdb}"

OUTPUT_DIR="${1:-runtime/ai/postgres}"
TIMESTAMP="$(date -u '+%Y%m%dT%H%M%SZ')"
OUTPUT="${OUTPUT_DIR}/postgres_context_${TIMESTAMP}.json"

mkdir -p "${OUTPUT_DIR}"

PRIMARY_COUNT="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER},role=primary" \
        --field-selector=status.phase=Running \
        --no-headers 2>/dev/null |
    wc -l |
    tr -d ' '
)"

if [[ "${PRIMARY_COUNT}" != "1" ]]; then
    echo "[ERROR] Expected exactly one running PostgreSQL primary; found ${PRIMARY_COUNT}."
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER}" \
        -L role \
        -o wide || true
    exit 1
fi

PRIMARY="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER},role=primary" \
        --field-selector=status.phase=Running \
        -o jsonpath='{.items[0].metadata.name}'
)"

echo "[INFO] PostgreSQL primary: ${PRIMARY}"
echo "[INFO] Database: ${DATABASE}"

CLUSTER_STATUS="$(
    kubectl get cluster "${CLUSTER}" \
        -n "${NAMESPACE}" \
        -o json
)"

PODS="$(
    kubectl get pods \
        -n "${NAMESPACE}" \
        -l "cnpg.io/cluster=${CLUSTER}" \
        -o json
)"

DATABASE_STATS="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY}" \
        -- \
        psql \
        -U postgres \
        -d "${DATABASE}" \
        -X \
        -At \
        -F '|' \
        -c "
SELECT
    datname,
    numbackends,
    xact_commit,
    xact_rollback,
    blks_read,
    blks_hit,
    tup_returned,
    tup_fetched,
    tup_inserted,
    tup_updated,
    tup_deleted,
    temp_files,
    temp_bytes,
    deadlocks
FROM pg_stat_database
WHERE datname = '${DATABASE}';
"
)"

ACTIVITY="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY}" \
        -- \
        psql \
        -U postgres \
        -d "${DATABASE}" \
        -X \
        -At \
        -F '|' \
        -c "
SELECT
    state,
    wait_event_type,
    wait_event,
    count(*)
FROM pg_stat_activity
WHERE datname = '${DATABASE}'
GROUP BY state, wait_event_type, wait_event
ORDER BY count(*) DESC;
"
)"

REPLICATION="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY}" \
        -- \
        psql \
        -U postgres \
        -d "${DATABASE}" \
        -X \
        -At \
        -F '|' \
        -c "
SELECT
    application_name,
    client_addr,
    state,
    sync_state,
    write_lag,
    flush_lag,
    replay_lag
FROM pg_stat_replication;
"
)"

WAL="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY}" \
        -- \
        psql \
        -U postgres \
        -d "${DATABASE}" \
        -X \
        -At \
        -F '|' \
        -c "
SELECT
    wal_records,
    wal_fpi,
    wal_bytes,
    wal_buffers_full,
    wal_write,
    wal_sync,
    wal_write_time,
    wal_sync_time
FROM pg_stat_wal;
"
)"

ARCHIVER="$(
    kubectl exec \
        -n "${NAMESPACE}" \
        "${PRIMARY}" \
        -- \
        psql \
        -U postgres \
        -d "${DATABASE}" \
        -X \
        -At \
        -F '|' \
        -c "
SELECT
    archived_count,
    failed_count,
    last_archived_wal,
    last_failed_wal,
    last_archived_time,
    last_failed_time
FROM pg_stat_archiver;
"
)"

python3 - \
    "${OUTPUT}" \
    "${NAMESPACE}" \
    "${CLUSTER}" \
    "${DATABASE}" \
    "${PRIMARY}" \
    "${CLUSTER_STATUS}" \
    "${PODS}" \
    "${DATABASE_STATS}" \
    "${ACTIVITY}" \
    "${REPLICATION}" \
    "${WAL}" \
    "${ARCHIVER}" <<'PY'
import json
import sys
from datetime import datetime, timezone

(
    output,
    namespace,
    cluster,
    database,
    primary,
    cluster_status,
    pods,
    database_stats,
    activity,
    replication,
    wal,
    archiver,
) = sys.argv[1:]

document = {
    "timestamp": datetime.now(timezone.utc).isoformat(),
    "platform": "postgresql",
    "scope": "kubernetes",
    "namespace": namespace,
    "cluster": cluster,
    "database": database,
    "primary": primary,
    "cluster_status": json.loads(cluster_status),
    "pods": json.loads(pods),
    "postgresql": {
        "database_stats_raw": database_stats,
        "activity_raw": activity,
        "replication_raw": replication,
        "wal_raw": wal,
        "archiver_raw": archiver,
    },
}

with open(output, "w", encoding="utf-8") as fh:
    json.dump(document, fh, indent=2)

print("[OK] AI PostgreSQL context written:")
print(output)
PY
