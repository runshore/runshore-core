#!/usr/bin/env python3
"""observability/pmm/dashboards/build_workload_dashboards.py  (dbplat-workload-dashboards)

One source for the PMM per-database workload dashboards. Same layout as the
Splunk ones (observability/splunk/dashboards/build_workload_dashboards.py):
  row 1: ops/sec, latency, errors/sec, connections, CPU (cores), memory (GiB)
  row 2: throughput, latency, reads vs writes
  row 3: CPU by node, memory by node, connections over time
PMM reads the database exporters, so "ops/sec" is what the database did
(queries / transactions / operations), not the workload's own report.
Each query lists candidates; provision.sh keeps the first one whose metrics
PMM really has and shows a short note when none exists (e.g. latency).
PMM does not monitor Sybase ASE, so there is no Sybase dashboard here.

Run:  python3 observability/pmm/dashboards/build_workload_dashboards.py
Writes dbplat-workload-<db>.json next to this file.
"""
import json, os

R = "[$__rate_interval]"
F = 'node_name=~"$node"'

def f(extra=""):
    return "{" + F + ("," + extra if extra else "") + "}"

DBS = {
    "mysql": {
        "title": "MySQL", "up": "mysql_up",
        "ops": ["sum(rate(mysql_global_status_questions%s%s))" % (f(), R)],
        "lat": ["1000 * sum(rate(mysql_perf_schema_events_statements_seconds_total%s%s)) / sum(rate(mysql_perf_schema_events_statements_total%s%s))" % (f(), R, f(), R)],
        "err": ["sum(rate(mysql_global_status_aborted_clients%s%s)) + sum(rate(mysql_global_status_aborted_connects%s%s))" % (f(), R, f(), R)],
        "conn": ["sum(mysql_global_status_threads_connected%s)" % f()],
        "reads": ['sum(rate(mysql_global_status_commands_total%s%s))' % (f('command="select"'), R)],
        "writes": ['sum(rate(mysql_global_status_commands_total%s%s))' % (f('command=~"insert|update|delete|replace"'), R)],
    },
    "postgres": {
        "title": "PostgreSQL", "up": "pg_up",
        "ops": ["sum(rate(pg_stat_database_xact_commit%s%s)) + sum(rate(pg_stat_database_xact_rollback%s%s))" % (f(), R, f(), R)],
        "lat": ["1000 * sum(rate(pg_stat_statements_seconds_total%s%s)) / sum(rate(pg_stat_statements_calls_total%s%s))" % (f(), R, f(), R)],
        "err": ["sum(rate(pg_stat_database_xact_rollback%s%s)) + sum(rate(pg_stat_database_deadlocks%s%s))" % (f(), R, f(), R)],
        "conn": ["sum(pg_stat_database_numbackends%s)" % f(), "sum(pg_stat_activity_count%s)" % f()],
        "reads": ["sum(rate(pg_stat_database_tup_fetched%s%s))" % (f(), R)],
        "writes": ["sum(rate(pg_stat_database_tup_inserted%s%s)) + sum(rate(pg_stat_database_tup_updated%s%s)) + sum(rate(pg_stat_database_tup_deleted%s%s))" % (f(), R, f(), R, f(), R)],
    },
    "mongodb": {
        "title": "MongoDB", "up": "mongodb_up",
        "ops": ["sum(rate(mongodb_op_counters_total%s%s))" % (f(), R), "sum(rate(mongodb_ss_opcounters%s%s))" % (f(), R)],
        "lat": ["sum(rate(mongodb_mongod_op_latencies_latency_total%s%s)) / sum(rate(mongodb_mongod_op_latencies_ops_total%s%s)) / 1000" % (f(), R, f(), R),
                "sum(rate(mongodb_ss_opLatencies_latency%s%s)) / sum(rate(mongodb_ss_opLatencies_ops%s%s)) / 1000" % (f(), R, f(), R)],
        "err": ['sum(rate(mongodb_asserts_total%s%s))' % (f('type=~"regular|user|msg"'), R), 'sum(rate(mongodb_ss_asserts%s%s))' % (f('assert_type=~"regular|user|msg"'), R)],
        "conn": ['sum(mongodb_connections%s)' % f('state="current"'), 'sum(mongodb_ss_connections%s)' % f('conn_type="current"')],
        "reads": ['sum(rate(mongodb_op_counters_total%s%s))' % (f('type=~"query|getmore"'), R), 'sum(rate(mongodb_ss_opcounters%s%s))' % (f('legacy_op_type=~"query|getmore"'), R)],
        "writes": ['sum(rate(mongodb_op_counters_total%s%s))' % (f('type=~"insert|update|delete"'), R), 'sum(rate(mongodb_ss_opcounters%s%s))' % (f('legacy_op_type=~"insert|update|delete"'), R)],
    },
}
CPU = "sum(rate(node_cpu_seconds_total%s%s))" % (f('mode!="idle"'), R)
CPU_BY = "sum by (node_name) (rate(node_cpu_seconds_total%s%s))" % (f('mode!="idle"'), R)
MEM = "sum(node_memory_MemTotal_bytes%s - node_memory_MemAvailable_bytes%s) / 1073741824" % (f(), f())
MEM_BY = "sum by (node_name) (node_memory_MemTotal_bytes%s - node_memory_MemAvailable_bytes%s) / 1048576" % (f(), f())
DS = {"type": "prometheus", "uid": "${DS_METRICS}"}

def target(cands, legend="", ref="A"):
    t = {"expr": cands[0], "refId": ref, "datasource": DS, "dbplatCandidates": cands}
    if legend:
        t["legendFormat"] = legend
    return t

def stat(pid, title, cands, x, unit, decimals, desc=""):
    return {"id": pid, "type": "stat", "title": title, "description": desc, "datasource": DS,
            "gridPos": {"x": x, "y": 0, "w": 4, "h": 4},
            "fieldConfig": {"defaults": {"unit": unit, "decimals": decimals}, "overrides": []},
            "options": {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": "value", "graphMode": "area"},
            "targets": [target(cands)]}

def ts(pid, title, targets, x, y, unit, desc=""):
    return {"id": pid, "type": "timeseries", "title": title, "description": desc, "datasource": DS,
            "gridPos": {"x": x, "y": y, "w": 8, "h": 7},
            "fieldConfig": {"defaults": {"unit": unit, "min": 0, "custom": {"lineWidth": 2, "fillOpacity": 10}}, "overrides": []},
            "options": {"legend": {"displayMode": "list", "placement": "bottom"}, "tooltip": {"mode": "multi"}},
            "targets": targets}

def dashboard(db, m):
    node_note = "CPU and memory of the nodes PMM monitors for this database (on Kubernetes the PMM client sees the whole node)."
    panels = [
        stat(1, "Ops/sec now", m["ops"], 0, "ops", 0, "What the database executed (PMM exporter), all nodes."),
        stat(2, "Latency now (ms)", m["lat"], 4, "ms", 1),
        stat(3, "Errors/sec now", m["err"], 8, "short", 2),
        stat(4, "Connections now", m["conn"], 12, "short", 0, "All nodes."),
        stat(5, "CPU now (cores)", [CPU], 16, "short", 2, node_note),
        stat(6, "Memory now (GiB)", [MEM], 20, "decgbytes", 2, node_note),
        ts(7, "Throughput (ops/sec)", [target(m["ops"], "ops/sec")], 0, 4, "ops"),
        ts(8, "Latency (ms)", [target(m["lat"], "latency")], 8, 4, "ms"),
        ts(9, "Reads and writes per second (all nodes)", [target(m["reads"], "reads"), target(m["writes"], "writes", "B")], 16, 4, "ops"),
        ts(10, "CPU by node (cores)", [target([CPU_BY], "{{node_name}}")], 0, 11, "short", node_note),
        ts(11, "Memory by node (MiB)", [target([MEM_BY], "{{node_name}}")], 8, 11, "decmbytes", node_note),
        ts(12, "Connections over time", [target(m["conn"], "connections")], 16, 11, "short"),
    ]
    return {
        "dbplatUp": m["up"],
        "uid": "dbplat-workload-" + db, "title": "Workload - " + m["title"], "tags": ["dbplat", "dbplat-workload"],
        "description": "Same layout for every database (dbplat-workload-dashboards). Built by observability/pmm/dashboards/build_workload_dashboards.py.",
        "timezone": "browser", "schemaVersion": 39, "refresh": "30s", "editable": True,
        "time": {"from": "now-15m", "to": "now"},
        "templating": {"list": [{
            "name": "node", "label": "Node", "type": "query", "datasource": DS,
            "query": {"query": "label_values(%s, node_name)" % m["up"], "refId": "node"},
            "definition": "label_values(%s, node_name)" % m["up"],
            "refresh": 2, "includeAll": True, "multi": True, "allValue": ".*",
            "current": {"selected": True, "text": ["All"], "value": ["$__all"]}}]},
        "panels": panels,
    }

def main():
    here = os.path.dirname(os.path.abspath(__file__))
    for db, m in DBS.items():
        p = os.path.join(here, "dbplat-workload-%s.json" % db)
        with open(p, "w") as fh:
            json.dump(dashboard(db, m), fh, indent=1)
            fh.write("\n")
        print("wrote", os.path.relpath(p))

if __name__ == "__main__":
    main()
