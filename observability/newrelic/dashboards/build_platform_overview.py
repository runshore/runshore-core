#!/usr/bin/env python3
"""observability/newrelic/dashboards/build_platform_overview.py  (dbplat-platform-overview)

"Platform Overview" - the same one-screen summary in New Relic, PMM and Splunk:
  row 1: ops/sec now, one tile per database
  row 2: last test result per database (results ledger, DbplatTestResult)
  row 3: throughput over time per database (shows the workload spike)
  row 4: CPU by database, memory by database
Queries are reused from build_workload_dashboards.py (one source). A tile with
no data becomes a short "not collected" note (install_dashboards.py).

Run:  python3 observability/newrelic/dashboards/build_platform_overview.py
Writes dbplat-platform-overview.json next to this file.
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_workload_dashboards import C, spec, cands, w, TITLES

DBS = ("postgres", "mysql", "mongodb", "sybase")


def overview():
    W = []
    for i, db in enumerate(DBS):
        m, col = spec(db), 1 + 3 * i
        t = TITLES[db]
        ops = w(t + " - ops/sec now", "viz.billboard", col, 1, 3, 3, cands(m["ops"], False))
        thr = w(t + " - throughput (ops/sec)", "viz.line", col, 7, 3, 3, cands(m["ops"], True))
        for x in (ops, thr):
            x["up"], x["label"] = m["up"], t
        q = ("SELECT latest(outcome) AS result FROM DbplatTestResult WHERE database = '%s' "
             "AND `check` = 'OVERALL' FACET test SINCE 1 month ago" % db)
        res = w(t + " - last test result", "viz.table", col, 4, 3, 3,
                [{"nrql": q, "probe": "SELECT count(*) FROM DbplatTestResult WHERE database = '%s' SINCE 1 month ago" % db}])
        res["up"], res["label"] = "SELECT count(*) FROM DbplatTestResult WHERE database = '%s' SINCE 1 month ago" % db, t
        W += [ops, res, thr]
    ns = "namespaceName IN ('mysql', 'postgres', 'mongodb', 'sybase')"
    cpu = C({"cores": "average(cpuUsedCores)"}, "K8sContainerSample", ns, "namespaceName, podName, containerName")
    mem = C({"gib": "average(memoryWorkingSetBytes) / 1073741824"}, "K8sContainerSample", ns, "namespaceName, podName, containerName")
    k8s_up = "SELECT count(*) FROM K8sContainerSample WHERE %s SINCE 1 day ago" % ns
    for title, col, c in (("CPU by database (cores)", 1, cpu), ("Memory by database (GiB)", 7, mem)):
        x = w(title, "viz.line", col, 10, 6, 3, [{"nrql": c.query(True, "namespaceName"), "probe": c.probe()}])
        x["up"], x["label"] = k8s_up, "these databases"   # no container data yet: keep the query, not a note
        W.append(x)
    W.sort(key=lambda x: (x["row"], x["column"]))
    return {"name": "Platform Overview", "database": "*", "label": "all databases", "kind": "overview", "up": "",
            "description": "Same one-screen summary in New Relic, PMM and Splunk (dbplat-platform-overview). "
                           "Built by observability/newrelic/dashboards/build_platform_overview.py.",
            "pages": [{"name": "Overview", "widgets": W}]}


def main():
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dbplat-platform-overview.json")
    with open(p, "w") as fh:
        json.dump(overview(), fh, indent=1)
        fh.write("\n")
    print("wrote", os.path.relpath(p))


if __name__ == "__main__":
    main()
