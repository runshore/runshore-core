#!/usr/bin/env python3
"""observability/pmm/dashboards/build_platform_overview.py  (dbplat-platform-overview)

"Platform Overview" - the same one-screen summary in New Relic, PMM and Splunk:
  row 1: ops/sec now, one tile per database
  row 2: last test result per database (results ledger, dbplat_test_run_result)
  row 3: throughput over time per database (shows the workload spike)
  row 4: CPU and memory (PMM sees nodes, not databases, on Kubernetes)
Queries are reused from build_workload_dashboards.py (one source); provision.sh
picks the first candidate PMM has. PMM does not monitor Sybase ASE, so its ops
tiles say so; Sybase test results still show (they are platform data).

Run:  python3 observability/pmm/dashboards/build_platform_overview.py
Writes dbplat-platform-overview.json next to this file.
"""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_workload_dashboards import DBS as WL, CPU_BY, MEM_BY, DS

ORDER = ("postgres", "mysql", "mongodb", "sybase")
TITLES = {"postgres": "PostgreSQL", "mysql": "MySQL", "mongodb": "MongoDB", "sybase": "Sybase ASE"}
PASSFAIL = [{"type": "value", "options": {"1": {"text": "PASS", "color": "green"}, "0": {"text": "FAIL", "color": "red"}}}]
ALL_NODES = 'node_name=~".*"'


def unnode(c):  # the workload queries filter on $node; the overview covers every node
    return [e.replace('node_name=~"$node"', ALL_NODES) for e in c]


def plain(cands, legend=""):
    """One plain target per candidate (no dbplatCandidates): provision.sh keeps them as
    written, so a database not yet registered keeps its query and fills in later.
    A candidate PMM has no metric for just returns no series."""
    out = []
    for i, e in enumerate(cands):
        t = {"expr": e, "refId": chr(65 + i), "datasource": DS}
        if legend:
            t["legendFormat"] = legend
        out.append(t)
    return out


def note(pid, title, x, y, w, h, text):
    return {"id": pid, "type": "text", "title": title, "gridPos": {"x": x, "y": y, "w": w, "h": h},
            "options": {"mode": "markdown", "content": text}}


def panels():
    P, pid = [], 1
    for i, db in enumerate(ORDER):
        x, t = 6 * i, TITLES[db]
        if db in WL:
            ops = unnode(WL[db]["ops"])
            P.append({"id": pid, "type": "stat", "title": t + " - ops/sec now", "datasource": DS,
                      "gridPos": {"x": x, "y": 0, "w": 6, "h": 4},
                      "fieldConfig": {"defaults": {"unit": "ops", "decimals": 0}, "overrides": []},
                      "options": {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": "value", "graphMode": "area"},
                      "targets": plain(ops, "ops/sec")})
            P.append({"id": pid + 1, "type": "timeseries", "title": t + " - throughput (ops/sec)", "datasource": DS,
                      "gridPos": {"x": x, "y": 8, "w": 6, "h": 7},
                      "fieldConfig": {"defaults": {"unit": "ops", "min": 0, "custom": {"lineWidth": 2, "fillOpacity": 10}}, "overrides": []},
                      "options": {"legend": {"displayMode": "hidden", "placement": "bottom"}, "tooltip": {"mode": "single"}},
                      "targets": plain(ops, "ops/sec")})
        else:
            P.append(note(pid, t + " - ops/sec now", x, 0, 6, 4, "**Not monitored by PMM.** Sybase ASE is in New Relic and Splunk."))
            P.append(note(pid + 1, t + " - throughput (ops/sec)", x, 8, 6, 7, "**Not monitored by PMM.** Sybase ASE is in New Relic and Splunk."))
        P.append({"id": pid + 2, "type": "stat", "title": t + " - last test result", "datasource": DS,
                  "gridPos": {"x": x, "y": 4, "w": 6, "h": 4},
                  "fieldConfig": {"defaults": {"mappings": PASSFAIL, "noValue": "no runs yet"}, "overrides": []},
                  "options": {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": "background", "graphMode": "none", "textMode": "value_and_name"},
                  "targets": [{"expr": 'last_over_time(dbplat_test_run_result{database="%s"}[30d])' % db, "refId": "A",
                               "datasource": DS, "legendFormat": "{{test}}", "instant": True, "range": False}]})
        pid += 3
    node_note = "PMM sees whole nodes on Kubernetes, not single databases."
    P.append({"id": pid, "type": "timeseries", "title": "CPU by node (cores)", "description": node_note, "datasource": DS,
              "gridPos": {"x": 0, "y": 15, "w": 12, "h": 7},
              "fieldConfig": {"defaults": {"unit": "short", "min": 0, "custom": {"lineWidth": 2, "fillOpacity": 10}}, "overrides": []},
              "options": {"legend": {"displayMode": "list", "placement": "bottom"}},
              "targets": plain(unnode([CPU_BY]), "{{node_name}}")})
    P.append({"id": pid + 1, "type": "timeseries", "title": "Memory by node (MiB)", "description": node_note, "datasource": DS,
              "gridPos": {"x": 12, "y": 15, "w": 12, "h": 7},
              "fieldConfig": {"defaults": {"unit": "decmbytes", "min": 0, "custom": {"lineWidth": 2, "fillOpacity": 10}}, "overrides": []},
              "options": {"legend": {"displayMode": "list", "placement": "bottom"}},
              "targets": plain(unnode([MEM_BY]), "{{node_name}}")})
    return P


def dashboard():
    return {"uid": "dbplat-platform-overview", "title": "Platform Overview", "tags": ["dbplat", "dbplat-overview"],
            "description": "Same one-screen summary in New Relic, PMM and Splunk (dbplat-platform-overview). "
                           "Built by observability/pmm/dashboards/build_platform_overview.py.",
            "timezone": "browser", "schemaVersion": 39, "refresh": "", "editable": True,
            "time": {"from": "now-30m", "to": "now"}, "panels": panels()}


def main():
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dbplat-platform-overview.json")
    with open(p, "w") as fh:
        json.dump(dashboard(), fh, indent=1)
        fh.write("\n")
    print("wrote", os.path.relpath(p))


if __name__ == "__main__":
    main()
