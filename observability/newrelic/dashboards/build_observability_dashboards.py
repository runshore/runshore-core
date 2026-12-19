#!/usr/bin/env python3
"""observability/newrelic/dashboards/build_observability_dashboards.py  (dbplat-more-dashboards)

Writes dbplat-observability-sybase.json: "K8s - SYBASE Database Observability (homelab-cluster)",
the Sybase twin of the hand-made K8s - MYSQL / POSTGRES / MONGODB Database Observability
dashboards (exported to reference/ on 14 Nov), on the data Sybase really sends: nri-db rows as
SYBASE events (lowercase column names; queryName = the MDA table) and the Kubernetes agent.
Database metrics first, Kubernetes for context. nri-db samples about once a minute, so rates use
derivative() over 5-minute buckets. Same spec format as build_workload_dashboards.py: installed by
install_dashboards.py (kind "observability": listed in CONNECTION INFO).

Run:  python3 observability/newrelic/dashboards/build_observability_dashboards.py
"""
import json, os, re

HERE = os.path.dirname(os.path.abspath(__file__))
UP = "SELECT count(*) FROM SYBASE SINCE 1 day ago"
K8S_UP = "SELECT count(*) FROM K8sContainerSample WHERE namespaceName = 'sybase' SINCE 1 day ago"
TS = "TIMESERIES 5 minutes SINCE 3 hours ago"


def SY(table):
    return "FROM SYBASE WHERE queryName = '%s'" % table


def probe_of(q):
    """Same SELECT without TIMESERIES/FACET/LIMIT, over a day: numbers only if the fields exist."""
    q = re.sub(r" TIMESERIES( \d+ (second|minute|hour|day)s?)?\b", "", q)
    q = re.sub(r" FACET [^S]+?(?= SINCE| LIMIT|$)", "", q)
    q = re.sub(r" LIMIT \d+", "", q)
    return re.sub(r" SINCE .*$", "", q) + " SINCE 1 day ago"


def w(title, viz, q, col, row, width, height=3, k8s=False, probe=None):
    return {"title": title, "viz": "viz." + viz, "column": col, "row": row, "width": width, "height": height,
            "label": "Kubernetes" if k8s else "Sybase ASE", "up": K8S_UP if k8s else UP,
            "candidates": [{"nrql": q, "probe": probe or probe_of(q)}]}


K = "FROM K8sContainerSample WHERE namespaceName = 'sybase'"
W = [
    # Database: headline numbers
    w("Connections now", "billboard", f"SELECT latest(connections) AS 'Connections' {SY('monState')} SINCE 5 minutes ago", 1, 1, 3),
    w("Transactions/s (15 min)", "billboard", f"SELECT derivative(transactions, 1 second) AS 'Transactions/s', derivative(rollbacks, 1 second) AS 'Rollbacks/s' {SY('monState')} SINCE 15 minutes ago", 4, 1, 3),
    w("Data cache hit (%)", "billboard", f"SELECT 100 - 100 * derivative(physicalreads, 1 second) / derivative(cachesearches, 1 second) AS 'Cache hit %' {SY('monDataCache')} SINCE 15 minutes ago", 7, 1, 3),
    w("Deadlocks and lock waits (15 min)", "billboard", f"SELECT max(numdeadlocks) - min(numdeadlocks) AS 'Deadlocks', max(lockwaits) - min(lockwaits) AS 'Lock waits' {SY('monState')} SINCE 15 minutes ago", 10, 1, 3),
    # Database: activity
    w("Connections monitoring", "line", f"SELECT latest(connections) AS 'Connections' {SY('monState')} {TS}", 1, 4, 6),
    w("Failed transactions (rollbacks/min)", "line", f"SELECT derivative(rollbacks, 1 minute) AS 'Rollbacks/min' {SY('monState')} {TS}", 7, 4, 6),
    w("Detect heavy query load (statements/min)", "line", f"SELECT derivative(selects, 1 minute) AS 'SELECT', derivative(inserts, 1 minute) AS 'INSERT', derivative(updates, 1 minute) AS 'UPDATE', derivative(deletes, 1 minute) AS 'DELETE' {SY('monState')} {TS}", 1, 7, 6),
    w("Table scans vs index access (/min)", "line", f"SELECT derivative(tableaccesses, 1 minute) AS 'Table accesses (scans)', derivative(indexaccesses, 1 minute) AS 'Index accesses' {SY('monState')} {TS}", 7, 7, 6),
    w("Data cache hit (%) over time", "line", f"SELECT 100 - 100 * derivative(physicalreads, 1 second) / derivative(cachesearches, 1 second) AS 'Cache hit %' {SY('monDataCache')} {TS}", 1, 10, 6),
    w("Transaction log flushes (/min)", "line", f"SELECT derivative(ulcflushes, 1 minute) AS 'ULC flushes', derivative(ulcflushfull, 1 minute) AS 'ULC full flushes' {SY('monState')} {TS}", 7, 10, 6),
    # Database: contention and who is doing what
    w("Locks held by type (per sample)", "line", f"SELECT count(*) {SY('monLocks')} FACET locktype {TS}", 1, 13, 6),
    w("Blocked sessions", "line", f"SELECT uniqueCount(spid) AS 'Blocked sessions' {SY('monLocks')} AND blockedby > 0 {TS}", 7, 13, 6,
      probe="SELECT count(*) FROM SYBASE WHERE queryName = 'monLocks' SINCE 1 day ago"),
    w("Top sessions by CPU (last 5 min)", "table", f"SELECT latest(cputime) AS 'CPU ms', latest(waittime) AS 'Wait ms', latest(logicalreads) AS 'Logical reads', latest(physicalreads) AS 'Physical reads' {SY('monProcessActivity')} FACET spid SINCE 5 minutes ago LIMIT 10", 1, 16, 6),
    w("Most read tables (last 5 min)", "table", f"SELECT max(logicalreads) AS 'Logical reads', max(physicalreads) AS 'Physical reads' {SY('monProcessObject')} FACET dbname, objectname SINCE 5 minutes ago LIMIT 10", 7, 16, 6),
    w("Engine threads busy (%)", "line", f"SELECT 100 * derivative(busyticks, 1 minute) / derivative(totalticks, 1 minute) AS 'Busy %' {SY('monThread')} FACET threadid {TS}", 1, 19, 6),
    w("Network (KiB/s)", "line", f"SELECT derivative(bytessent, 1 second) / 1024 AS 'Sent', derivative(bytesreceived, 1 second) / 1024 AS 'Received' {SY('monNetworkIO')} {TS}", 7, 19, 6),
    w("tempdb activity (/s)", "line", f"SELECT derivative(logicalreads, 1 second) AS 'Logical reads', derivative(pageswritten, 1 second) AS 'Pages written' {SY('monTempdbActivity')} FACET dbname {TS}", 1, 22, 6),
    w("Time per server operation (ms/s)", "line", f"SELECT derivative(executiontime, 1 second) {SY('monSysExecutionTime')} FACET operationname {TS}", 7, 22, 6),
    # Kubernetes: the pods behind it
    w("Pod CPU usage (cores)", "line", f"SELECT average(cpuUsedCores) {K} FACET podName {TS}", 1, 25, 3, k8s=True),
    w("Pod memory usage (MiB)", "line", f"SELECT average(memoryWorkingSetBytes) / 1048576 {K} FACET podName {TS}", 4, 25, 3, k8s=True),
    w("Pod restarts (last day)", "bar", f"SELECT max(restartCount) {K} FACET podName SINCE 1 day ago", 7, 25, 3, k8s=True),
    w("Pod status", "table", "SELECT latest(status) AS 'Status' FROM K8sPodSample WHERE namespaceName = 'sybase' FACET podName SINCE 10 minutes ago", 10, 25, 3, k8s=True,
      probe="SELECT count(*) FROM K8sPodSample WHERE namespaceName = 'sybase' SINCE 1 day ago"),
    w("Kubernetes (resource pressure)", "billboard", f"SELECT average(cpuUsedCores) AS 'cores' {K} FACET podName SINCE 5 minutes ago LIMIT 10", 1, 28, 6, k8s=True),
    w("Pod CPU (top consumers, all namespaces)", "bar", "SELECT average(cpuUsedCores) FROM K8sContainerSample FACET podName SINCE 5 minutes ago LIMIT 10", 7, 28, 6, k8s=True),
]
spec = {"name": "K8s - SYBASE Database Observability (homelab-cluster)", "database": "sybase", "label": "Sybase ASE",
        "kind": "observability", "up": UP,
        "description": "Sybase ASE database and its pods (dbplat-more-dashboards). Built by observability/newrelic/dashboards/build_observability_dashboards.py.",
        "pages": [{"name": "K8s - Database Observability (homelab-cluster)", "widgets": W}]}

if __name__ == "__main__":
    cells = set()
    for x in W:   # sanity: inside 12 columns, no overlaps, balanced quotes
        assert x["column"] + x["width"] - 1 <= 12, x["title"]
        q = x["candidates"][0]["nrql"]
        assert q.count("`") % 2 == 0 and q.count("'") % 2 == 0, x["title"]
        for c in range(x["column"], x["column"] + x["width"]):
            for r in range(x["row"], x["row"] + x["height"]):
                assert (c, r) not in cells, ("overlap", x["title"]); cells.add((c, r))
    out = os.path.join(HERE, "dbplat-observability-sybase.json")
    json.dump(spec, open(out, "w"), indent=1)
    print("wrote %s (%d widgets)" % (os.path.basename(out), len(W)))
