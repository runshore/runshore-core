#!/usr/bin/env bash
# platform/lib/workload_report_test.sh  (dbplat-workload-report)
# Tests workload_report.py with a made-up MySQL run whose figures are known in advance:
# 3 nodes, a 60 s warm-up, a 60 s gap, one REPLICATION test in the results ledger, and some
# fields left out on purpose. Also checks every database's metric map against the collector
# code, and that the same input always gives the same report.
#   bash platform/lib/workload_report_test.sh <repo>
set -u
REPO="$(cd "${1:-.}" && pwd)"
B="$(mktemp -d "${TMPDIR:-/tmp}/wlreport.XXXXXX")"; trap 'rm -rf "$B"' EXIT
mkdir -p "$B/platform/lib" "$B/shared/config" "$B/observability/splunk/lib" "$B/runtime/results"
cp "$REPO/platform/lib/workload_report.py" "$REPO/platform/lib/workload_insights.py" "$REPO/platform/lib/results_ledger.py" "$B/platform/lib/"
cp -R "$REPO/shared/config/report_metrics" "$B/shared/config/"
cp "$REPO/observability/splunk/lib/workload_to_splunk.py" "$B/observability/splunk/lib/"
export ROOT_DIR="$B"
python3 - "$B" <<'PY' || exit 1
import json, os, sys
B = sys.argv[1]
T0 = 1793600000.0                       # a fixed start: the report must not depend on "now"
run = os.path.join(B, "runtime/evidence/workload/kubernetes/mysql/20261103_100000")
os.makedirs(run)
json.dump({"database": "mysql", "scope": "kubernetes", "run_id": "20261103_100000", "started": T0 - 5,
           "kube_context": "test-ctx", "interval_s": 10, "stats_every_s": 30, "samples": 0, "counts": {},
           "ended": T0 + 500, "end_reason": "stopped", "restarts": 0}, open(run + "/run.json", "w"))
L = []
for i in range(0, 49):                  # every 10 s for 480 s; the gap is 320-380 s (> 2 min after the test)
    t = T0 + i * 10
    if 320 < t - T0 < 380:
        continue
    tps = 50.0 if t - T0 < 60 else 100.0
    if 160 <= t - T0 <= 180:
        tps = 40.0                     # the dip during the test
    L.append({"t": t, "kind": "workload", "ops_per_sec": tps, "latency_ms": 20.0, "errors": 0.0,
              "threads": 4, "qps": tps * 20, "reads_per_sec": tps * 14, "writes_per_sec": tps * 4,
              "other_per_sec": tps * 2, "reconnects_per_sec": 0.0, "line": "x"})
for j in range(0, 17):                  # every 30 s, 3 nodes
    t = T0 + j * 30
    for n, hit in (("pxc-0", 99.0), ("pxc-1", 98.0), ("pxc-2", 97.0)):
        row = {"t": t, "kind": "dbstats", "node": n, "state": "Synced", "threads_connected": 4,
               "threads_running": 1, "wsrep_cluster_size": 3, "wsrep_flow_control_paused": 0.0}
        if j > 0:                        # the first sample has no rates (as in real runs)
            row.update(questions_per_sec=600.0, com_select_per_sec=400.0, com_insert_per_sec=50.0,
                       com_update_per_sec=100.0, com_delete_per_sec=50.0, buffer_pool_hit_pct=hit,
                       innodb_rows_read_per_sec=1000.0, innodb_data_written_per_sec=1048576.0)
        L.append(row)
    for n in ("pxc-0", "pxc-1", "pxc-2"):
        L.append({"t": t, "kind": "resources", "pod": "pxc-db-" + n, "container": "pxc", "cpu_millicores": 250, "memory_mib": 1024})
    L.append({"t": t, "kind": "resources", "pod": "pxc-db-haproxy-0", "container": "haproxy", "cpu_millicores": 999, "memory_mib": 99})
    L.append({"t": t, "kind": "resources", "pod": "mysql-sysbench-workload", "container": "sysbench", "cpu_millicores": 100, "memory_mib": 50})
with open(run + "/samples.jsonl", "w") as fh:
    for x in L:
        fh.write(json.dumps(x) + "\n")
    fh.write("{not json\n")
json.dump({"id": "x", "run_id": "replication_test", "check": "OVERALL", "database": "mysql", "scope": "kubernetes",
           "test": "REPLICATION", "outcome": "PASS", "start": T0 + 150, "end": T0 + 185, "duration_s": 35},
          open(os.path.join(B, "runtime/results/results.jsonl"), "w"))
PY
pass=0; fail=0
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; fail=$((fail+1)); fi; }
R="$B/runtime/evidence/reports/kubernetes/mysql/20261103_100000/report.json"
q() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); m={x["id"]:x for x in d["metrics"]}; print(eval(sys.argv[2]))' "$R" "$1"; }

echo "1) builds the report data from a saved run"
out="$(cd "$B" && python3 platform/lib/workload_report.py mysql kubernetes --no-tools)"
ok "says what it saved" "grep -q 'Workload Report data:' <<<\"\$out\" && [ -f '$R' ] && [ -f '${R%.json}.md' ]"
ok "names the run it is built from, and that it is an earlier run" "grep -q 'from the last saved workload run 20261103_100000: .* -- an earlier run' <<<\"\$out\""
echo "2) figures are the known ones"
ok "tps steady median 100, p95 100 (warm-up left out)" "[ \"\$(q 'm[\"tps\"][\"stats\"][\"median\"], m[\"tps\"][\"stats\"][\"p95\"]')\" = '(100.0, 100.0)' ]"
ok "tps max 100, lowest steady 40 (the dip)" "[ \"\$(q 'm[\"tps\"][\"stats\"][\"max\"], m[\"tps\"][\"stats\"][\"min\"]')\" = '(100.0, 40.0)' ]"
ok "threads connected summed over 3 nodes = 12" "[ \"\$(q 'm[\"threads_connected\"][\"stats\"][\"avg\"]')\" = '12.0' ]"
ok "buffer pool hit averaged over nodes = 98" "[ \"\$(q 'm[\"buffer_pool_hit_pct\"][\"stats\"][\"avg\"]')\" = '98.0' ]"
ok "statements/s summed = 1800" "[ \"\$(q 'm[\"questions_per_sec\"][\"stats\"][\"avg\"]')\" = '1800.0' ]"
ok "bytes converted to MiB/s (3 nodes x 1 MiB/s = 3)" "[ \"\$(q 'm[\"data_written_bytes_per_sec\"][\"stats\"][\"avg\"]')\" = '3.0' ]"
ok "database CPU only from pxc containers: 0.75 cores" "[ \"\$(q 'm[\"db_cpu_cores\"][\"stats\"][\"avg\"]')\" = '0.75' ]"
ok "workload CPU separate: 0.1 cores" "[ \"\$(q 'm[\"workload_cpu_cores\"][\"stats\"][\"avg\"]')\" = '0.1' ]"
ok "every metric has unit, source, method" "[ \"\$(q 'all(x[\"unit\"] and x[\"source\"] and x[\"method\"] for x in d[\"metrics\"])')\" = True ]"
echo "3) missing data is stated, not filled in"
ok "slow queries (not in the samples): NOT AVAILABLE with the reason" "[ \"\$(q 'm[\"slow_queries_per_sec\"][\"available\"], \"slow_queries_per_sec\" in m[\"slow_queries_per_sec\"][\"why_not\"]')\" = '(False, True)' ]"
ok "not-collected items listed (p99, max_connections, QAN)" "[ \"\$(q 'sum(1 for x in d[\"limitations\"] if x[\"kind\"]==\"not collected by RunShore\")')\" -ge 5 ]"
ok "the 60 s gap is a limitation, not filled in" "[ \"\$(q 'any(x[\"kind\"]==\"gap\" for x in d[\"limitations\"]) and len(d[\"workload\"][\"outages\"])==1')\" = True ]"
ok "the unreadable sample line is stated" "[ \"\$(q 'any(\"unreadable\" in x[\"item\"] for x in d[\"limitations\"])')\" = True ]"
ok "tools not checked (with why), never zero" "[ \"\$(q 'all(v[\"ops_avg\"] is None and v[\"why_not\"] for v in d[\"tools\"].values())')\" = True ]"
echo "4) tests and timeline"
ok "the REPLICATION test is found, its dip measured (40 = 40% of 100)" "[ \"\$(q 'd[\"tests\"][0][\"test\"], d[\"tests\"][0][\"low\"], round(d[\"tests\"][0][\"low_pct\"])')\" = \"('REPLICATION', 40.0, 40)\" ]"
ok "timeline in time order with START, test and end" "[ \"\$(q '[e[\"t\"] for e in d[\"timeline\"]]==sorted(e[\"t\"] for e in d[\"timeline\"]) and any(\"START\" in e[\"event\"] for e in d[\"timeline\"]) and any(\"REPLICATION\" in e[\"event\"] for e in d[\"timeline\"]) and any(\"ended\" in e[\"event\"] for e in d[\"timeline\"])')\" = True ]"
ok "coverage covers A to F" "[ \"\$(q 'sorted(d[\"coverage\"])')\" = \"['A', 'B', 'C', 'D', 'E', 'F']\" ]"
echo "5) repeatable"
cp "$R" "$B/first.json"; (cd "$B" && python3 platform/lib/workload_report.py mysql kubernetes --no-tools >/dev/null)
ok "same input -> same report (apart from when it was built)" "python3 -c 'import json,sys; a,b=[json.load(open(f)) for f in sys.argv[1:]]; [x.pop(k) for x in (a,b) for k in (\"generated\",\"generated_at\")]; sys.exit(a!=b)' '$B/first.json' '$R'"
echo "6) no run yet"
out="$(cd "$B" && python3 platform/lib/workload_report.py postgres kubernetes --no-tools)"
ok "says there is no saved run, no error" "grep -q 'no saved workload run' <<<\"\$out\""
echo "7) reuses the tool readings Insights has just taken (same window)"
mkdir -p "$B/runtime/evidence/insights/kubernetes"
python3 -c 'import json,sys,time; json.dump({"generated": time.time(), "window": {"start": 1793600000.0, "end": 1793600360.0},
  "tools": {"newrelic": {"ops_avg": 1850.5, "why_not": "", "measures": "MySQL queries/s"}, "pmm": {"ops_avg": None, "why_not": "not deployed", "measures": "questions/s"},
  "splunk": {"ops_avg": 99.0, "why_not": "", "measures": "forwarded"}}}, open(sys.argv[1], "w"))' "$B/runtime/evidence/insights/kubernetes/workload-insights-mysql-20261103_101500.json"
(cd "$B" && python3 platform/lib/workload_report.py mysql kubernetes --tools-from-insights >/dev/null)
ok "New Relic 1850.5 and Splunk 99 taken from Insights; PMM keeps its reason" "[ \"\$(q 'd[\"tools\"][\"newrelic\"][\"ops_avg\"], d[\"tools\"][\"splunk\"][\"ops_avg\"], d[\"tools\"][\"pmm\"][\"why_not\"], \"Insights report\" in d[\"tools_source\"]')\" = \"(1850.5, 99.0, 'not deployed', True)\" ]"
echo "8) every database's metric map matches the collector code"
out="$(python3 - "$B" <<'PY'
import json, os, re, sys
B = sys.argv[1]
src = open(os.path.join(B, "observability/splunk/lib/workload_to_splunk.py")).read().lower()
bad = []
for db in ("mysql", "postgres", "mongodb", "sybase"):
    d = json.load(open(os.path.join(B, "shared/config/report_metrics", db + ".json")))
    ids = [m["id"] for m in d["metrics"]]
    if len(ids) != len(set(ids)): bad.append(db + ": duplicate ids")
    for m in d["metrics"]:
        f = m["field"]
        base = f[:-8] if f.endswith("_per_sec") else f
        if m["kind"] == "workload" and f.endswith("_avg_ms"):
            ok = "_avg_ms" in src
        elif m["kind"] == "resources":
            ok = f in src
        else:
            ok = ('"%s"' % f) in src or ('"%s"' % base) in src or ("'%s'" % base) in src or (":" + base + ",") in src or (base + ":") in src
        if not ok: bad.append("%s: %s (%s) not produced by the collector" % (db, m["id"], f))
        for k in ("id", "category", "label", "unit", "kind", "field", "source", "method"):
            if not m.get(k): bad.append("%s: %s has no %s" % (db, m["id"], k))
print("\n".join(bad) if bad else "OK")
PY
)"
ok "all four maps: fields exist, ids unique, nothing missing" "[ \"\$out\" = OK ] || { echo \"\$out\" | sed 's/^/     | /'; false; }"
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
