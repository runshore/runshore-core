#!/usr/bin/env python3
"""observability/splunk/dashboards/build_platform_overview.py  (dbplat-platform-overview)

"Platform Overview" - the same one-screen summary in New Relic, PMM and Splunk:
  row 1: ops/sec now, one tile per database
  row 2: last test result per database (sourcetype dbplat:assessment)
  row 3: throughput over time per database (shows the workload spike)
  row 4: CPU by database, memory by database
Three base searches feed every panel. Auto-refresh is off, so a screenshot
never catches a chart mid-redraw.

Run:  python3 observability/splunk/dashboards/build_platform_overview.py
Writes dbplat_platform_overview.xml next to this file; install_dashboards.sh
installs it (Splunk DEPLOY does this).
"""
import os
from xml.sax.saxutils import escape

ORDER = (("postgres", "PostgreSQL"), ("mysql", "MySQL"), ("mongodb", "MongoDB"), ("sybase", "Sybase ASE"))


def base(sid, q):
    return ('  <search id="%s">\n    <query>%s</query>\n'
            '    <earliest>$t.earliest$</earliest><latest>$t.latest$</latest>\n  </search>\n' % (sid, escape(q)))


def panel(title, kind, b, q, opts=""):
    return ('    <panel>\n      <title>%s</title>\n      <%s>\n        <search base="%s"><query>%s</query></search>%s\n'
            '      </%s>\n    </panel>\n' % (escape(title), kind, b, escape(q), opts, kind))


def opt(**kv):
    return "".join('\n        <option name="%s">%s</option>' % (k.replace("__", "."), escape(v)) for k, v in kv.items())


def dashboard():
    x = ['<form version="1.1" theme="dark">\n',
         "  <label>Platform Overview</label>\n",
         "  <description>Same one-screen summary in New Relic, PMM and Splunk (dbplat-platform-overview). "
         "Built by observability/splunk/dashboards/build_platform_overview.py. Times are UTC.</description>\n",
         base("wl", 'index=main sourcetype="dbplat:workload" | fields _time database ops_per_sec'),
         base("ar", 'index=main sourcetype="dbplat:assessment" check=OVERALL earliest=-30d | fields _time database test outcome'),
         base("rs", 'index=main sourcetype="dbplat:resources" | fields _time database pod container cpu_millicores memory_mib'),
         '  <fieldset submitButton="false">\n    <input type="time" token="t">\n      <label>Time range</label>\n'
         '      <default><earliest>-30m</earliest><latest>now</latest></default>\n    </input>\n  </fieldset>\n']
    x.append("  <row>\n")
    for db, t in ORDER:
        x.append(panel(t + " - ops/sec now", "single", "wl",
                       'search database="%s" | where _time >= relative_time(now(), "-2m") '
                       '| stats latest(ops_per_sec) as v | eval v=round(v,0)' % db, opt(underLabel="last reading")))
    x.append("  </row>\n  <row>\n")
    for db, t in ORDER:
        x.append(panel(t + " - last test result", "table", "ar",
                       'search database="%s" | stats latest(outcome) as result latest(_time) as t by test '
                       '| eval when=strftime(t, "%%d %%b %%H:%%M") | table test result when' % db,
                       opt(drilldown="none", count="5")))
    x.append("  </row>\n  <row>\n")
    for db, t in ORDER:
        x.append(panel(t + " - throughput (ops/sec)", "chart", "wl",
                       'search database="%s" | timechart span=30s avg(ops_per_sec) as ops_per_sec' % db,
                       opt(charting__chart="line", charting__chart__nullValueMode="connect",
                           charting__legend__placement="none", height="200")))
    x.append("  </row>\n  <row>\n")
    x.append(panel("CPU by database (cores)", "chart", "rs",
                   "bin _time span=1m | stats avg(cpu_millicores) as m by _time database pod container "
                   "| stats sum(m) as m by _time database | eval cores=round(m/1000,2) | timechart span=1m sum(cores) by database",
                   opt(charting__chart="line", charting__chart__nullValueMode="connect",
                       charting__legend__placement="bottom", height="220")))
    x.append(panel("Memory by database (MiB)", "chart", "rs",
                   "bin _time span=1m | stats avg(memory_mib) as m by _time database pod container "
                   "| stats sum(m) as m by _time database | timechart span=1m sum(m) by database",
                   opt(charting__chart="line", charting__chart__nullValueMode="connect",
                       charting__legend__placement="bottom", height="220")))
    x.append("  </row>\n</form>\n")
    return "".join(x)


def main():
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dbplat_platform_overview.xml")
    with open(p, "w") as fh:
        fh.write(dashboard())
    print("wrote", os.path.relpath(p))


if __name__ == "__main__":
    main()
