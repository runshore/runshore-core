#!/usr/bin/env python3
"""platform/lib/workload_insights.py  (dbplat-insights)

INSIGHTS for one database on one scope -- the DATABASE panel's Insights > Report:

  1. Workload      the last workload run, from the workload's OWN output (what a client
                   would have run): throughput, latency, errors, duration.
                     MySQL    sysbench pod log    MongoDB  YCSB pod log
                     Postgres pgbench log (runtime/logs/platform/...)
                     Sybase / Docker / history: Splunk sourcetype dbplat:workload
  2. Resilience    every test (FAILOVER, REPLICATION, PITR) in the results ledger that
     under load    overlapped the workload: the dip, the time back to normal, PASS/FAIL.
  3. Cross-tool    the same window as New Relic, PMM and Splunk saw it, using the
     check         Platform Overview queries (same numbers as the dashboards). A tool
                   that is not deployed is "not checked".
  4. Findings      plain sentences built only from the numbers above.

Saved as evidence (Ask AI reads it): runtime/evidence/insights/<scope>/
  workload-insights-<db>-<YYYYmmdd_HHMMSS>.md  and  .json
Read-only: changes nothing on the databases or the tools. Secrets are read from the
Kubernetes secrets / ADMIN credentials, passed on stdin or in a 0600 header file, and
never printed.

  python3 platform/lib/workload_insights.py <mysql|postgres|mongodb|sybase> <scope> [--minutes N]
"""
import base64, calendar, glob, json, os, re, statistics, subprocess, sys, tempfile, time
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(HERE, "../.."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "observability/splunk/lib"))

NAMES = {"postgres": "PostgreSQL", "mysql": "MySQL", "mongodb": "MongoDB", "sybase": "Sybase ASE"}
SECRETS = os.path.join(ROOT, "shared/secrets/runtime/secrets.env")
PG_LOG = os.path.join(ROOT, "runtime/logs/platform/workload_platform_postgres_kubernetes.log")
WORKLOAD_PODS = {"mysql": ("mysql", "mysql-sysbench-workload"), "mongodb": ("mongodb", "mongodb-ycsb-workload")}
RECOVERED = 0.9          # back to normal = at least 90% of the throughput before the test
MAX_WINDOW = 6 * 3600

# What each tool counts as "ops/sec" (Platform Overview), so differences can be explained.
MEANING = {
    "workload": {"mysql": "sysbench transactions/s", "postgres": "pgbench transactions/s",
                 "mongodb": "YCSB operations/s", "sybase": "runner operations/s"},
    "splunk": {"*": "the workload's own figure, forwarded (should match the workload)"},
    "newrelic": {"mysql": "MySQL queries/s (every statement, not transactions)",
                 "postgres": "commits + rollbacks/s (transactions)",
                 "mongodb": "MongoDB operation counters/s",
                 "sybase": "ASE transactions/s"},
    "pmm": {"mysql": "MySQL 'questions'/s (statements from clients, not transactions)",
            "postgres": "commits + rollbacks/s (transactions)",
            "mongodb": "MongoDB operation counters/s",
            "sybase": "not monitored by PMM"},
}


# --------------------------------------------------------------------------- helpers
def run(cmd, stdin=None, timeout=60):
    try:
        p = subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except Exception as exc:
        return 1, "", str(exc)


def kubectl(*args, stdin=None, timeout=40):
    return run(["kubectl", "--request-timeout=%ds" % min(timeout, 60), *args], stdin=stdin, timeout=timeout)


def iso_to_epoch(s):
    """RFC3339 (Z, +00:00, fractions) -> epoch seconds, or None."""
    if not s:
        return None
    s = s.strip().replace("Z", "+00:00")
    m = re.match(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d+)?([+-]\d\d:\d\d)?$", s)
    if not m:
        return None
    try:
        dt = datetime.fromisoformat(m.group(1) + (m.group(3) or "+00:00"))
    except ValueError:
        return None
    return dt.timestamp() + (float(m.group(2)) if m.group(2) else 0.0)


def hhmmss(t):
    return time.strftime("%H:%M:%S", time.localtime(t)) if t else "-"


def stamp(t):
    return time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(t)) if t else "-"


def dur(s):
    if s is None:
        return "-"
    s = int(round(s))
    return "%ds" % s if s < 60 else "%dm %02ds" % (s // 60, s % 60) if s < 3600 else "%dh %02dm" % (s // 3600, s % 3600 // 60)


def num(v, nd=0):
    return "-" if v is None else ("%." + str(nd) + "f") % v


def secret_env(key):
    v = os.environ.get(key, "")
    if v:
        return v
    try:
        for line in open(SECRETS):
            if line.startswith(key + "="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    except OSError:
        pass
    return ""


def parse_line(db, line):
    """The Splunk feed's own parser (one definition of a progress line)."""
    try:
        import workload_to_splunk as w
        return w.parse(db, line)
    except Exception:
        return None


# --------------------------------------------------------------------------- 2. samples
def pod_samples(db, start, end):
    ns, pod = WORKLOAD_PODS[db]
    rc, out, _ = kubectl("get", "pods", "-n", ns, "-o", "jsonpath={range .items[*]}{.metadata.name}{\"\\n\"}{end}")
    names = out.split() if rc == 0 else []
    pod = pod if pod in names else next((n for n in names if n.startswith(pod)), None)
    if not pod:
        return [], "workload pod not found (stopped and removed?)"
    since = datetime.fromtimestamp(start, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    rc, out, err = kubectl("logs", pod, "-n", ns, "--timestamps", "--since-time", since, timeout=60)
    if rc != 0:
        return [], "could not read the %s log (%s)" % (pod, (err.strip().splitlines() or ["no answer"])[-1][:100])
    rows = []
    for raw in out.splitlines():
        ts, _, line = raw.partition(" ")
        t = iso_to_epoch(ts)
        f = parse_line(db, line)
        if t and f and f.get("ops_per_sec") is not None and start <= t <= end + 60:
            rows.append((t, f["ops_per_sec"], f.get("latency_ms"), f.get("errors")))
    return rows, "%s/%s log" % (ns, pod)


def pg_samples(start, end):
    """pgbench progress lines carry seconds since the run began (no clock time). The last
    run in the log ends when the log was last written, so each line is placed at
    last-write - (last second - its second)."""
    try:
        lines = open(PG_LOG, errors="replace").read().splitlines()
        written = os.path.getmtime(PG_LOG)
    except OSError:
        return [], "pgbench log not found"
    if written < start:
        return [], "the pgbench log was last written %s, before this window" % stamp(written)
    stamped = []
    for line in lines:   # --progress-timestamp: "progress: <epoch> s, ..." (dbplat-workload-failover)
        m = re.match(r"progress:\s*([0-9]{9,}\.?[0-9]*)\s*s", line)
        f = parse_line("postgres", line) if m else None
        if m and f and f.get("ops_per_sec") is not None:
            stamped.append((float(m.group(1)), f["ops_per_sec"], f.get("latency_ms"), f.get("errors")))
    if stamped:
        return [r for r in stamped if start <= r[0] <= end + 60], "pgbench log (clock time on every line)"
    runs, cur, last = [], [], -1.0
    for line in lines:
        m = re.match(r"progress:\s*([0-9.]+)\s*s", line)
        f = parse_line("postgres", line) if m else None
        if not m or not f or f.get("ops_per_sec") is None:
            continue
        s = float(m.group(1))
        if s <= last and cur:
            runs.append(cur); cur = []
        cur.append((s, f)); last = s
    if cur:
        runs.append(cur)
    if not runs:
        return [], "no pgbench progress lines"
    last_s = runs[-1][-1][0]
    rows = [(written - (last_s - s), f["ops_per_sec"], f.get("latency_ms"), f.get("errors")) for s, f in runs[-1]]
    return rows, "pgbench log (clock times from the log's last write)"


# ---- Splunk (search inside the Splunk pod; password on stdin) ----------------------
def splunk_pod():
    pod = os.environ.get("SPLUNK_POD", "splunk-s1-standalone-0")
    rc, _, _ = kubectl("get", "pod", pod, "-n", "splunk", timeout=20)
    return pod if rc == 0 else None


def splunk_password():
    for name in ("splunk-s1-standalone-secret-v1", "splunk-splunk-secret"):
        rc, out, _ = kubectl("get", "secret", name, "-n", "splunk", "-o", "jsonpath={.data.password}", timeout=20)
        if rc == 0 and out.strip():
            try:
                return base64.b64decode(out.strip()).decode()
            except Exception:
                pass
    return ""


def splunk_search(query, timeout=90):
    """-> (rows, why-not). Rows are dicts."""
    pod = splunk_pod()
    if not pod:
        return None, "not deployed on this scope"
    pw = splunk_password()
    if not pw:
        return None, "admin password not found"
    script = ('IFS= read -r P; curl -sk -m 80 -u "admin:$P" https://localhost:8089/services/search/jobs/export '
              '--data-urlencode search@- -d output_mode=json')
    rc, out, err = kubectl("exec", "-i", "-n", "splunk", pod, "--", "sh", "-c", script,
                           stdin=pw + "\n" + "search " + query, timeout=timeout)
    if rc != 0:
        return None, "search failed (%s)" % ((err.strip().splitlines() or ["no answer"])[-1][:100])
    rows = []
    for line in out.splitlines():
        try:
            doc = json.loads(line)
        except ValueError:
            continue
        if isinstance(doc.get("result"), dict):
            rows.append(doc["result"])
    return rows, ""


def fnum(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def splunk_samples(db, start, end):
    q = ('index=main sourcetype="dbplat:workload" database="%s" earliest=%d latest=%d '
         '| table _time ops_per_sec latency_ms errors' % (db, int(start), int(end) + 60))
    rows, why = splunk_search(q)
    if rows is None:
        return [], "Splunk " + why
    out = []
    for r in rows:
        t = iso_to_epoch(str(r.get("_time", ""))) or fnum(r.get("_time"))
        ops = fnum(r.get("ops_per_sec"))
        if t and ops is not None:
            out.append((t, ops, fnum(r.get("latency_ms")), fnum(r.get("errors"))))
    if not out:
        return [], "Splunk: no workload figures for this window"
    return sorted(out), "Splunk dbplat:workload (the workload's own figures, forwarded)"


def workload_samples(db, scope, start, end):
    notes = []
    if scope != "docker":
        if db in WORKLOAD_PODS:
            rows, how = pod_samples(db, start, end)
            if rows:
                return rows, how, notes
            notes.append(how)
        elif db == "postgres":
            rows, how = pg_samples(start, end)
            if rows:
                return rows, how, notes
            notes.append(how)
    rows, how = splunk_samples(db, start, end)
    if rows:
        return rows, how, notes
    notes.append(how)
    return [], "", notes


GAP = 120          # samples further apart than this belong to different workload runs


def last_run(rows, tests=()):
    """Only the most recent workload run. A gap of more than 2 minutes starts a new run,
    unless a test overlaps the gap: then the gap is the test's outage, not a new run."""
    rows = sorted(rows)
    spans = [((r.get("start") or r.get("end")), r.get("end")) for r in tests if r.get("end")]
    for i in range(len(rows) - 1, 0, -1):
        a, b = rows[i - 1][0], rows[i][0]
        if b - a > GAP and not any(s <= b and e >= a - GAP for s, e in spans):
            return rows[i:]
    return rows


def step_s(rows):
    """The workload's normal interval between samples."""
    d = [b[0] - a[0] for a, b in zip(rows, rows[1:]) if b[0] > a[0]]
    return statistics.median(d) if d else 10.0


def outages(rows):
    """Stretches inside the run with no samples (the workload was stopped or reconnecting)."""
    st = step_s(rows)
    return [(a[0], b[0]) for a, b in zip(rows, rows[1:]) if b[0] - a[0] > max(15.0, 3 * st)]


def with_outages(rows):
    """The samples plus zero throughput across each outage, so a stopped workload shows as a dip."""
    st = step_s(rows)
    out = list(rows)
    for a, b in outages(rows):
        out += [(a + st, 0.0, None, None), (b - st, 0.0, None, None)]
    return sorted(out)


def summarise(rows, start, end):
    if not rows:
        return None
    ops = [r[1] for r in rows]
    lat = [r[2] for r in rows if r[2] is not None]
    err = [r[3] for r in rows if r[3] is not None]
    steady = ops[len(ops) // 10:] or ops      # skip the first 10% (warm-up)
    return {"samples": len(rows), "from": rows[0][0], "to": rows[-1][0], "duration_s": rows[-1][0] - rows[0][0],
            "ops_avg": statistics.mean(steady), "ops_median": statistics.median(steady),
            "ops_peak": max(ops), "ops_low": min(steady),
            "lat_avg": statistics.mean(lat) if lat else None, "lat_max": max(lat) if lat else None,
            "errors_max": max(err) if err else None, "error_samples": sum(1 for e in err if e and e > 0)}


def sparkline(rows, width=60):
    if not rows:
        return ""
    width = max(1, min(width, len(rows)))
    t0, t1 = rows[0][0], rows[-1][0]
    span = max(t1 - t0, 1)
    buckets = [[] for _ in range(width)]
    for t, o, *_ in rows:
        buckets[min(width - 1, int((t - t0) / span * width))].append(o)
    vals = [statistics.mean(b) if b else None for b in buckets]
    top = max(v for v in vals if v is not None) or 1
    bars = "▁▂▃▄▅▆▇█"
    return "".join(" " if v is None else bars[min(7, int(v / top * 7.999))] for v in vals)


def chart_data(db, name, rows, gaps, res, tools, s, most=400):
    """What the ACTIVITY panel draws (dbplat-insights-charts): throughput and latency over the
    run (at most 400 points, averaged), outages, test windows, and each tool's average."""
    k = max(1, -(-len(rows) // most))
    pts = []
    for i in range(0, len(rows), k):
        b = rows[i:i + k]
        lat = [r[2] for r in b if r[2] is not None]
        pts.append([round(b[0][0], 1), round(min(r[1] for r in b) if any(r[1] == 0 for r in b) else statistics.mean(r[1] for r in b), 1),
                    round(statistics.mean(lat), 2) if lat else None])
    label = {"newrelic": "New Relic", "pmm": "PMM", "splunk": "Splunk"}
    bars = ([{"label": "Workload", "ops": round(s["ops_avg"], 1), "note": MEANING["workload"][db]}] if s else []) + \
           [{"label": label[t], "ops": None if v["ops_avg"] is None else round(v["ops_avg"], 1),
             "note": v["measures"] if v["ops_avg"] is not None else v["why_not"]} for t, v in tools.items()]
    return {"database": name, "unit": MEANING["workload"][db], "points": pts,
            "outages": [[round(a, 1), round(b, 1)] for a, b in gaps],
            "tests": [{"test": t["test"], "outcome": t["outcome"], "start": t["start"], "end": t["end"],
                       "low": t.get("low"), "baseline": t.get("baseline"), "below_s": t.get("recovered_after_s")} for t in res],
            "tools": bars}


# --------------------------------------------------------------------------- 3. resilience
def ledger_tests(db, scope, start, end):
    try:
        import results_ledger
        recs = results_ledger.load()
    except Exception:
        return []
    out = []
    for r in recs:
        if r.get("database") != db or r.get("scope") != scope or r.get("check") != "OVERALL":
            continue
        s, e = r.get("start"), r.get("end")
        if not e:
            continue
        s = s or e
        if e >= start and s <= end:
            out.append(r)
    return sorted(out, key=lambda r: r.get("start") or r.get("end"))


def impact(rows, t0, t1, exclude=()):
    """Throughput before / lowest during / time back to normal for one test window.
    "Before" leaves out earlier tests and workload stops (exclude), so it is normal throughput;
    when the 3 minutes before hold under 30 s of clean samples, normal = the median of the clean
    samples within 5 minutes either side of the test (then of the whole run)."""
    before = [o for t, o, *_ in rows if t0 - 180 <= t < t0]
    if exclude:
        out = lambda t: not any(a <= t <= b for a, b in exclude)
        clean = [o for t, o, *_ in rows if t0 - 180 <= t < t0 and out(t)]
        around = [o for t, o, *_ in rows if out(t) and abs(t - t0) <= 300 and not (t0 <= t <= t1 + 60)]
        steady = [o for t, o, *_ in rows if out(t) and not (t0 <= t <= t1 + 60)]
        before, src = (clean, "before") if len(clean) >= 6 else (around, "around") if len(around) >= 3 \
            else (steady, "run") if len(steady) >= 3 else (before, "before")
    else:
        src = "before"
    base = statistics.median(before) if before else None
    near = [(t, o) for t, o, *_ in rows if t0 <= t <= t1 + 120]
    basis = {"run": "the run's normal %s", "around": "the normal %s around it"}.get(src, "the %s before it") % num(base)
    if before and not [r for r in rows if r[0] >= t0]:
        last = max(t for t, *_ in rows if t < t0)
        return {"baseline": base, "low": None, "low_at": None, "recovered_after_s": None,
                "note": "the workload stopped at %s, as the test started, and did not reconnect" % hhmmss(last)}
    if not near or not base:
        return {"baseline": base, "low": None, "low_at": None, "recovered_after_s": None,
                "note": "no workload samples just before or during the test"}
    low_t, low = min(near, key=lambda x: x[1])
    first_below = next((t for t, o in near if o < RECOVERED * base), None)
    back = next((t for t, o, *_ in rows if first_below and t > first_below and o >= RECOVERED * base), None)
    return {"baseline": base, "basis": basis, "low": low, "low_at": low_t, "low_pct": 100.0 * low / base if base else None,
            "below_from": first_below,
            "recovered_after_s": (back - first_below) if back and first_below else None,   # time below 90% of normal
            "note": "" if back or first_below is None else "not back to normal before the samples end"}


# --------------------------------------------------------------------------- 4. tools
def overview_widget(tool, db):
    title = NAMES[db] + " - ops/sec now"
    try:
        if tool == "newrelic":
            d = json.load(open(os.path.join(ROOT, "observability/newrelic/dashboards/dbplat-platform-overview.json")))
            for w in d["pages"][0]["widgets"]:
                if w["title"] == title:
                    return [c["nrql"] for c in w.get("candidates", [])]
        if tool == "pmm":
            d = json.load(open(os.path.join(ROOT, "observability/pmm/dashboards/dbplat-platform-overview.json")))
            for p in d["panels"]:
                if p.get("title") == title:
                    return [t["expr"] for t in p.get("targets", []) if t.get("expr")]
    except (OSError, ValueError, KeyError):
        pass
    return []


def newrelic_avg(db, start, end):
    key = secret_env("NEW_RELIC_USER_API_KEY")
    if not key or key.startswith("REPLACE_ME"):
        return None, "needs the New Relic User API key in ADMIN"
    qs = overview_widget("newrelic", db)
    if not qs:
        return None, "no Platform Overview query for " + NAMES[db]
    lic = secret_env("NEW_RELIC_LICENSE_KEY")
    endpoint = "https://api.eu.newrelic.com/graphql" if lic.lower().startswith("eu") else "https://api.newrelic.com/graphql"
    acct = secret_env("NEW_RELIC_ACCOUNT_ID")
    fd, hdr = tempfile.mkstemp()
    try:
        with os.fdopen(fd, "w") as fh:
            fh.write("API-Key: %s\nContent-Type: application/json\n" % key)
        os.chmod(hdr, 0o600)

        def gql(query, variables):
            rc, out, _ = run(["curl", "-sS", "-m", "60", "-H", "@" + hdr, endpoint, "--data-binary", "@-"],
                             stdin=json.dumps({"query": query, "variables": variables}), timeout=70)
            try:
                return json.loads(out) if rc == 0 else {}
            except ValueError:
                return {}
        if not acct.isdigit():
            doc = gql("{ actor { accounts { id } } }", {})
            accts = ((doc.get("data") or {}).get("actor") or {}).get("accounts") or []
            acct = str(accts[0]["id"]) if accts else ""
        if not acct:
            return None, "the User API key was not accepted"
        for q in qs:
            q = q.strip()
            cut = q.rfind(")") + 1          # only the outer query's time clause is replaced
            q = q[:cut] + re.sub(r"\s+(SINCE|UNTIL|TIMESERIES)\b.*$", "", q[cut:], flags=re.I)
            q += " SINCE %d UNTIL %d" % (int(start) * 1000, int(end) * 1000)
            doc = gql("query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }",
                      {"a": int(acct), "q": q})
            try:
                res = doc["data"]["actor"]["account"]["nrql"]["results"]
            except (KeyError, TypeError):
                continue
            vals = [v for r in res or [] for k, v in r.items() if isinstance(v, (int, float)) and not isinstance(v, bool)
                    and k not in ("beginTimeSeconds", "endTimeSeconds")]
            if vals:
                return float(vals[0]), ""
        return None, "no data for this window"
    finally:
        os.unlink(hdr)


def pmm_avg(db, start, end):
    if db == "sybase":
        return None, "PMM does not monitor Sybase ASE"
    rc, _, _ = kubectl("get", "pod", "pmm-0", "-n", "pmm", timeout=20)
    if rc != 0:
        return None, "not deployed on this scope"
    rc, b64, _ = kubectl("get", "secret", "pmm-secret", "-n", "pmm", "-o", "jsonpath={.data.PMM_ADMIN_PASSWORD}", timeout=20)
    try:
        pw = base64.b64decode(b64.strip()).decode() if rc == 0 and b64.strip() else ""
    except Exception:
        pw = ""
    if not pw:
        return None, "admin password not found"
    api = "https://127.0.0.1:8443/graph/api"

    def get(path):
        script = 'IFS= read -r p; curl -sk -m 50 -u "admin:$p" "%s%s"' % (api, path)
        rc, out, _ = kubectl("exec", "-i", "-n", "pmm", "pmm-0", "--", "sh", "-c", script, stdin=pw + "\n", timeout=60)
        try:
            return json.loads(out) if rc == 0 else None
        except ValueError:
            return None
    ds = get("/datasources") or []
    prom = [d for d in ds if isinstance(d, dict) and d.get("type") == "prometheus"]
    pick = [d for d in prom if d.get("name") == "Metrics"] or [d for d in prom if d.get("isDefault")] or prom
    if not pick:
        return None, "metrics data source not found"
    uid = pick[0]["uid"]
    from urllib.parse import quote
    for expr in overview_widget("pmm", db):
        expr = expr.replace("$__rate_interval", "2m")
        doc = get("/datasources/proxy/uid/%s/api/v1/query_range?query=%s&start=%d&end=%d&step=60"
                  % (uid, quote(expr, safe=""), int(start), int(end)))
        vals = []
        for series in ((doc or {}).get("data") or {}).get("result") or []:
            vals += [fnum(v) for _, v in series.get("values", []) if fnum(v) is not None]
        if vals:
            return statistics.mean(vals), ""
    return None, "no data for this window"


def splunk_avg(db, start, end):
    rows, why = splunk_search('index=main sourcetype="dbplat:workload" database="%s" earliest=%d latest=%d '
                              '| stats avg(ops_per_sec) as v' % (db, int(start), int(end)))
    if rows is None:
        return None, why
    v = fnum(rows[0].get("v")) if rows else None
    return (v, "") if v is not None else (None, "no data for this window")


# --------------------------------------------------------------------------- report
def main(argv):
    if len(argv) < 3 or argv[1] not in NAMES:
        print("usage: workload_insights.py <mysql|postgres|mongodb|sybase> <scope> [--minutes N]")
        return 2
    db, scope = argv[1], argv[2].lower()
    minutes = int(argv[argv.index("--minutes") + 1]) if "--minutes" in argv else 30
    now = time.time()
    name = NAMES[db]
    say = lambda s="": print(s, flush=True)

    if scope == "docker":
        say("[INFO] Insights covers Kubernetes and the cloud scopes (AWS, Azure, GCP). Docker is not supported yet.")
        return 0
    say("[STEP 1] The last workload run for %s on %s (from the workload's own output, last 6 hours)" % (name, scope))
    rows, source, notes = workload_samples(db, scope, now - MAX_WINDOW, now)
    for n in notes:
        say("[INFO] %s" % n)
    rows = last_run(rows, ledger_tests(db, scope, now - MAX_WINDOW, now))
    if rows:
        w0, w1 = rows[0][0], rows[-1][0]
        running = now - w1 < 45      # a sample within the last 45 s: still running
        how = "last workload run %s to %s, %s" % (stamp(w0), stamp(w1), "still running" if running else "ended")
        quiet = now - w1
        if quiet > max(15.0, 3 * step_s(rows)) and quiet < 600:
            how += "; no samples for the last %s (stopped or reconnecting)" % dur(quiet)
    else:
        w0, w1, running = now - minutes * 60, now, None
        how = "no workload figures in the last 6 hours - showing the last %d minutes" % minutes
    say("[OK] %s" % how)

    say("\n[STEP 2] Workload figures")
    s = summarise(rows, w0, w1)
    say("[OK] %d samples from %s" % (len(rows), source) if s else "[INFO] no workload samples found")

    say("\n[STEP 3] Tests during the workload (results ledger)")
    tests = ledger_tests(db, scope, w0, w1 + GAP)
    gaps = outages(rows) if rows else []
    filled = with_outages(rows) if rows else []
    res = []
    for r in tests:
        t0 = r.get("start") or r["end"]
        others = [((o.get("start") or o["end"]), o["end"] + 60) for o in tests if o is not r] + [(a, b + 60) for a, b in gaps] \
            + ([(rows[0][0], rows[0][0] + 60)] if rows else [])      # the first minute is warm-up
        imp = impact(filled, t0, r["end"], others) if rows else {"note": "no workload samples"}
        down = next(((g0, g1) for g0, g1 in gaps if g0 < t0 - step_s(rows) and g1 > t0), None)
        if down:   # the workload was already stopped when this test began (an earlier test)
            imp = {"baseline": imp.get("baseline"), "low": None, "low_at": None, "recovered_after_s": None,
                   "note": "the workload was already stopped (since %s, before this test began); it carried on at %s"
                           % (hhmmss(down[0]), hhmmss(down[1]))}
        res.append({"test": r["test"], "outcome": r["outcome"], "start": t0, "end": r["end"],
                    "duration_s": r.get("duration_s"), "run_id": r.get("run_id"), **imp})
    say("[OK] %d test run(s) overlapped the workload" % len(res))

    say("\n[STEP 4] What each monitoring tool saw (Platform Overview queries, same window)")
    tools = {}
    for tool, fn in (("newrelic", newrelic_avg), ("pmm", pmm_avg), ("splunk", splunk_avg)):
        try:
            v, why = fn(db, w0, w1)
        except Exception as exc:
            v, why = None, "check failed (%s)" % str(exc)[:80]
        if v is not None and v < 0:   # a rate from a counter that restarted (a new primary after a failover)
            v, why = None, "no usable figure: its counter restarted in this window (a new primary after the failover), so the rate came out negative (%s)" % num(v, 1)
        elif v is not None and v == 0:
            v, why = None, "no data for this window (it reported 0)"
        tools[tool] = {"ops_avg": v, "why_not": why,
                       "measures": MEANING[tool].get(db) or MEANING[tool].get("*", "")}
        say("[OK] %-9s %s" % (tool, num(v, 1) + " ops/s") if v is not None else "[INFO] %-9s not checked: %s" % (tool, why))

    # ---- findings: only from the numbers above
    F = []
    if s:
        F.append("%s ran its workload for %s at about %s %s on average (peak %s, lowest %s after warm-up)."
                 % (name, dur(s["duration_s"]), num(s["ops_avg"]), MEANING["workload"][db], num(s["ops_peak"]), num(s["ops_low"])))
        if s["lat_avg"] is not None:
            F.append("Latency averaged %s ms (worst sample %s ms)." % (num(s["lat_avg"], 1), num(s["lat_max"], 1)))
        if s["errors_max"] is not None:
            F.append("No errors were reported." if not s["error_samples"]
                     else "Errors appeared in %d of %d samples (highest %s)." % (s["error_samples"], s["samples"], num(s["errors_max"])))
    else:
        F.append("No workload figures were found for this window, so throughput and resilience under load cannot be shown.")
    for t in res:
        line = "%s (%s, %s): " % (t["test"].title(), t["outcome"], dur(t.get("duration_s")))
        if t.get("low") is not None and t["low"] >= RECOVERED * t["baseline"]:
            line += "no dip - throughput stayed at normal (lowest %s ops/s, %s%% of %s)." % (num(t["low"]), num(t.get("low_pct")), t.get("basis") or "the %s before it" % num(t["baseline"]))
        elif t.get("low") is not None:
            line += "throughput fell to %s ops/s (%s%% of %s)" % (num(t["low"]), num(t.get("low_pct")), t.get("basis") or "the %s before it" % num(t["baseline"]))
            line += (" and was below normal for %s." % dur(t["recovered_after_s"])) if t.get("recovered_after_s") is not None else "; %s." % (t.get("note") or "not back to normal before the samples end")
        else:
            line += (t.get("note") or "no workload samples around it").rstrip(".") + "."
        F.append(line)
    for a, b in gaps:
        F.append("The workload was stopped for %s (%s to %s) and then carried on."
                 % (dur(b - a), hhmmss(a), hhmmss(b)))
    if not res and s:
        F.append("No failover, replication or PITR test ran during this workload, so there is no resilience-under-load result yet.")
    if s:
        for tool, t in tools.items():
            if t["ops_avg"] is None:
                continue
            ratio = t["ops_avg"] / s["ops_avg"] if s["ops_avg"] else None
            if ratio is None:
                continue
            same = 0.8 <= ratio <= 1.25
            unit_differs = "not transactions" in t["measures"]
            verdict = (", so the two agree" if same else
                       ", a different unit, so the numbers differ" if unit_differs else
                       " - the same unit, so this gap is worth checking (is the tool collecting from this database?)")
            F.append("%s saw %s ops/s (%sx the workload's figure) -- it counts %s%s."
                     % ({"newrelic": "New Relic", "pmm": "PMM", "splunk": "Splunk"}[tool], num(t["ops_avg"], 1), "%.2f" % ratio,
                        t["measures"], verdict))

    # ---- report
    L = []
    L.append("# Workload Insights · %s · %s · %s" % (name, scope, stamp(now)))
    L.append("")
    L.append("Window: %s to %s (%s)." % (stamp(w0), stamp(w1), how))
    L.append("")
    L.append("## Findings")
    L += ["- " + f for f in F]
    L.append("")
    L.append("## 1. Workload")
    if s:
        L.append("Source: %s" % source)
        L.append("")
        L.append("| Measure | Value |")
        L.append("|---|---|")
        L.append("| Duration | %s (%d samples) |" % (dur(s["duration_s"]), s["samples"]))
        if gaps:
            L.append("| Stopped | %s |" % " · ".join("%s for %s" % (hhmmss(a), dur(b - a)) for a, b in gaps))
        L.append("| Throughput (%s) | average %s · median %s · peak %s · lowest %s |"
                 % (MEANING["workload"][db], num(s["ops_avg"]), num(s["ops_median"]), num(s["ops_peak"]), num(s["ops_low"])))
        L.append("| Latency (ms) | average %s · worst %s |" % (num(s["lat_avg"], 1), num(s["lat_max"], 1)))
        L.append("| Errors | %s |" % ("not reported by this workload" if s["errors_max"] is None else
                                     "none" if not s["error_samples"] else "%d samples, highest %s" % (s["error_samples"], num(s["errors_max"]))))
        L.append("")
        L.append("Throughput over the run:")
        L.append("")
        L.append("    " + sparkline(filled))
        L.append("    %s%s%s" % (hhmmss(rows[0][0]), " " * max(1, 60 - 16), hhmmss(rows[-1][0])))
    else:
        L.append("No workload figures found. " + "; ".join(notes))
    L.append("")
    L.append("## 2. Resilience under load")
    if res:
        L.append("| Test | Result | Took | Normal throughput | Lowest | Below normal for |")
        L.append("|---|---|---|---|---|---|")
        for t in res:
            L.append("| %s %s | %s | %s | %s | %s | %s |" % (t["test"], hhmmss(t["start"]), t["outcome"], dur(t.get("duration_s")),
                     num(t.get("baseline")), "-" if t.get("low") is None else "%s (%s%%)" % (num(t["low"]), num(t.get("low_pct"))),
                     dur(t.get("recovered_after_s")) if t.get("recovered_after_s") is not None else (t.get("note") or "-")))
    else:
        L.append("No test ran during this workload.")
    L.append("")
    L.append("## 3. What each monitoring tool saw (same window)")
    L.append("| Tool | Average ops/s | What it counts |")
    L.append("|---|---|---|")
    if s:
        L.append("| Workload (own) | %s | %s |" % (num(s["ops_avg"], 1), MEANING["workload"][db]))
    for tool, label in (("newrelic", "New Relic"), ("pmm", "PMM"), ("splunk", "Splunk")):
        t = tools[tool]
        L.append("| %s | %s | %s |" % (label, num(t["ops_avg"], 1) if t["ops_avg"] is not None else "not checked: " + t["why_not"], t["measures"]))
    L.append("")
    L.append("Every figure above comes from the workload output, the results ledger or the tools' own queries; nothing is estimated.")
    text = "\n".join(L) + "\n"

    out_dir = os.path.join(ROOT, "runtime/evidence/insights", scope)
    os.makedirs(out_dir, exist_ok=True)
    base = os.path.join(out_dir, "workload-insights-%s-%s" % (db, time.strftime("%Y%m%d_%H%M%S", time.localtime(now))))
    open(base + ".md", "w").write(text)
    json.dump({"database": db, "scope": scope, "generated": now, "window": {"start": w0, "end": w1, "running": running, "how": how},
               "workload": {"source": source, "summary": s, "samples": [list(r) for r in rows]},
               "tests": res, "tools": tools, "findings": F}, open(base + ".json", "w"), indent=1, default=str)

    say("INSIGHTS_CHART " + json.dumps(chart_data(db, name, filled, gaps, res, tools, s), separators=(",", ":")))
    say("\n" + "=" * 50 + "\n INSIGHTS REPORT\n" + "=" * 50)
    say(text)
    say("[OK] Saved: %s.md (and .json) -- Ask AI can read it: \"explain the latest Insights report\"" % os.path.relpath(base, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
