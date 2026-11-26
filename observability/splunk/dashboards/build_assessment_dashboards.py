#!/usr/bin/env python3
"""observability/splunk/dashboards/build_assessment_dashboards.py  (dbplat-assessment-dashboards)

One source for the per-database ASSESSMENT dashboards (same layout in Splunk, PMM,
New Relic). Data: sourcetype dbplat:assessment, one event per test check from the
results ledger (platform/lib/results_ledger.py, shipped by platform/lib/ship_results.py).
  row 1: last result, pass rate, last run duration, runs
  row 2: results over time, duration by test
  row 3: latest run of each test with every check, history by platform version
One shared search feeds every panel (refreshes every 60 s).
Scope picker (All, Docker, Kubernetes, AWS, Azure, GCP) filters every panel (dbplat-assessment-scope).

Run:  python3 observability/splunk/dashboards/build_assessment_dashboards.py
Writes dbplat_assessment_<db>.xml next to this file.
"""
import os
from xml.sax.saxutils import escape

SCOPES = [("docker", "Docker"), ("kubernetes", "Kubernetes"), ("aws", "AWS"), ("azure", "Azure"), ("gcp", "GCP")]
TITLES = {"mysql": "MySQL", "postgres": "PostgreSQL", "mongodb": "MongoDB", "sybase": "Sybase ASE"}


def panel(title, kind, q, opts=""):
    return ("    <panel>\n      <title>%s</title>\n      <%s>\n        <search base=\"ar\"><query>%s</query></search>%s\n"
            "      </%s>\n    </panel>\n" % (escape(title), kind, escape(q), opts, kind))


def chart(title, q, kind, extra=""):
    return panel(title, "chart", q, '\n        <option name="charting.chart">%s</option>\n'
                 '        <option name="charting.legend.placement">bottom</option>\n'
                 '        <option name="height">220</option>%s' % (kind, extra))


def dashboard(db):
    base = ('index=main sourcetype="dbplat:assessment" database="%s" scope="$sc$" '
            '| fields _time test check check_id outcome detail duration_s platform_version commit scope run_id' % db)
    x = ['<form version="1.1" theme="dark">\n',
         "  <label>Assessment - %s</label>\n" % TITLES[db],
         "  <description>Every test check (PITR, FAILOVER, REPLICATION) with its test ID and platform version. "
         "Same layout for every database (dbplat-assessment-dashboards).</description>\n",
         '  <search id="ar">\n    <query>%s</query>\n'
         '    <earliest>$t.earliest$</earliest><latest>$t.latest$</latest>\n'
         '    <refresh>60s</refresh><refreshType>delay</refreshType>\n  </search>\n' % escape(base),
         '  <fieldset submitButton="false">\n    <input type="time" token="t">\n      <label>Time range</label>\n'
         '      <default><earliest>-30d@d</earliest><latest>now</latest></default>\n    </input>\n'
         '    <input type="dropdown" token="sc" searchWhenChanged="true">\n      <label>Scope</label>\n'
         '      <choice value="*">All</choice>\n'
         + "".join('      <choice value="%s">%s</choice>\n' % s for s in SCOPES) +
         '      <default>*</default>\n    </input>\n  </fieldset>\n',
         "  <row>\n",
         panel("Last result", "single",
               'search check=OVERALL | sort - _time | head 1 | eval result=test." ".outcome | table result'),
         panel("Pass rate (runs in range)", "single",
               'search check=OVERALL | stats count(eval(outcome="PASS")) as p count as n | eval rate=if(n>0, round(100*p/n,0)."%", "-") | table rate'),
         panel("Last run duration (s)", "single",
               'search check=OVERALL | sort - _time | head 1 | table duration_s'),
         panel("Runs", "single", 'search check=OVERALL | stats count as runs'),
         "  </row>\n  <row>\n",
         chart("Results over time (runs per day)", 'search check=OVERALL | timechart span=1d count by outcome',
               "column", '\n        <option name="charting.chart.stackMode">stacked</option>'
               '\n        <option name="charting.fieldColors">{"PASS": 0x53a051, "FAIL": 0xdc4e41}</option>'),
         chart("Duration by test (s)", 'search check=OVERALL | timechart span=1d avg(duration_s) by test', "line",
               '\n        <option name="charting.chart.nullValueMode">connect</option>'),
         "  </row>\n  <row>\n",
         panel("Latest run of each test, every check", "table",
               'eventstats max(_time) as last by test | where _time=last | sort test check '
               '| table test check_id outcome detail platform_version scope'),
         panel("History by platform version", "table",
               'search check=OVERALL | stats count(eval(outcome="PASS")) as passed count(eval(outcome="FAIL")) as failed '
               'max(_time) as last by platform_version test | eval last=strftime(last, "%Y-%m-%d %H:%M") | sort - last'),
         "  </row>\n</form>\n"]
    return "".join(x)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    for db in TITLES:
        p = os.path.join(here, "dbplat_assessment_%s.xml" % db)
        open(p, "w").write(dashboard(db))
        print("wrote", os.path.relpath(p))


if __name__ == "__main__":
    main()
