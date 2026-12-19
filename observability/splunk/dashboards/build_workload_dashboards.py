#!/usr/bin/env python3
"""observability/splunk/dashboards/build_workload_dashboards.py  (dbplat-workload-dashboards)

One source for the per-database workload dashboards. Every database gets the
SAME layout (one screen, no scrolling): ops/sec, latency, errors, connections,
CPU, memory, reads vs writes. Only the field mapping below differs.
Three base searches feed every panel, so opening or changing the time range
runs 3 searches, not one per panel.

Run:  python3 observability/splunk/dashboards/build_workload_dashboards.py
Writes dbplat_workload_<db>.xml next to this file; install_dashboards.sh
installs them (Splunk DEPLOY does this).
"""
import os
from xml.sax.saxutils import escape

def s(*names):
    return "+".join("coalesce(%s,0)" % n for n in names)

# database -> (title, latency note, reads expr, writes expr, connections field)
DBS = {
    "mysql":    ("MySQL", "95th percentile",
                 s("com_select_per_sec"),
                 s("com_insert_per_sec", "com_update_per_sec", "com_delete_per_sec"),
                 "threads_connected"),
    "postgres": ("PostgreSQL", "average",
                 s("tup_fetched_per_sec"),
                 s("tup_inserted_per_sec", "tup_updated_per_sec", "tup_deleted_per_sec"),
                 "numbackends"),
    "mongodb":  ("MongoDB", "average",
                 s("query_per_sec", "getmore_per_sec"),
                 s("insert_per_sec", "update_per_sec", "delete_per_sec"),
                 "connections"),
    "sybase":   ("Sybase ASE", "not reported by the workload",
                 s("total_read_per_sec"),
                 s("total_write_per_sec"),
                 "connections"),
}

CHART_H = 220

def single(title, base, q, under="", good_when_zero=None):
    o = ""
    if good_when_zero is not None:
        colors = '["0x53a051","0xdc4e41"]' if good_when_zero else '["0xdc4e41","0x53a051"]'
        o = ('\n        <option name="rangeColors">%s</option>\n        <option name="rangeValues">[0]</option>'
             '\n        <option name="useColors">1</option>' % colors)
    u = '\n        <option name="underLabel">%s</option>' % escape(under) if under else ""
    return ("    <panel>\n      <title>%s</title>\n      <single>\n        <search base=\"%s\"><query>%s</query></search>%s%s\n"
            "      </single>\n    </panel>\n" % (escape(title), base, escape(q), u, o))

def chart(title, base, q, kind="line", extra=""):
    return ("    <panel>\n      <title>%s</title>\n      <chart>\n        <search base=\"%s\"><query>%s</query></search>\n"
            "        <option name=\"charting.chart\">%s</option>\n        <option name=\"charting.chart.nullValueMode\">connect</option>\n"
            "        <option name=\"charting.legend.placement\">bottom</option>\n        <option name=\"height\">%d</option>%s\n"
            "      </chart>\n    </panel>\n" % (escape(title), base, escape(q), kind, CHART_H, extra))

def dashboard(db, title, lat_note, reads, writes, conns):
    base = lambda st, q: ("  <search id=\"%s\">\n    <query>%s</query>\n    <earliest>$t.earliest$</earliest><latest>$t.latest$</latest>\n    <refresh>30s</refresh><refreshType>delay</refreshType>\n  </search>\n"
                          % (st, escape(q)))
    x = []
    x.append('<form version="1.1" theme="dark">\n')
    x.append("  <label>Workload - %s</label>\n" % escape(title))
    x.append("  <description>Same layout for every database (dbplat-workload-dashboards). "
             "Built by observability/splunk/dashboards/build_workload_dashboards.py. Times are UTC.</description>\n")
    x.append(base("wl", 'index=main sourcetype="dbplat:workload" database="%s" | fields _time ops_per_sec latency_ms errors' % db))
    x.append(base("st", 'index=main sourcetype="dbplat:dbstats" database="%s" | eval reads=%s, writes=%s, conns=%s | fields _time node reads writes conns'
                  % (db, reads, writes, conns)))
    x.append(base("rs", 'index=main sourcetype="dbplat:resources" database="%s" | fields _time pod container cpu_millicores memory_mib' % db))
    x.append('  <fieldset submitButton="false">\n    <input type="time" token="t">\n      <label>Time range</label>\n'
             '      <default><earliest>-15m</earliest><latest>now</latest></default>\n    </input>\n  </fieldset>\n')
    x.append("  <row>\n")
    x.append(single("Ops/sec now", "wl", 'where _time >= relative_time(now(), "-2m") | stats latest(ops_per_sec) as v | eval v=round(v,0)', "last reading", False))
    x.append(single("Latency now (ms)", "wl", 'where _time >= relative_time(now(), "-2m") | stats latest(latency_ms) as v | eval v=round(v,1)', lat_note))
    x.append(single("Errors (last 5 min)", "wl", 'where _time >= relative_time(now(), "-5m") | stats sum(errors) as v | fillnull value=0 v', "", True))
    x.append(single("Connections now", "st", 'where _time >= relative_time(now(), "-3m") | stats latest(conns) as c by node | stats sum(c) as v', "all nodes"))
    x.append(single("CPU now (cores)", "rs", 'where _time >= relative_time(now(), "-3m") | stats latest(cpu_millicores) as m by pod container | stats sum(m) as v | eval v=round(v/1000,2)', "all containers"))
    x.append(single("Memory now (GiB)", "rs", 'where _time >= relative_time(now(), "-3m") | stats latest(memory_mib) as m by pod container | stats sum(m) as v | eval v=round(v/1024,2)', "all containers"))
    x.append("  </row>\n  <row>\n")
    x.append(chart("Throughput (ops/sec)", "wl", "timechart span=30s avg(ops_per_sec) as ops_per_sec"))
    x.append(chart("Latency (ms, %s)" % lat_note, "wl", "timechart span=30s avg(latency_ms) as latency_ms"))
    x.append(chart("Reads and writes per second (all nodes)", "st",
                   "bin _time span=1m | stats avg(reads) as r avg(writes) as w by _time node | timechart span=1m sum(r) as reads sum(w) as writes"))
    x.append("  </row>\n  <row>\n")
    x.append(chart("CPU by pod (cores)", "rs",
                   "bin _time span=1m | stats avg(cpu_millicores) as m by _time pod container | stats sum(m) as m by _time pod | eval cores=round(m/1000,2) | timechart span=1m sum(cores) by pod",
                   "area", '\n        <option name="charting.chart.stackMode">stacked</option>'))
    x.append(chart("Memory by pod (MiB)", "rs",
                   "bin _time span=1m | stats avg(memory_mib) as m by _time pod container | stats sum(m) as m by _time pod | timechart span=1m sum(m) by pod"))
    x.append(chart("Connections over time", "st",
                   "bin _time span=1m | stats avg(conns) as c by _time node | timechart span=1m sum(c) as connections"))
    x.append("  </row>\n</form>\n")
    return "".join(x)

def main():
    here = os.path.dirname(os.path.abspath(__file__))
    for db, spec in DBS.items():
        p = os.path.join(here, "dbplat_workload_%s.xml" % db)
        with open(p, "w") as f:
            f.write(dashboard(db, *spec))
        print("wrote", os.path.relpath(p))

if __name__ == "__main__":
    main()
