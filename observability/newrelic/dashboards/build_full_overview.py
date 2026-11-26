#!/usr/bin/env python3
"""observability/newrelic/dashboards/build_full_overview.py  (dbplat-nr-full-overview)

Writes dbplat-full-overview.json: "Database platform - full overview", 4 pages
(Overview, PostgreSQL, MySQL, Kubernetes), more detail than the per-database
workload dashboards (cache hit %, deadlocks, temp files, buffer pool, pod
status, restarts...). Same spec format as build_workload_dashboards.py, so
install_dashboards.py creates/updates it on every New Relic DEPLOY.

Field names are the ones New Relic receives from nri-postgresql (keyset of
PostgresqlDatabaseSample), nri-mysql (MysqlSample) and the Kubernetes agent.
PostgreSQL has no "database" attribute: the database is entityName 'database:<db>'.
"""
import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
PG = "FROM PostgresqlDatabaseSample"
MY = "FROM MysqlSample"
SY = "FROM SYBASE WHERE queryName = "   # dbplat-sybase-dashboards: + the nri-db query name, e.g. SY + "'monState'"
DBNS = "namespaceName IN ('mysql','postgres','mongodb','sybase')"
UP = {"pg": "SELECT count(*) FROM PostgresqlDatabaseSample SINCE 1 day ago",
      "my": "SELECT count(*) FROM MysqlSample SINCE 1 day ago",
      "k8s": "SELECT count(*) FROM K8sContainerSample SINCE 1 day ago",
      "sy": "SELECT count(*) FROM SYBASE SINCE 1 day ago",
      "mg": "SELECT count(*) FROM Metric WHERE metricName = 'mongodb_up' SINCE 1 day ago"}
LABEL = {"pg": "PostgreSQL", "my": "MySQL", "k8s": "Kubernetes", "sy": "Sybase ASE", "mg": "MongoDB"}


def probe_of(q):
    """Same SELECT, no TIMESERIES/FACET/LIMIT, over a day: has numbers only if the fields exist."""
    q = re.sub(r" TIMESERIES( \d+ (second|minute|hour|day)s?)?\b", "", q)   # dbplat-sybase-buckets: and its bucket
    q = re.sub(r" FACET [^S]+?(?= SINCE| LIMIT|$)", "", q)
    q = re.sub(r" LIMIT \d+", "", q)
    return re.sub(r" SINCE .*$", "", q) + " SINCE 1 day ago"


def w(src, title, viz, q, col, row, width=4, height=3, probe=None):
    return {"title": title, "viz": "viz." + viz, "column": col, "row": row, "width": width, "height": height,
            "label": LABEL[src], "up": UP[src], "candidates": [{"nrql": q, "probe": probe or probe_of(q)}]}


overview = [
    w("pg", "PostgreSQL commits/s", "billboard", f"SELECT average(`db.commitsPerSecond`) AS 'Commits/s' {PG} SINCE 5 minutes ago", 1, 1, 3),
    w("pg", "PostgreSQL connections", "billboard", f"SELECT latest(`db.connections`) AS 'Connections', latest(`db.maxconnections`) AS 'Max' {PG} SINCE 5 minutes ago", 4, 1, 3),
    w("my", "MySQL connections", "billboard", f"SELECT latest(`net.threadsConnected`) AS 'Connected', latest(`net.threadsRunning`) AS 'Running' {MY} SINCE 5 minutes ago", 7, 1, 3),
    w("k8s", "Database pods not running", "billboard", f"SELECT uniqueCount(podName) AS 'Pods not Running' FROM K8sPodSample WHERE {DBNS} AND status != 'Running' SINCE 5 minutes ago", 10, 1, 3,
      probe="SELECT count(*) FROM K8sPodSample SINCE 1 day ago"),
    w("k8s", "Database CPU by namespace (cores)", "line", f"SELECT sum(cpuUsedCores) FROM K8sContainerSample WHERE {DBNS} FACET namespaceName TIMESERIES SINCE 1 hour ago", 1, 4, 6),
    w("k8s", "Database memory by namespace (MiB)", "line", f"SELECT sum(memoryWorkingSetBytes)/1048576 FROM K8sContainerSample WHERE {DBNS} FACET namespaceName TIMESERIES SINCE 1 hour ago", 7, 4, 6),
    w("k8s", "Node CPU used vs allocatable (cores)", "line", "SELECT average(cpuUsedCores) AS 'Used', average(allocatableCpuCores) AS 'Allocatable' FROM K8sNodeSample TIMESERIES SINCE 1 hour ago", 1, 7, 6),
    w("k8s", "Node memory used vs allocatable (GiB)", "line", "SELECT average(memoryWorkingSetBytes)/1073741824 AS 'Used', average(allocatableMemoryBytes)/1073741824 AS 'Allocatable' FROM K8sNodeSample TIMESERIES SINCE 1 hour ago", 7, 7, 6),
]
pg = [
    w("pg", "Transactions/s", "line", f"SELECT average(`db.commitsPerSecond`) AS 'Commits/s', average(`db.rollbacksPerSecond`) AS 'Rollbacks/s' {PG} FACET entityName TIMESERIES SINCE 1 hour ago", 1, 1, 6),
    w("pg", "Rollback ratio (%)", "billboard", f"SELECT 100 * average(`db.rollbacksPerSecond`) / (average(`db.commitsPerSecond`) + average(`db.rollbacksPerSecond`)) AS 'Rollback %' {PG} SINCE 15 minutes ago", 7, 1, 3),
    w("pg", "Cache hit ratio (%)", "billboard", f"SELECT 100 * average(`db.bufferHitsPerSecond`) / (average(`db.bufferHitsPerSecond`) + average(`db.readsPerSecond`)) AS 'Cache hit %' {PG} SINCE 15 minutes ago", 10, 1, 3),
    w("pg", "Row activity/s", "area", f"SELECT average(`db.rowsReturnedPerSecond`) AS 'Returned', average(`db.rowsFetchedPerSecond`) AS 'Fetched', average(`db.rowsInsertedPerSecond`) AS 'Inserted', average(`db.rowsUpdatedPerSecond`) AS 'Updated', average(`db.rowsDeletedPerSecond`) AS 'Deleted' {PG} TIMESERIES SINCE 1 hour ago", 1, 4, 6),
    w("pg", "Connections vs max", "line", f"SELECT latest(`db.connections`) AS 'Connections', latest(`db.maxconnections`) AS 'Max connections' {PG} TIMESERIES SINCE 1 hour ago", 7, 4, 6),
    w("pg", "Buffer hits vs disk reads (/s)", "line", f"SELECT average(`db.bufferHitsPerSecond`) AS 'From memory', average(`db.readsPerSecond`) AS 'From disk' {PG} TIMESERIES SINCE 1 hour ago", 1, 7, 6),
    w("pg", "Disk read/write time (ms per s)", "line", f"SELECT average(`db.readTimeInMillisecondsPerSecond`) AS 'Read ms/s', average(`db.writeTimeInMillisecondsPerSecond`) AS 'Write ms/s' {PG} TIMESERIES SINCE 1 hour ago", 7, 7, 6),
    w("pg", "Deadlocks and conflicts (/s)", "line", f"SELECT average(`db.deadlocksPerSecond`) AS 'Deadlocks', average(`db.conflicts.locksPerSecond`) AS 'Lock conflicts', average(`db.conflicts.snapshotPerSecond`) AS 'Snapshot conflicts' {PG} TIMESERIES SINCE 1 hour ago", 1, 10, 6),
    w("pg", "Temp files (spills to disk)", "line", f"SELECT average(`db.tempFilesCreatedPerSecond`) AS 'Temp files/s', average(`db.tempWrittenInBytesPerSecond`)/1024 AS 'Temp KiB/s' {PG} TIMESERIES SINCE 1 hour ago", 7, 10, 6),
    w("k8s", "CPU by PostgreSQL pod (cores)", "line", "SELECT sum(cpuUsedCores) FROM K8sContainerSample WHERE namespaceName = 'postgres' FACET podName TIMESERIES SINCE 1 hour ago", 1, 13, 6),
    w("k8s", "Memory by PostgreSQL pod (MiB)", "line", "SELECT sum(memoryWorkingSetBytes)/1048576 FROM K8sContainerSample WHERE namespaceName = 'postgres' FACET podName TIMESERIES SINCE 1 hour ago", 7, 13, 6),
]
my = [
    w("my", "Connections", "line", f"SELECT latest(`net.threadsConnected`) AS 'Connected', latest(`net.threadsRunning`) AS 'Running', latest(`net.maxUsedConnections`) AS 'Max used' {MY} TIMESERIES SINCE 1 hour ago", 1, 1, 6),
    w("my", "Queries/s", "line", f"SELECT average(`query.queriesPerSecond`) AS 'Queries/s', average(`query.questionsPerSecond`) AS 'Questions/s', average(`query.slowQueriesPerSecond`) AS 'Slow/s' {MY} TIMESERIES SINCE 1 hour ago", 7, 1, 6),
    w("my", "Statements by type (/s)", "area", f"SELECT average(`query.comSelectPerSecond`) AS 'SELECT', average(`query.comInsertPerSecond`) AS 'INSERT', average(`query.comUpdatePerSecond`) AS 'UPDATE', average(`query.comDeletePerSecond`) AS 'DELETE', average(`query.comCommitPerSecond`) AS 'COMMIT' {MY} TIMESERIES SINCE 1 hour ago", 1, 4, 6),
    w("my", "InnoDB buffer pool used (%)", "line", f"SELECT 100 * latest(`db.innodb.bufferPoolPagesData`) / latest(`db.innodb.bufferPoolPagesTotal`) AS 'Used %' {MY} TIMESERIES SINCE 1 hour ago", 7, 4, 6),
    w("my", "Row locks", "line", f"SELECT latest(`db.innodb.rowLockCurrentWaits`) AS 'Waiting now', average(`db.innodb.rowLockWaitsPerSecond`) AS 'Waits/s' {MY} TIMESERIES SINCE 1 hour ago", 1, 7, 6),
    w("my", "Network and aborted connects", "line", f"SELECT average(`net.bytesReceivedPerSecond`) AS 'In B/s', average(`net.bytesSentPerSecond`) AS 'Out B/s', average(`net.abortedConnectsPerSecond`) AS 'Aborted/s' {MY} TIMESERIES SINCE 1 hour ago", 7, 7, 6),
    w("k8s", "CPU by MySQL pod (cores)", "line", "SELECT sum(cpuUsedCores) FROM K8sContainerSample WHERE namespaceName = 'mysql' FACET podName TIMESERIES SINCE 1 hour ago", 1, 10, 6),
    w("k8s", "Memory by MySQL pod (MiB)", "line", "SELECT sum(memoryWorkingSetBytes)/1048576 FROM K8sContainerSample WHERE namespaceName = 'mysql' FACET podName TIMESERIES SINCE 1 hour ago", 7, 10, 6),
]
# dbplat-sybase-dashboards: Sybase ASE in the same detail. nri-db sends each MDA table row as a
# SYBASE event (lowercase column names; queryName = the table). Counters are running totals since
# ASE started, so rates use derivative() and "in the last 15 minutes" uses max - min.
ST, DC = SY + "'monState'", SY + "'monDataCache'"
# dbplat-sybase-buckets: 5-minute buckets (nri-db samples about once a minute)
sy = [
    w("sy", "Transactions/s (15 min)", "billboard", f"SELECT derivative(transactions, 1 second) AS 'Transactions/s', derivative(rollbacks, 1 second) AS 'Rollbacks/s' {ST} SINCE 15 minutes ago", 1, 1, 3),
    w("sy", "Connections", "billboard", f"SELECT latest(connections) AS 'Connections' {ST} SINCE 5 minutes ago", 4, 1, 3),
    w("sy", "Data cache hit (%)", "billboard", f"SELECT 100 - 100 * derivative(physicalreads, 1 second) / derivative(cachesearches, 1 second) AS 'Cache hit %' {DC} SINCE 15 minutes ago", 7, 1, 3),
    w("sy", "Deadlocks and lock waits (15 min)", "billboard", f"SELECT max(numdeadlocks) - min(numdeadlocks) AS 'Deadlocks', max(lockwaits) - min(lockwaits) AS 'Lock waits' {ST} SINCE 15 minutes ago", 10, 1, 3),
    w("sy", "Transactions and rollbacks (/s)", "line", f"SELECT derivative(transactions, 1 second) AS 'Transactions/s', derivative(rollbacks, 1 second) AS 'Rollbacks/s' {ST} TIMESERIES 5 minutes SINCE 3 hours ago", 1, 4, 6),
    w("sy", "Statements by type (/s)", "area", f"SELECT derivative(selects, 1 second) AS 'SELECT', derivative(inserts, 1 second) AS 'INSERT', derivative(updates, 1 second) AS 'UPDATE', derivative(deletes, 1 second) AS 'DELETE' {ST} TIMESERIES 5 minutes SINCE 3 hours ago", 7, 4, 6),
    w("sy", "Data cache: searches vs disk reads (/s)", "line", f"SELECT derivative(cachesearches, 1 second) AS 'Searches', derivative(physicalreads, 1 second) AS 'Disk reads' {DC} TIMESERIES 5 minutes SINCE 3 hours ago", 1, 7, 6),
    w("sy", "Data cache hit (%) over time", "line", f"SELECT 100 - 100 * derivative(physicalreads, 1 second) / derivative(cachesearches, 1 second) AS 'Cache hit %' {DC} TIMESERIES 5 minutes SINCE 3 hours ago", 7, 7, 6),
    w("sy", "Locks held by type (per sample)", "line", f"SELECT count(*) {SY}'monLocks' FACET locktype TIMESERIES 5 minutes SINCE 3 hours ago", 1, 10, 6),
    w("sy", "Blocked sessions", "line", f"SELECT uniqueCount(spid) AS 'Blocked sessions' {SY}'monLocks' AND blockedby > 0 TIMESERIES 5 minutes SINCE 3 hours ago", 7, 10, 6,
      probe="SELECT count(*) FROM SYBASE WHERE queryName = 'monLocks' SINCE 1 day ago"),
    w("sy", "Top sessions by CPU (last 5 min)", "table", f"SELECT latest(cputime) AS 'CPU ms', latest(waittime) AS 'Wait ms', latest(logicalreads) AS 'Logical reads', latest(physicalreads) AS 'Physical reads' {SY}'monProcessActivity' FACET spid SINCE 5 minutes ago LIMIT 10", 1, 13, 6),
    w("sy", "Most read tables (last 5 min)", "table", f"SELECT max(logicalreads) AS 'Logical reads', max(physicalreads) AS 'Physical reads' {SY}'monProcessObject' FACET dbname, objectname SINCE 5 minutes ago LIMIT 10", 7, 13, 6),
    w("sy", "Network (KiB/s)", "line", f"SELECT derivative(bytessent, 1 second) / 1024 AS 'Sent', derivative(bytesreceived, 1 second) / 1024 AS 'Received' {SY}'monNetworkIO' TIMESERIES 5 minutes SINCE 3 hours ago", 1, 16, 6),
    w("sy", "Engine threads busy (%)", "line", f"SELECT 100 * derivative(busyticks, 1 minute) / derivative(totalticks, 1 minute) AS 'Busy %' {SY}'monThread' FACET threadid TIMESERIES 5 minutes SINCE 3 hours ago", 7, 16, 6),
    w("sy", "Statement cache hit (%)", "line", f"SELECT 100 * derivative(hitcount, 1 minute) / derivative(numsearches, 1 minute) AS 'Hit %', latest(numstatements) AS 'Cached statements' {SY}'monStatementCache' TIMESERIES 5 minutes SINCE 3 hours ago", 1, 19, 6),
    w("sy", "tempdb activity (/s)", "line", f"SELECT derivative(logicalreads, 1 second) AS 'Logical reads', derivative(pageswritten, 1 second) AS 'Pages written' {SY}'monTempdbActivity' FACET dbname TIMESERIES 5 minutes SINCE 3 hours ago", 7, 19, 6),
    w("sy", "Time per server operation (ms/s)", "line", f"SELECT derivative(executiontime, 1 second) {SY}'monSysExecutionTime' FACET operationname TIMESERIES 5 minutes SINCE 3 hours ago", 1, 22, 12),
    w("k8s", "CPU by Sybase pod (cores)", "line", "SELECT sum(cpuUsedCores) FROM K8sContainerSample WHERE namespaceName = 'sybase' FACET podName TIMESERIES 5 minutes SINCE 3 hours ago", 1, 25, 6),
    w("k8s", "Memory by Sybase pod (MiB)", "line", "SELECT sum(memoryWorkingSetBytes)/1048576 FROM K8sContainerSample WHERE namespaceName = 'sybase' FACET podName TIMESERIES 5 minutes SINCE 3 hours ago", 7, 25, 6),
]
# dbplat-more-dashboards: MongoDB in the same detail, on the metric names New Relic really receives
# from the MongoDB exporter (Metric, mongodb_*; exported to reference/ on 14 Nov). The exporter reads
# the PRIMARY (rs_state 1); its counters are running totals, so rates use derivative() per series.
MG, P = "FROM Metric WHERE", "rs_state = '1'"
OPS = "metricName = 'mongodb_ss_opcounters' AND " + P + " AND legacy_op_type IN ('insert', 'query', 'update', 'delete')"
mg = [
    w("mg", "Operations/s (15 min)", "billboard", f"SELECT sum(`ops`) AS 'Ops/s' FROM (SELECT derivative(mongodb_ss_opcounters, 1 second) AS 'ops' {MG} {OPS} FACET legacy_op_type LIMIT MAX) SINCE 15 minutes ago", 1, 1, 3,
      probe=f"SELECT latest(mongodb_ss_opcounters) {MG} {OPS} SINCE 1 day ago"),
    w("mg", "Connections now", "billboard", f"SELECT latest(mongodb_ss_connections) AS 'Connections' {MG} conn_type = 'current' AND {P} SINCE 5 minutes ago", 4, 1, 3),
    w("mg", "WiredTiger cache used (%)", "billboard", f"SELECT 100 * latest(mongodb_ss_wt_cache_bytes_currently_in_the_cache) / latest(mongodb_ss_wt_cache_maximum_bytes_configured) AS 'Cache used %' {MG} {P} SINCE 5 minutes ago", 7, 1, 3),
    w("mg", "Asserts (15 min)", "billboard", f"SELECT max(mongodb_ss_asserts) - min(mongodb_ss_asserts) AS 'Asserts' {MG} metricName = 'mongodb_ss_asserts' AND {P} FACET assert_type SINCE 15 minutes ago", 10, 1, 3),
    w("mg", "Operations by type (/s)", "line", f"SELECT derivative(mongodb_ss_opcounters, 1 second) {MG} {OPS} FACET legacy_op_type TIMESERIES SINCE 1 hour ago", 1, 4, 6),
    w("mg", "Latency by operation (ms)", "line", f"SELECT derivative(mongodb_ss_opLatencies_latency, 1 second) / derivative(mongodb_ss_opLatencies_ops, 1 second) / 1000 {MG} {P} FACET op_type TIMESERIES SINCE 1 hour ago", 7, 4, 6),
    w("mg", "Connections", "line", f"SELECT latest(mongodb_ss_connections) {MG} metricName = 'mongodb_ss_connections' AND {P} FACET conn_type TIMESERIES SINCE 1 hour ago", 1, 7, 6),
    w("mg", "Queued and active clients (max)", "line", f"SELECT max(mongodb_ss_globalLock_currentQueue) AS 'Queued', max(mongodb_ss_globalLock_activeClients_total) AS 'Active' {MG} {P} TIMESERIES SINCE 1 hour ago", 7, 7, 6),
    w("mg", "Memory (MiB)", "line", f"SELECT latest(mongodb_ss_mem_resident) AS 'Resident', latest(mongodb_ss_mem_virtual) AS 'Virtual' {MG} {P} TIMESERIES SINCE 1 hour ago", 1, 10, 6),
    w("mg", "WiredTiger cache (MiB)", "line", f"SELECT latest(mongodb_ss_wt_cache_bytes_currently_in_the_cache) / 1048576 AS 'In cache', latest(mongodb_ss_wt_cache_maximum_bytes_configured) / 1048576 AS 'Configured max' {MG} {P} TIMESERIES SINCE 1 hour ago", 7, 10, 6),
    w("mg", "Network (KiB/s)", "line", f"SELECT derivative(mongodb_ss_network_bytesIn, 1 second) / 1024 AS 'In', derivative(mongodb_ss_network_bytesOut, 1 second) / 1024 AS 'Out' {MG} {P} TIMESERIES SINCE 1 hour ago", 1, 13, 6),
    w("mg", "Replica set: lowest member health and highest ping (ms)", "line", f"SELECT min(mongodb_members_health) AS 'Lowest health (1 = OK)', max(mongodb_members_pingMs) AS 'Highest ping ms' {MG} metricName IN ('mongodb_members_health', 'mongodb_members_pingMs') TIMESERIES SINCE 1 hour ago", 7, 13, 6),
    w("mg", "Data size by database (MiB)", "bar", f"SELECT latest(mongodb_dbstats_dataSize) / 1048576 {MG} metricName = 'mongodb_dbstats_dataSize' AND {P} FACET database SINCE 10 minutes ago", 1, 16, 6),
    w("mg", "Storage and index size by database (MiB)", "bar", f"SELECT latest(mongodb_dbstats_storageSize) / 1048576 AS 'Storage', latest(mongodb_dbstats_indexSize) / 1048576 AS 'Indexes' {MG} {P} FACET database SINCE 10 minutes ago", 7, 16, 6),
    w("k8s", "CPU by MongoDB pod (cores)", "line", "SELECT sum(cpuUsedCores) FROM K8sContainerSample WHERE namespaceName = 'mongodb' FACET podName TIMESERIES SINCE 1 hour ago", 1, 19, 6),
    w("k8s", "Memory by MongoDB pod (MiB)", "line", "SELECT sum(memoryWorkingSetBytes)/1048576 FROM K8sContainerSample WHERE namespaceName = 'mongodb' FACET podName TIMESERIES SINCE 1 hour ago", 7, 19, 6),
]
k8s = [
    w("k8s", "Top pods by CPU (cores)", "bar", "SELECT latest(cpuUsedCores) FROM K8sContainerSample FACET podName SINCE 5 minutes ago LIMIT 10", 1, 1, 6),
    w("k8s", "Top pods by memory (MiB)", "bar", "SELECT latest(memoryWorkingSetBytes)/1048576 FROM K8sContainerSample FACET podName SINCE 5 minutes ago LIMIT 10", 7, 1, 6),
    w("k8s", "Pod status", "table", "SELECT latest(status) AS 'Status', latest(namespaceName) AS 'Namespace' FROM K8sPodSample FACET podName SINCE 10 minutes ago LIMIT 50", 1, 4, 6,
      probe="SELECT count(*) FROM K8sPodSample SINCE 1 day ago"),
    w("k8s", "Container restarts (last hour)", "table", "SELECT max(restartCount) - min(restartCount) AS 'Restarts', latest(namespaceName) AS 'Namespace' FROM K8sContainerSample FACET podName, containerName SINCE 1 hour ago LIMIT 20", 7, 4, 6),
    w("k8s", "Node CPU (cores)", "line", "SELECT average(cpuUsedCores) AS 'Used', average(allocatableCpuCores) AS 'Allocatable' FROM K8sNodeSample TIMESERIES SINCE 1 hour ago", 1, 7, 6),
    w("k8s", "Node memory (GiB)", "line", "SELECT average(memoryWorkingSetBytes)/1073741824 AS 'Used', average(allocatableMemoryBytes)/1073741824 AS 'Allocatable' FROM K8sNodeSample TIMESERIES SINCE 1 hour ago", 7, 7, 6),
]
spec = {"name": "Database platform - full overview", "database": "*", "label": "all databases", "up": "",
        "description": "PostgreSQL, MySQL, MongoDB, Sybase ASE and Kubernetes in detail (dbplat-nr-full-overview, dbplat-sybase-dashboards, dbplat-more-dashboards). Built by observability/newrelic/dashboards/build_full_overview.py.",
        "pages": [{"name": "Overview", "widgets": overview}, {"name": "PostgreSQL", "widgets": pg},
                  {"name": "MySQL", "widgets": my}, {"name": "MongoDB", "widgets": mg}, {"name": "Sybase ASE", "widgets": sy}, {"name": "Kubernetes", "widgets": k8s}]}

if __name__ == "__main__":
    for p in spec["pages"]:      # sanity: inside 12 columns, no overlaps, balanced quotes
        cells = set()
        for x in p["widgets"]:
            assert x["column"] + x["width"] - 1 <= 12, x["title"]
            q = x["candidates"][0]["nrql"]
            assert q.count("`") % 2 == 0 and q.count("'") % 2 == 0, x["title"]
            for c in range(x["column"], x["column"] + x["width"]):
                for r in range(x["row"], x["row"] + x["height"]):
                    assert (c, r) not in cells, ("overlap", p["name"], x["title"]); cells.add((c, r))
    out = os.path.join(HERE, "dbplat-full-overview.json")
    json.dump(spec, open(out, "w"), indent=1)
    print("wrote %s (%d pages, %d widgets)" % (os.path.basename(out), len(spec["pages"]), sum(len(p["widgets"]) for p in spec["pages"])))
