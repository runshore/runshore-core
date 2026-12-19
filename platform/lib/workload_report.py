#!/usr/bin/env python3
"""
platform/lib/workload_report.py  (dbplat-workload-report)

The data for the Workload Insights and Assessment Report: one workload run, turned into
measured figures with units, sources and periods. Same for MySQL, PostgreSQL, MongoDB and
Sybase; what is read for each database is in shared/config/report_metrics/<db>.json.

  input   runtime/evidence/workload/<scope>/<db>/<run>/run.json + samples.jsonl
          (saved by workload_sampler.py while the workload ran)
          runtime/results/results.jsonl (tests that ran during the workload)
          New Relic / PMM / Splunk (the same Platform Overview queries Insights uses; optional)
  output  runtime/evidence/reports/<scope>/<db>/<run>/report.json and report.md

Rules: only figures that were collected; nothing is estimated or filled in. A metric with no
samples is listed as NOT AVAILABLE with the reason. Every metric records its source, how it
was combined over the nodes, its unit and the period it covers. Calculated figures (average,
median, p95, ...) are labelled "calculated"; single samples are "measured".
Raw evidence is referenced, not changed. No AI here: the AI assessment (step 5) reads this
file and is saved separately. Read-only towards the databases and the tools.

  python3 platform/lib/workload_report.py <db> <scope> [--run <run id>] [--no-tools | --tools-from-insights]
"""
import json, math, os, statistics, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(HERE, "../.."))
sys.path.insert(0, HERE)
import workload_insights as wi          # reuse: summarise, outages, impact, ledger tests, tool readings

VERSION = 1
DBS = ("mysql", "postgres", "mongodb", "sybase")
TOOL_LABEL = {"newrelic": "New Relic", "pmm": "PMM", "splunk": "Splunk"}


def stamp(t):
    return time.strftime("%Y-%m-%d %H:%M:%S %Z", time.localtime(t)) if t else None


def r(v, nd=3):
    return None if v is None else round(v, nd)


def pct(values, p):
    """Nearest-rank percentile (no interpolation: the value is one that was seen)."""
    if not values:
        return None
    s = sorted(values)
    return s[max(0, min(len(s) - 1, math.ceil(p / 100.0 * len(s)) - 1))]


# --------------------------------------------------------------------------- input
def find_run(db, scope, run_id=None):
    base = os.path.join(ROOT, "runtime/evidence/workload", scope, db)
    if run_id:
        d = os.path.join(base, run_id)
        return d if os.path.isfile(os.path.join(d, "run.json")) else None
    try:
        runs = sorted(x for x in os.listdir(base) if os.path.isfile(os.path.join(base, x, "run.json")))
    except OSError:
        return None
    return os.path.join(base, runs[-1]) if runs else None


def load_samples(path):
    rows, bad = [], 0
    try:
        for line in open(path):
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except ValueError:
                bad += 1
    except OSError:
        pass
    return sorted(rows, key=lambda x: x.get("t", 0)), bad


def latest_insights(db, scope, w0, w1, now):
    """The newest Insights JSON for this database and scope, if recent and for the same window."""
    d = os.path.join(ROOT, "runtime/evidence/insights", scope)
    try:
        fs = sorted(f for f in os.listdir(d) if f.startswith("workload-insights-%s-" % db) and f.endswith(".json"))
    except OSError:
        return None
    if not fs:
        return None
    path = os.path.join(d, fs[-1])
    try:
        doc = json.load(open(path))
    except Exception:
        return None
    win = doc.get("window") or {}
    if now - float(doc.get("generated") or 0) > 900:
        return None
    if not win.get("start") or not win.get("end") or win["end"] < w0 or win["start"] > w1:
        return None
    return os.path.relpath(path, ROOT), doc


# --------------------------------------------------------------------------- one metric
def series(samples, m):
    """[(t, value)] for one metric: one value per sample time, nodes combined as the map says."""
    groups = {}
    for s in samples:
        if s.get("kind") != m["kind"]:
            continue
        if m.get("containers") is not None and s.get("container") not in m["containers"]:
            continue
        v = s.get(m["field"])
        if isinstance(v, bool) or not isinstance(v, (int, float)):
            continue
        t = round(float(s["t"]), 0)
        groups.setdefault(t, []).append(float(v))
    out = []
    how = m.get("combine_nodes", "sum")
    for t in sorted(groups):
        vs = groups[t]
        v = {"sum": sum(vs), "avg": statistics.mean(vs), "max": max(vs), "min": min(vs), "value": vs[0]}[how]
        out.append((t, v * m.get("scale", 1)))
    return out


def stats_of(pts, warmup_s=0):
    """Calculated figures over the run; the steady figures leave out the warm-up."""
    if not pts:
        return None
    vals = [v for _, v in pts]
    steady = [v for t, v in pts if t >= pts[0][0] + warmup_s] or vals
    return {"samples": len(vals), "from": pts[0][0], "to": pts[-1][0],
            "avg": r(statistics.mean(steady)), "median": r(statistics.median(steady)),
            "p95": r(pct(steady, 95)), "min": r(min(steady)), "max": r(max(vals)),
            "first": r(vals[0]), "last": r(vals[-1]),
            "steady_samples": len(steady)}


def thin(pts, most=300):
    """At most `most` points for charts (averages of neighbours; the zero of an outage is kept)."""
    if len(pts) <= most:
        return [[t, r(v)] for t, v in pts]
    k = -(-len(pts) // most)
    out = []
    for i in range(0, len(pts), k):
        b = pts[i:i + k]
        vs = [v for _, v in b]
        out.append([b[0][0], r(min(vs) if 0 in vs else statistics.mean(vs))])
    return out


# --------------------------------------------------------------------------- the report data
def build(db, scope, run_dir, tools_on=True, now=None):
    now = now or time.time()
    cfg = json.load(open(os.path.join(ROOT, "shared/config/report_metrics", db + ".json")))
    run = json.load(open(os.path.join(run_dir, "run.json")))
    samples, bad_lines = load_samples(os.path.join(run_dir, "samples.jsonl"))
    rel = lambda p: os.path.relpath(p, ROOT)
    kinds = {}
    for s in samples:
        kinds[s.get("kind")] = kinds.get(s.get("kind"), 0) + 1

    # the workload's own throughput, as Insights reads it (rows = (t, ops, latency, errors))
    wl = [s for s in samples if s.get("kind") == "workload" and isinstance(s.get("ops_per_sec"), (int, float))]
    rows = [(float(s["t"]), float(s["ops_per_sec"]), s.get("latency_ms"), s.get("errors")) for s in wl]
    w0 = rows[0][0] if rows else run.get("started")
    w1 = rows[-1][0] if rows else (run.get("ended") or now)
    summary = wi.summarise(rows, w0, w1) if rows else None
    gaps = wi.outages(rows) if len(rows) > 1 else []
    filled = wi.with_outages(rows) if rows else []
    warmup = 60.0                                         # Insights: the first minute is warm-up

    # tests that ran during the workload (results ledger), with their effect, as Insights does
    tests = wi.ledger_tests(db, scope, w0, w1 + wi.GAP) if rows else []
    res = []
    for t in tests:
        t0 = t.get("start") or t["end"]
        others = [((o.get("start") or o["end"]), o["end"] + 60) for o in tests if o is not t] + \
                 [(a, b + 60) for a, b in gaps] + [(rows[0][0], rows[0][0] + warmup)]
        imp = wi.impact(filled, t0, t["end"], others)
        res.append({"test": t.get("test"), "outcome": t.get("outcome"), "start": t0, "end": t["end"],
                    "duration_s": t.get("duration_s"), "run_id": t.get("run_id"), **imp})

    # metrics
    metrics, missing = [], []
    for m in cfg["metrics"]:
        pts = series(samples, m)
        st = stats_of(pts, warmup if m["kind"] == "workload" else 0)
        entry = {k: m[k] for k in ("id", "category", "label", "unit", "kind", "field", "source", "method")}
        entry["combine_nodes"] = m.get("combine_nodes", "sum")
        if m.get("containers") is not None:
            entry["containers"] = m["containers"]
        if st is None:
            why = ("no %s samples in this run" % m["kind"]) if not kinds.get(m["kind"]) else \
                  "the field '%s' was not in any %s sample" % (m["field"], m["kind"])
            entry.update(available=False, why_not=why)
            missing.append({"item": m["label"], "category": m["category"], "reason": why})
        else:
            entry.update(available=True, stats=st, series=thin(pts),
                         evidence_type="calculated from %d measured samples" % st["samples"])
        metrics.append(entry)

    # cross-check with the monitoring tools (same window, the Platform Overview queries).
    # tools_on == "insights": reuse the readings Insights has just taken for the same run (when
    # its window overlaps this run and it is at most 15 min old), so the tools are not asked twice.
    tools, tools_source = {}, "queried now (Platform Overview queries)"
    if tools_on == "insights" and rows:
        ins = latest_insights(db, scope, w0, w1, now)
        if ins:
            tools = {k: {"ops_avg": r(v.get("ops_avg"), 2), "why_not": v.get("why_not") or "", "measures": v.get("measures", "")}
                     for k, v in (ins[1].get("tools") or {}).items() if k in TOOL_LABEL}
            tools_source = "Insights report %s (same window)" % ins[0]
    for tool, fn in (("newrelic", wi.newrelic_avg), ("pmm", wi.pmm_avg), ("splunk", wi.splunk_avg)):
        if tool in tools:
            continue
        if not tools_on or not rows:
            tools[tool] = {"ops_avg": None, "why_not": "not checked (%s)" % ("--no-tools" if rows else "no workload samples"),
                           "measures": wi.MEANING[tool].get(db) or wi.MEANING[tool].get("*", "")}
            continue
        try:
            v, why = fn(db, w0, w1)
        except Exception as exc:
            v, why = None, "check failed (%s)" % str(exc)[:80]
        if v is not None and v <= 0:
            v, why = None, "no usable figure for this window (%s)" % wi.num(v, 1)
        tools[tool] = {"ops_avg": r(v, 2), "why_not": why if v is None else "",
                       "measures": wi.MEANING[tool].get(db) or wi.MEANING[tool].get("*", "")}

    # timeline: only what the timestamps show
    tl = [{"t": run.get("started"), "event": "workload START (the run's start)", "source": "run.json"}]
    if rows:
        tl.append({"t": rows[0][0], "event": "first workload figure", "source": "samples.jsonl"})
        med = summary["ops_median"] if summary else None
        up = next((t for t, o, *_ in rows if med and o >= 0.9 * med), None)
        if up:
            tl.append({"t": up, "event": "throughput reached 90%% of its median (%s %s)" % (wi.num(med), cfg["metrics"][0]["unit"]),
                       "source": "calculated"})
    for a, b in gaps:
        tl.append({"t": a, "event": "no workload figures for %s (stopped or reconnecting)" % wi.dur(b - a), "source": "samples.jsonl"})
    for t in res:
        tl.append({"t": t["start"], "event": "%s test started (%s)" % (t["test"], t["outcome"]), "source": "results ledger"})
        if t.get("low_at"):
            tl.append({"t": t["low_at"], "event": "lowest throughput during %s: %s (%s%% of normal)"
                       % (t["test"], wi.num(t.get("low")), wi.num(t.get("low_pct"))), "source": "calculated"})
    if rows:
        tl.append({"t": rows[-1][0], "event": "last workload figure", "source": "samples.jsonl"})
    if run.get("ended"):
        tl.append({"t": run["ended"], "event": "evidence collection ended (%s)" % (run.get("end_reason") or "?"), "source": "run.json"})
    tl = sorted([e for e in tl if e["t"]], key=lambda e: e["t"])
    for e in tl:
        e["at"] = stamp(e["t"])

    # limitations: stated, never hidden
    lim = [dict(x, kind="not collected by RunShore") for x in cfg.get("not_collected", [])]
    lim += [dict(x, kind="no data in this run") for x in missing]
    if not run.get("ended"):
        lim.append({"item": "Run still open", "category": "F", "reason": "the workload was still on when this was built; figures cover it so far", "kind": "partial"})
    if run.get("restarts"):
        lim.append({"item": "Evidence collection restarted %d time(s)" % run["restarts"], "category": "F",
                    "reason": "the first database sample after each restart has no rates", "kind": "partial"})
    if bad_lines:
        lim.append({"item": "%d unreadable sample line(s)" % bad_lines, "category": "F", "reason": "skipped", "kind": "partial"})
    for a, b in gaps:
        lim.append({"item": "Gap %s to %s" % (stamp(a), stamp(b)), "category": "F",
                    "reason": "no workload figures for %s; not filled in" % wi.dur(b - a), "kind": "gap"})

    # coverage of the brief's sections A-F
    cov = {}
    for c, name in cfg["categories"].items():
        have = [m["label"] for m in metrics if m["category"] == c and m["available"]]
        lack = [x["item"] for x in lim if x.get("category") == c and x["kind"] in ("not collected by RunShore", "no data in this run")]
        cov[c] = {"name": name, "measured": have, "not_available": lack}
    cov["F"] = {"name": "Workload timeline", "measured": [e["event"] for e in tl],
                "not_available": [x["item"] for x in lim if x.get("category") == "F" and x["kind"] == "not collected by RunShore"]}

    return {
        "report_version": VERSION, "generated": now, "generated_at": stamp(now),
        "assessment": {"database": db, "database_name": cfg["name"], "scope": scope,
                       "kube_context": run.get("kube_context"), "run_id": run.get("run_id"),
                       "workload_tool": cfg["workload_tool"],
                       "period": {"from": w0, "to": w1, "from_at": stamp(w0), "to_at": stamp(w1),
                                  "duration_s": r((w1 - w0) if w0 and w1 else None, 0)},
                       "ended": run.get("ended"), "end_reason": run.get("end_reason")},
        "evidence": {"run_json": rel(os.path.join(run_dir, "run.json")),
                     "samples": rel(os.path.join(run_dir, "samples.jsonl")),
                     "sample_counts": kinds, "interval_s": run.get("interval_s"), "stats_every_s": run.get("stats_every_s"),
                     "results_ledger": "runtime/results/results.jsonl",
                     "metric_map": "shared/config/report_metrics/%s.json" % db},
        "workload": {"summary": summary, "warmup_s": warmup, "unit": wi.MEANING["workload"][db],
                     "outages": [[a, b] for a, b in gaps], "series": thin([(t, o) for t, o, *_ in filled])},
        "metrics": metrics,
        "tests": res,
        "tools": tools,
        "tools_source": tools_source if tools_on and rows else "not checked",
        "timeline": tl,
        "limitations": lim,
        "coverage": cov,
        "rules": "Figures come only from the evidence files named above. 'calculated' = average, median, "
                 "95th percentile (nearest rank), min or max of the measured samples; steady figures leave out "
                 "the first %d s of the workload (warm-up). Nothing is estimated or filled in." % warmup,
    }


def markdown(d):
    a, L = d["assessment"], []
    L.append("# Workload Report data · %s · %s · run %s" % (a["database_name"], a["scope"], a["run_id"]))
    L.append("")
    L.append("Period: %s to %s. Built %s. Workload: %s." % (a["period"]["from_at"], a["period"]["to_at"], d["generated_at"], a["workload_tool"]))
    L.append("")
    L.append("| Category | Metric | Unit | Average | Median | p95 | Min | Max | Samples | Source |")
    L.append("|---|---|---|---|---|---|---|---|---|---|")
    for m in d["metrics"]:
        if m["available"]:
            s = m["stats"]
            L.append("| %s | %s | %s | %s | %s | %s | %s | %s | %d | %s |" % (m["category"], m["label"], m["unit"], s["avg"], s["median"],
                     s["p95"], s["min"], s["max"], s["samples"], m["source"]))
        else:
            L.append("| %s | %s | %s | NOT AVAILABLE: %s |||||| %s |" % (m["category"], m["label"], m["unit"], m["why_not"], m["source"]))
    L.append("")
    L.append("## Timeline")
    L += ["- %s  %s (%s)" % (e["at"], e["event"], e["source"]) for e in d["timeline"]]
    L.append("")
    L.append("## Tests during the workload")
    L += ["- %s %s at %s: %s" % (t["test"], t["outcome"], stamp(t["start"]), t.get("note") or ("lowest %s" % wi.num(t.get("low")))) for t in d["tests"]] or ["- none"]
    L.append("")
    L.append("## Monitoring tools, same window (%s)" % d.get("tools_source", ""))
    L += ["- %s: %s (%s)" % (TOOL_LABEL[k], v["ops_avg"] if v["ops_avg"] is not None else "not checked: " + v["why_not"], v["measures"]) for k, v in d["tools"].items()]
    L.append("")
    L.append("## Limitations")
    L += ["- [%s] %s: %s" % (x["kind"], x["item"], x["reason"]) for x in d["limitations"]] or ["- none"]
    L.append("")
    L.append(d["rules"])
    return "\n".join(L) + "\n"


def main(argv):
    if len(argv) < 3 or argv[1] not in DBS:
        print("usage: workload_report.py <mysql|postgres|mongodb|sybase> <scope> [--run <run id>] [--no-tools]")
        return 2
    db, scope = argv[1], argv[2].lower()
    run_id = argv[argv.index("--run") + 1] if "--run" in argv else None
    run_dir = find_run(db, scope, run_id)
    if not run_dir:
        print("[INFO] Workload Report: no saved workload run for %s on %s yet (runtime/evidence/workload/%s/%s/). "
              "START a workload; its evidence is saved while it runs." % (db, scope, scope, db))
        return 0
    tools_on = False if "--no-tools" in argv else ("insights" if "--tools-from-insights" in argv else True)
    d = build(db, scope, run_dir, tools_on=tools_on)
    out = os.path.join(ROOT, "runtime/evidence/reports", scope, db, d["assessment"]["run_id"])
    os.makedirs(out, exist_ok=True)
    tmp = os.path.join(out, "report.json.tmp")
    json.dump(d, open(tmp, "w"), indent=1, default=str)
    os.replace(tmp, os.path.join(out, "report.json"))
    open(os.path.join(out, "report.md"), "w").write(markdown(d))
    have = sum(1 for m in d["metrics"] if m["available"])
    print("[OK] Workload Report data: %d of %d metrics measured, %d tests, %d limitations stated"
          % (have, len(d["metrics"]), len(d["tests"]), len(d["limitations"])))
    # dbplat-report-run-label: name the run this data comes from; it can be days older than Insights' window
    p = d["assessment"]["period"]
    age_h = (time.time() - p["to"]) / 3600.0 if p.get("to") else 0.0
    older = ""
    if age_h > 6:
        older = " -- an earlier run, ended %s before this report" % (("%d day(s)" % int(round(age_h / 24))) if age_h >= 24 else ("%d hour(s)" % int(round(age_h))))
    print("[OK]   from the last saved workload run %s: %s to %s%s" % (d["assessment"]["run_id"], p["from_at"], p["to_at"], older))
    print("[OK] Saved: %s/report.json (and report.md)" % os.path.relpath(out, ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
