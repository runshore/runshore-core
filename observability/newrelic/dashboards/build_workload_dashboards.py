#!/usr/bin/env python3
"""observability/newrelic/dashboards/build_workload_dashboards.py  (dbplat-workload-dashboards)

One source for the New Relic per-database workload dashboards. Same layout as
Splunk and PMM:
  row 1: ops/sec, latency, errors/sec, connections, CPU (cores), memory (GiB)
  row 2: throughput, latency, reads vs writes
  row 3: CPU by pod, memory by pod, connections over time
New Relic gets what the database integrations report (nri-mysql, nri-postgresql,
the MongoDB exporter, nri-db for Sybase) and the container agent.
Every widget lists candidate queries; install_dashboards.py keeps the first
one that runs and has data, and shows a short note when none does (often
latency). Before a database is registered the first candidate is kept.

Run:  python3 observability/newrelic/dashboards/build_workload_dashboards.py
Writes dbplat-workload-<db>.json and dbplat-overview.json next to this file.
"""
import json, os

NS = {"mysql": "mysql", "postgres": "postgres", "mongodb": "mongodb", "sybase": "sybase"}
DOCKER = {"mysql": "mysql-assessment", "postgres": "postgres-assessment", "mongodb": "mongodb-assessment", "sybase": "sybase-assessment"}


class C:
    """One candidate: columns {alias: aggregate} from src [where], summed over facet."""
    def __init__(self, cols, src, where="", facet="", bucket="1 minute"):
        self.cols, self.src, self.where, self.facet = cols, src, where, facet
        self.bucket = bucket   # dbplat-sybase-buckets: TIMESERIES bucket (Sybase: 5 minutes)

    def _w(self):
        return (" WHERE " + self.where) if self.where else ""

    def probe(self):
        sel = ", ".join("%s AS `%s`" % (a, k) for k, a in self.cols.items())
        return "SELECT %s FROM %s%s SINCE 1 day ago" % (sel, self.src, self._w())

    def query(self, timeseries, by=""):
        ts = (" TIMESERIES " + self.bucket) if timeseries else ""
        since = "" if timeseries else " SINCE 5 minutes ago"
        if not self.facet:
            sel = ", ".join("%s AS `%s`" % (a, k) for k, a in self.cols.items())
            fac = (" FACET " + by) if by else ""
            return "SELECT %s FROM %s%s%s%s%s" % (sel, self.src, self._w(), fac, ts, since)
        inner_f = self.facet if not by or by in self.facet.split(", ") else by + ", " + self.facet
        inner = ", ".join("%s AS `_%s`" % (a, k) for k, a in self.cols.items())
        outer = ", ".join("sum(`_%s`) AS `%s`" % (k, k) for k in self.cols)
        fac = (" FACET " + by) if by else ""
        return ("SELECT %s FROM (SELECT %s FROM %s%s FACET %s%s LIMIT MAX)%s%s%s"
                % (outer, inner, self.src, self._w(), inner_f, ts, fac, ts, since))


def cands(lst, timeseries, by=""):
    return [{"nrql": c.query(timeseries, by), "probe": c.probe()} for c in lst]


def spec(db):
    if db == "mysql":
        S, F = "MysqlSample", "entityName"
        m = {"up": "SELECT count(*) FROM MysqlSample SINCE 1 day ago",
             "ops": [C({"ops_per_sec": "average(`query.queriesPerSecond`)"}, S, "", F),
                     C({"ops_per_sec": "average(`query.questionsPerSecond`)"}, S, "", F)],
             "lat": [],
             "err": [C({"errors_per_sec": "average(`net.abortedClientsPerSecond`) + average(`net.abortedConnectsPerSecond`)"}, S, "", F)],
             "conn": [C({"connections": "average(`net.threadsConnected`)"}, S, "", F)],
             "rw": [C({"reads": "average(`query.comSelectPerSecond`)",
                       "writes": "average(`query.comInsertPerSecond`) + average(`query.comUpdatePerSecond`) + average(`query.comDeletePerSecond`)"}, S, "", F)]}
    elif db == "postgres":
        S, F = "PostgresqlDatabaseSample", "entityName"  # dbplat-nr-full-overview: nri-postgresql has no "database" attribute
        m = {"up": "SELECT count(*) FROM PostgresqlDatabaseSample SINCE 1 day ago",
             "ops": [C({"ops_per_sec": "average(`db.commitsPerSecond`) + average(`db.rollbacksPerSecond`)"}, S, "", F)],
             "lat": [],
             "err": [C({"errors_per_sec": "average(`db.rollbacksPerSecond`)"}, S, "", F)],
             "conn": [C({"connections": "average(`db.connections`)"}, S, "", F)],
             "rw": [C({"reads": "average(`db.rowsFetchedPerSecond`)",
                       "writes": "average(`db.rowsInsertedPerSecond`) + average(`db.rowsUpdatedPerSecond`) + average(`db.rowsDeletedPerSecond`)"}, S, "", F),
                    C({"reads": "average(`db.rowsReturnedPerSecond`)",
                       "writes": "average(`db.rowsInsertedPerSecond`) + average(`db.rowsUpdatedPerSecond`) + average(`db.rowsDeletedPerSecond`)"}, S, "", F)]}
    elif db == "mongodb":
        # dbplat-mongo-primary: the exporter reads the PRIMARY (--no-mongodb.direct-connect) and New Relic
        # stores its counters as running totals (gauges). So: derivative() per series, primary only
        # (rs_state 1), then summed. getmore/command left out (replication and heartbeats, not the app).
        S, P = "Metric", "rs_state = '1'"
        OPS = "derivative(mongodb_ss_opcounters, 1 second)"
        OPW = P + " AND metricName = 'mongodb_ss_opcounters' AND legacy_op_type IN ('insert', 'query', 'update', 'delete')"
        m = {"up": "SELECT count(*) FROM Metric WHERE metricName = 'mongodb_up' SINCE 1 day ago",
             "ops": [C({"ops_per_sec": OPS}, S, OPW, "legacy_op_type")],
             "lat": [C({"write_latency_ms": "derivative(mongodb_ss_opLatencies_latency, 1 second) / derivative(mongodb_ss_opLatencies_ops, 1 second) / 1000"},
                       S, P + " AND op_type = 'writes'")],
             "err": [C({"errors_per_sec": "derivative(mongodb_ss_asserts, 1 second)"}, S,
                       P + " AND metricName = 'mongodb_ss_asserts' AND assert_type IS NOT NULL", "assert_type")],
             "conn": [C({"connections": "average(mongodb_ss_connections)"}, S, "conn_type = 'current'", "instance"),
                      C({"connections": "average(mongodb_ss_connections)"}, S, "conn_type = 'current'")],
             "rw": [C({"reads": "filter(" + OPS + ", WHERE legacy_op_type = 'query')",
                       "writes": "filter(" + OPS + ", WHERE legacy_op_type IN ('insert', 'update', 'delete'))"}, S, OPW, "legacy_op_type")]}
    else:  # sybase (nri-db: one SYBASE event per row of each MDA query; queryName says which)
        # dbplat-sybase-dashboards (14 Nov): names checked against New Relic -- nri-db sends them in
        # lowercase (transactions, not Transactions), and every query shares the SYBASE event type,
        # so each chart picks its query's rows. monState counters are running totals: derivative().
        S, MS = "SYBASE", "queryName = 'monState'"
        # dbplat-sybase-buckets: nri-db samples about once a minute and derivative() needs two samples
        # in a bucket, so Sybase rate charts use 5-minute buckets (1-minute buckets stayed empty).
        B = "5 minutes"
        m = {"up": "SELECT count(*) FROM SYBASE SINCE 1 day ago",
             "ops": [C({"ops_per_sec": "derivative(transactions, 1 second)"}, S, MS, bucket=B)],
             "lat": [],
             "err": [C({"errors_per_sec": "derivative(numdeadlocks, 1 second) + derivative(rollbacks, 1 second)"}, S, MS, bucket=B),
                     C({"errors_per_sec": "derivative(numdeadlocks, 1 second)"}, S, MS, bucket=B)],
             "conn": [C({"connections": "latest(connections)"}, S, MS, bucket=B)],
             "rw": [C({"reads": "derivative(selects, 1 second)",
                       "writes": "derivative(inserts, 1 second) + derivative(updates, 1 second) + derivative(deletes, 1 second)"}, S, MS, bucket=B),
                    C({"reads": "derivative(logicalreads, 1 second)", "writes": "derivative(physicalwrites, 1 second)"}, S, MS, bucket=B)]}
    # dbplat-more-panels (14 Nov): cache hit % and slow queries for every database, on the names each
    # integration really sends; an empty list = not collected by New Relic for that database (a note).
    hit = {"mysql": [C({"cache_hit_pct": "100 - 100 * average(`db.innodb.bufferPoolReadsPerSecond`) / average(`db.innodb.bufferPoolReadRequestsPerSecond`)"}, "MysqlSample")],
           "postgres": [C({"cache_hit_pct": "100 * average(`db.bufferHitsPerSecond`) / (average(`db.bufferHitsPerSecond`) + average(`db.readsPerSecond`))"}, "PostgresqlDatabaseSample")],
           "mongodb": [],   # the MongoDB exporter sends no cache hit/miss counters
           "sybase": [C({"cache_hit_pct": "100 - 100 * derivative(physicalreads, 1 second) / derivative(cachesearches, 1 second)"},
                        "SYBASE", "queryName = 'monDataCache'", bucket="5 minutes")]}
    slow = {"mysql": [C({"slow_per_sec": "average(`query.slowQueriesPerSecond`)"}, "MysqlSample", "", "entityName")],
            "postgres": [],  # dbplat-mysql-extended: PostgresSlowQueries not received (checked 14 Nov) -> not collected
            "mongodb": [],   # the MongoDB exporter sends no per-query data
            "sybase": []}    # step B: monCachedStatement
    m["hit"], m["slow"] = hit[db], slow[db]
    k8s = "namespaceName = '%s'" % NS[db]
    dock = "name LIKE '%s%%'" % DOCKER[db]
    m["cpu"] = [C({"cores": "average(cpuUsedCores)"}, "K8sContainerSample", k8s, "podName, containerName"),
                C({"cores": "average(cpuUsedCores)"}, "ContainerSample", dock, "name")]
    m["mem_gib"] = [C({"gib": "average(memoryWorkingSetBytes) / 1073741824"}, "K8sContainerSample", k8s, "podName, containerName"),
                    C({"gib": "average(memoryUsageBytes) / 1073741824"}, "ContainerSample", dock, "name")]
    m["cpu_by"] = ("podName", "name")
    m["mem_mib"] = [C({"mib": "average(memoryWorkingSetBytes) / 1048576"}, "K8sContainerSample", k8s, "podName, containerName"),
                    C({"mib": "average(memoryUsageBytes) / 1048576"}, "ContainerSample", dock, "name")]
    return m

TITLES = {"mysql": "MySQL", "postgres": "PostgreSQL", "mongodb": "MongoDB", "sybase": "Sybase ASE"}

def w(title, viz, col, row, width, height, candidates):
    return {"title": title, "viz": viz, "column": col, "row": row, "width": width, "height": height,
            "candidates": candidates}

def by_pod(lst):
    out = []
    for c, by in zip(lst, ("podName", "name")):
        out.append({"nrql": c.query(True, by), "probe": c.probe()})
    return out

def workload(db):
    m = spec(db)
    W = [
        w("Ops/sec now", "viz.billboard", 1, 1, 2, 3, cands(m["ops"], False)),
        w("Latency now (ms)", "viz.billboard", 3, 1, 2, 3, cands(m["lat"], False)),
        w("Errors/sec now", "viz.billboard", 5, 1, 2, 3, cands(m["err"], False)),
        w("Connections now", "viz.billboard", 7, 1, 2, 3, cands(m["conn"], False)),
        w("CPU now (cores)", "viz.billboard", 9, 1, 2, 3, cands(m["cpu"], False)),
        w("Memory now (GiB)", "viz.billboard", 11, 1, 2, 3, cands(m["mem_gib"], False)),
        w("Throughput (ops/sec)", "viz.line", 1, 4, 4, 3, cands(m["ops"], True)),
        w("Latency (ms)", "viz.line", 5, 4, 4, 3, cands(m["lat"], True)),
        w("Reads and writes per second (all nodes)", "viz.line", 9, 4, 4, 3, cands(m["rw"], True)),
        w("CPU by pod (cores)", "viz.line", 1, 7, 4, 3, by_pod(m["cpu"])),
        w("Memory by pod (MiB)", "viz.line", 5, 7, 4, 3, by_pod(m["mem_mib"])),
        w("Connections over time", "viz.line", 9, 7, 4, 3, cands(m["conn"], True)),
        w("Cache hit (%)", "viz.line", 1, 10, 6, 3, cands(m["hit"], True)),   # dbplat-more-panels
        w("Slow queries", "viz.line", 7, 10, 6, 3, cands(m["slow"], True)),
    ]
    return {"name": "Workload - " + TITLES[db], "database": db, "label": TITLES[db], "up": m["up"],
            "description": "Same layout for every database (dbplat-workload-dashboards). Built by observability/newrelic/dashboards/build_workload_dashboards.py.",
            "pages": [{"name": "Workload", "widgets": W}]}

def overview():
    W, col = [], 1
    for db in ("mysql", "postgres", "mongodb", "sybase"):
        b = w(TITLES[db] + " ops/sec now", "viz.billboard", col, 1, 3, 3, cands(spec(db)["ops"], False))
        b["up"], b["label"] = spec(db)["up"], TITLES[db]   # judged by that database's own data
        W.append(b)
        col += 3
    cpu = C({"cores": "average(cpuUsedCores)"}, "K8sContainerSample",
            "namespaceName IN ('mysql', 'postgres', 'mongodb', 'sybase')", "namespaceName, podName, containerName")
    mem = C({"gib": "average(memoryWorkingSetBytes) / 1073741824"}, "K8sContainerSample",
            "namespaceName IN ('mysql', 'postgres', 'mongodb', 'sybase')", "namespaceName, podName, containerName")
    W.append(w("CPU by database (cores)", "viz.line", 1, 4, 6, 3, [{"nrql": cpu.query(True, "namespaceName"), "probe": cpu.probe()}]))
    W.append(w("Memory by database (GiB)", "viz.line", 7, 4, 6, 3, [{"nrql": mem.query(True, "namespaceName"), "probe": mem.probe()}]))
    return {"name": "Database platform - overview", "database": "*", "label": "all databases", "up": "",
            "description": "All databases (dbplat-workload-dashboards).", "pages": [{"name": "Overview", "widgets": W}]}

def main():
    here = os.path.dirname(os.path.abspath(__file__))
    out = {"dbplat-overview.json": overview()}
    for db in ("mysql", "postgres", "mongodb", "sybase"):
        out["dbplat-workload-%s.json" % db] = workload(db)
    for name, d in out.items():
        with open(os.path.join(here, name), "w") as fh:
            json.dump(d, fh, indent=1)
            fh.write("\n")
        print("wrote", os.path.relpath(os.path.join(here, name)))

if __name__ == "__main__":
    main()
