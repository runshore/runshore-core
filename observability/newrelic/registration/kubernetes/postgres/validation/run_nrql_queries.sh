#!/usr/bin/env bash
set -euo pipefail

echo "=================================================="
echo " NEW RELIC POSTGRES NRQL QUERY PACK"
echo "=================================================="

cat << 'NRQL'

------------------------------------------------------------------------------
POSTGRES ENTITY CHECK
------------------------------------------------------------------------------

FROM Metric
SELECT uniques(entity.name)
WHERE entity.name LIKE 'pg-instance:%'
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES METRIC ARRIVAL
------------------------------------------------------------------------------

FROM Metric
SELECT count(*)
WHERE metricName LIKE 'postgres.%'
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES COMMIT RATE
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.commitsPerSecond)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES ROLLBACK RATE
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.rollbacksPerSecond)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES ACTIVE CONNECTIONS
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.numBackends)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES DEADLOCKS
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.deadlocksPerSecond)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES BLOCK READS
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.blocksReadPerSecond)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES CACHE HIT RATIO
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.cacheHitRatio)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES TUPLE ACTIVITY
------------------------------------------------------------------------------

FROM Metric
SELECT
average(postgres.database.tuplesReturnedPerSecond),
average(postgres.database.tuplesFetchedPerSecond)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES CHECKPOINTS
------------------------------------------------------------------------------

FROM Metric
SELECT
average(newrelic.goldenmetrics.infra.postgresqlinstance.requestedCheckpoints),
average(newrelic.goldenmetrics.infra.postgresqlinstance.scheduledCheckpoints)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES BUFFERS
------------------------------------------------------------------------------

FROM Metric
SELECT average(newrelic.goldenmetrics.infra.postgresqlinstance.buffersAllocated)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES LOCKS
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.database.locks.shareRowExclusiveLock)
FACET entity.name
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES INDEX SCANS
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.table.indexScanRowsFetchedPerSecond)
FACET tableName
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
POSTGRES AUTOVACUUM
------------------------------------------------------------------------------

FROM Metric
SELECT latest(postgres.table.lastAutoVacuum)
FACET tableName
SINCE 24 hours ago

------------------------------------------------------------------------------
POSTGRES TABLE BLOAT
------------------------------------------------------------------------------

FROM Metric
SELECT average(postgres.table.bloatRatio)
FACET tableName
SINCE 24 hours ago

------------------------------------------------------------------------------
KUBERNETES NODE CPU
------------------------------------------------------------------------------

FROM Metric
SELECT average(k8s.container.cpuCoresUtilization)
FACET nodeName
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
KUBERNETES MEMORY
------------------------------------------------------------------------------

FROM Metric
SELECT average(k8s.container.memoryWorkingSetUtilization)
FACET nodeName
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
KUBERNETES NETWORK ERRORS
------------------------------------------------------------------------------

FROM Metric
SELECT average(k8s.pod.netErrorsPerSecond)
FACET podName
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
KUBERNETES ETCD HEALTH
------------------------------------------------------------------------------

FROM Metric
SELECT average(k8s.etcd.serverProposalsPending)
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
KUBERNETES API SERVER THREADS
------------------------------------------------------------------------------

FROM Metric
SELECT average(k8s.apiserver.goThreads)
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
HOST DISK UTILIZATION
------------------------------------------------------------------------------

FROM Metric
SELECT average(host.disk.readUtilizationPercent)
FACET hostname
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
HOST MEMORY FREE
------------------------------------------------------------------------------

FROM Metric
SELECT average(host.memoryKernelFree)
FACET hostname
TIMESERIES
SINCE 30 minutes ago

------------------------------------------------------------------------------
TOP POSTGRES METRICS DISCOVERY
------------------------------------------------------------------------------

FROM Metric
SELECT uniques(metricName)
WHERE metricName LIKE 'postgres.%'
SINCE 60 minutes ago
LIMIT MAX

------------------------------------------------------------------------------
TOP GOLDEN METRICS DISCOVERY
------------------------------------------------------------------------------

FROM Metric
SELECT uniques(metricName)
WHERE metricName LIKE 'newrelic.goldenmetrics.infra.postgresqlinstance.%'
SINCE 60 minutes ago
LIMIT MAX

NRQL

echo
echo "=================================================="
echo " QUERY PACK READY"
echo "=================================================="
echo
echo "Run:"
echo
echo "  chmod +x ~/platform/observability/newrelic/postgres/validation/run_nrql_queries.sh"
echo "  ~/platform/observability/newrelic/postgres/validation/run_nrql_queries.sh"
echo
echo "Copy NRQL blocks into:"
echo
echo "  New Relic -> Query your data"
echo
EOF

chmod +x ~/platform/observability/newrelic/postgres/validation/run_nrql_queries.sh

echo "[OK] NRQL query pack created"
