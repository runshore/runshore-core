#!/usr/bin/env python3
"""
platform/lib/workload_assessment.py  (dbplat-workload-assessment)

The AI part of the Workload Insights and Assessment Report: a read-only assessment of ONE
report.json (made by workload_report.py), saved separately as ai.json / ai.md next to it.
Same for every database and scope.

What the model gets: the report's figures only (metrics with units and calculated stats,
tests, tool readings, timeline, limitations, coverage). It gets NO tools, so it cannot run
anything, query anything or change anything. Every finding it returns must carry a label --
measured, calculated, trend, possible_explanation, recommendation -- and the ids of the
evidence it rests on. RunShore then checks each finding:
  - every cited id must exist in report.json
  - every number it quotes for a metric must match that metric's figure (within 1%)
  - measured / calculated / trend findings must cite at least one metric, test or tool
A finding that fails is NOT shown as a finding; it is kept under "rejected" with the reason.

Settings are the ones Ask AI uses (ADMIN): ANTHROPIC_API_KEY, ANTHROPIC_MODEL,
ANTHROPIC_BASE_URL, looked up in shared/secrets/runtime/secrets.env, anthropic.env, the
environment, then anthropic.env.example (never for the key). The key is sent only in the
request header; it is never printed or saved.

  python3 platform/lib/workload_assessment.py <db> <scope> [--run <run id>]
"""
import hashlib, json, os, re, ssl, sys, time, urllib.error, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(HERE, "../.."))
DBS = ("mysql", "postgres", "mongodb", "sybase")
PROMPT_VERSION = 1
LABELS = ("measured", "calculated", "trend", "possible_explanation", "recommendation")
SECTIONS = ["Executive summary", "Workload characteristics", "Throughput observations",
            "Query performance observations", "Database health findings", "Infrastructure observations",
            "Potential bottlenecks", "Risks and operational concerns", "Recommendations", "Evidence references"]
STATS = ("avg", "median", "p95", "min", "max", "first", "last")


# --------------------------------------------------------------------------- settings (as Ask AI)
def placeholder(v):
    u = (v or "").strip().upper()
    return u == "" or any(c in u for c in "<>*") or "REPLACE" in u or "CHANGE_ME" in u or "CHANGEME" in u or u.startswith("YOUR")


def env_value(path, name):
    try:
        for line in open(path):
            line = line.strip()
            if line.startswith(name + "="):
                return line.split("=", 1)[1].strip().strip("\"'")
    except OSError:
        pass
    return ""


def setting(name):
    d = os.environ.get("DBPLAT_SETTINGS_DIR") or os.path.join(ROOT, "shared/secrets/runtime")
    for f in ("secrets.env", "anthropic.env"):
        v = env_value(os.path.join(d, f), name)
        if not placeholder(v):
            return v
    v = os.environ.get(name, "").strip()
    if not placeholder(v):
        return v
    if name != "ANTHROPIC_API_KEY":
        v = env_value(os.path.join(d, "anthropic.env.example"), name)
        if not placeholder(v):
            return v
    return ""


# --------------------------------------------------------------------------- what the model sees
def model_input(rep):
    """The report without chart series (figures only), with an id for every piece of evidence."""
    ev = {}
    metrics = []
    for m in rep["metrics"]:
        e = {k: m.get(k) for k in ("id", "category", "label", "unit", "source", "method", "combine_nodes", "available")}
        if m.get("available"):
            e["stats"] = {k: m["stats"].get(k) for k in ("samples", "steady_samples") + STATS}
        else:
            e["why_not"] = m.get("why_not")
        metrics.append(e)
        ev[m["id"]] = "metric"
    tests = []
    for i, t in enumerate(rep.get("tests", [])):
        tid = "test:%d" % i
        ev[tid] = "test"
        tests.append(dict({k: t.get(k) for k in ("test", "outcome", "duration_s", "baseline", "low", "low_pct",
                                                    "recovered_after_s", "note", "basis")}, id=tid,
                          start_at=time.strftime("%H:%M:%S", time.localtime(t["start"])) if t.get("start") else None))
    tools = []
    for k, v in (rep.get("tools") or {}).items():
        ev["tool:" + k] = "tool"
        tools.append(dict(v, id="tool:" + k))
    tl = []
    for i, e in enumerate(rep.get("timeline", [])):
        ev["timeline:%d" % i] = "timeline"
        tl.append({"id": "timeline:%d" % i, "at": e.get("at"), "event": e.get("event"), "source": e.get("source")})
    lim = []
    for i, x in enumerate(rep.get("limitations", [])):
        ev["limitation:%d" % i] = "limitation"
        lim.append(dict(x, id="limitation:%d" % i))
    ev["workload"] = "workload"
    doc = {"assessment": rep["assessment"], "workload_summary": rep["workload"].get("summary"),
           "workload_unit": rep["workload"].get("unit"), "warmup_s": rep["workload"].get("warmup_s"),
           "metrics": metrics, "tests": tests, "tools": tools, "timeline": tl, "limitations": lim,
           "coverage": rep.get("coverage"), "rules": rep.get("rules")}
    return doc, ev


SYSTEM = """You assess one database workload run for RunShore, a database assessment platform.
You are read-only: you have no tools and you only interpret the JSON evidence given to you.

Rules (mandatory):
- Use ONLY figures that are in the evidence. Never invent a metric, value, unit, time or cause.
- Every finding carries exactly one label:
  measured             a figure taken from the evidence as it is (cite the metric/test/tool)
  calculated           a figure the evidence already calculated (avg, median, p95, min, max) or a simple
                       ratio of two cited figures -- show the inputs
  trend                a change over the run that the timeline, the stats (first/last/min/max) or a test shows
  possible_explanation a cause that would fit the evidence but is NOT proven by it -- say what would confirm it
  recommendation       an action, with the evidence that prompts it
- Do not call anything a bottleneck, fault or risk unless cited figures show it; otherwise say the evidence
  does not show one.
- Where data is missing, say so and cite the limitation id. A metric with available=false is NOT zero.
- "p95" in stats is the 95th percentile of 10 s / 30 s samples, not a per-query latency percentile.
- Different tools count different things (see each tool's "measures"); do not treat a difference in units
  as a discrepancy.
- Quote numbers with the unit given. When you quote a metric's figure, also put it in "values".

Answer with ONE JSON object and nothing else:
{"sections": [{"title": <one of the section titles>, "findings": [
   {"statement": "...", "label": "measured|calculated|trend|possible_explanation|recommendation",
    "evidence": ["<metric id>", "test:0", "tool:newrelic", "timeline:3", "limitation:2", "workload"],
    "values": [{"metric": "<metric id>", "stat": "avg|median|p95|min|max|first|last", "value": <number>}]}]}],
 "overall_conclusion": "...", "confidence": "high|medium|low", "confidence_reason": "..."}
Section titles, in this order: """ + "; ".join(SECTIONS) + """.
"Evidence references" may list the main evidence ids with one line each. Keep statements short and plain."""


# --------------------------------------------------------------------------- checks
def validate(ans, rep, ev):
    metric = {m["id"]: m for m in rep["metrics"]}
    kept, rejected = [], []
    titles = {s.lower(): s for s in SECTIONS}
    for sec in ans.get("sections", []) if isinstance(ans, dict) else []:
        title = titles.get(str(sec.get("title", "")).strip().lower())
        out = {"title": title or str(sec.get("title")), "findings": []}
        for f in sec.get("findings", []) or []:
            why = []
            if not isinstance(f, dict) or not str(f.get("statement", "")).strip():
                rejected.append({"section": out["title"], "finding": f, "why": ["no statement"]}); continue
            if title is None:
                why.append("unknown section title")
            if f.get("label") not in LABELS:
                why.append("label %r is not one of %s" % (f.get("label"), ", ".join(LABELS)))
            refs = f.get("evidence") or []
            unknown = [r for r in refs if r not in ev]
            if unknown:
                why.append("cites evidence that is not in the report: %s" % ", ".join(map(str, unknown)))
            if f.get("label") in ("measured", "calculated", "trend") and \
                    not any(ev.get(r) in ("metric", "test", "tool", "workload", "timeline") for r in refs):
                why.append("a %s finding must cite a metric, test, tool or timeline entry" % f.get("label"))
            for v in f.get("values") or []:
                m = metric.get(v.get("metric"))
                if m is None:
                    why.append("quotes metric %r that is not in the report" % v.get("metric")); continue
                if not m.get("available"):
                    why.append("quotes %s, which has no data in this run" % m["id"]); continue
                if v.get("stat") not in STATS:
                    why.append("unknown figure %r for %s" % (v.get("stat"), m["id"])); continue
                real, got = m["stats"].get(v["stat"]), v.get("value")
                if not isinstance(got, (int, float)) or real is None or abs(got - real) > max(0.01 * abs(real), 0.001):
                    why.append("%s %s quoted as %r; the report has %r" % (m["id"], v["stat"], got, real))
                elif v["metric"] not in refs:
                    refs.append(v["metric"])
            if why:
                rejected.append({"section": out["title"], "finding": f, "why": why})
            else:
                out["findings"].append({"statement": f["statement"].strip(), "label": f["label"],
                                        "evidence": refs, "values": f.get("values") or []})
        if title:
            kept.append(out)
    return kept, rejected


# --------------------------------------------------------------------------- the call
def tls_context():
    """The certificates to check the API's HTTPS certificate with (dbplat-ai-tls). Python from python.org
    on macOS ships with none of its own, so the call failed with CERTIFICATE_VERIFY_FAILED; then use
    SSL_CERT_FILE, certifi when installed, or the system list (/etc/ssl/cert.pem, macOS and most Linux)."""
    ctx = ssl.create_default_context()
    if ctx.cert_store_stats().get("x509_ca", 0):
        return ctx
    cands = [os.environ.get("SSL_CERT_FILE")]
    try:
        import certifi
        cands.append(certifi.where())
    except ImportError:
        pass
    cands += ["/etc/ssl/cert.pem", "/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt"]
    for f in cands:
        if f and os.path.isfile(f):
            return ssl.create_default_context(cafile=f)
    return ctx


def ask(system, user, key, model, base):
    body = json.dumps({"model": model, "max_tokens": 4096, "system": system,
                       "messages": [{"role": "user", "content": user}]}).encode()
    req = urllib.request.Request(base.rstrip("/") + "/v1/messages", data=body, method="POST",
                                 headers={"content-type": "application/json", "x-api-key": key,
                                          "anthropic-version": "2023-06-01"})
    try:
        with urllib.request.urlopen(req, timeout=120, context=tls_context() if req.full_url.startswith("https:") else None) as r:
            doc = json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        try:
            msg = json.loads(e.read().decode()).get("error", {}).get("message", "")
        except Exception:
            msg = ""
        raise RuntimeError("Anthropic API error (HTTP %d)%s" % (e.code, (": " + msg[:200]) if msg else ""))
    except (urllib.error.URLError, TimeoutError) as e:
        raise RuntimeError("Anthropic API not reachable (%s)" % str(getattr(e, "reason", e))[:120])
    text = "".join(b.get("text", "") for b in doc.get("content", []) if b.get("type") == "text")
    return text, doc.get("stop_reason"), doc.get("usage")


def parse_json(text):
    t = text.strip()
    m = re.search(r"```(?:json)?\s*(.*?)```", t, re.S)
    if m:
        t = m.group(1).strip()
    if not t.startswith("{"):
        i, j = t.find("{"), t.rfind("}")
        t = t[i:j + 1] if i >= 0 and j > i else t
    return json.loads(t)


def markdown(a):
    L = ["# AI assessment · %s · %s · run %s" % (a["database"], a["scope"], a["run_id"]), "",
         "Model %s · generated %s · status %s · from report.json %s" % (a["model"], a["generated_at"], a["status"], a["report_sha256"][:12]),
         "", "Labels: measured, calculated, trend, possible explanation, recommendation. Every finding was checked "
         "against report.json; findings that failed are listed at the end and are not findings.", ""]
    for s in a["sections"]:
        L.append("## " + s["title"])
        L += ["- [%s] %s  (evidence: %s)" % (f["label"].replace("_", " "), f["statement"], ", ".join(f["evidence"]) or "-")
              for f in s["findings"]] or ["- (nothing that passed the checks)"]
        L.append("")
    if a.get("overall_conclusion"):
        L += ["## Overall conclusion", a["overall_conclusion"], "",
              "Confidence: %s -- %s" % (a.get("confidence"), a.get("confidence_reason")), ""]
    if a["rejected"]:
        L.append("## Rejected by RunShore's checks (not findings)")
        L += ["- %s: %s -- %s" % (r["section"], (r["finding"] or {}).get("statement", "?") if isinstance(r["finding"], dict) else "?",
                                   "; ".join(r["why"])) for r in a["rejected"]]
    return "\n".join(L) + "\n"


def main(argv):
    if len(argv) < 3 or argv[1] not in DBS:
        print("usage: workload_assessment.py <mysql|postgres|mongodb|sybase> <scope> [--run <run id>]")
        return 2
    db, scope = argv[1], argv[2].lower()
    base_dir = os.path.join(ROOT, "runtime/evidence/reports", scope, db)
    run_id = argv[argv.index("--run") + 1] if "--run" in argv else None
    if not run_id:
        try:
            runs = sorted(x for x in os.listdir(base_dir) if os.path.isfile(os.path.join(base_dir, x, "report.json")))
        except OSError:
            runs = []
        run_id = runs[-1] if runs else None
    rp = os.path.join(base_dir, run_id or "-", "report.json")
    if not run_id or not os.path.isfile(rp):
        print("[INFO] AI assessment: no report data for %s on %s yet -- run DATABASE -> Insights after a workload first." % (db, scope))
        return 0
    raw = open(rp, "rb").read()
    rep = json.loads(raw)
    key, model, base = setting("ANTHROPIC_API_KEY"), setting("ANTHROPIC_MODEL"), setting("ANTHROPIC_BASE_URL") or "https://api.anthropic.com"
    if not key or not model:
        print("[INFO] AI assessment not made: %s is not set (ADMIN -> Ask AI settings). The report data is unchanged."
              % ("ANTHROPIC_API_KEY" if not key else "ANTHROPIC_MODEL"))
        return 0
    doc, ev = model_input(rep)
    print("[STEP] AI assessment of %s (run %s): sending the report's figures only (no tools) to %s" % (db, run_id, model), flush=True)
    now = time.time()
    status, sections, rejected, extra, err, usage = "ok", [], [], {}, None, None
    try:
        text, stop, usage = ask(SYSTEM, "Evidence (report.json, figures only):\n" + json.dumps(doc, default=str), key, model, base)
        try:
            ans = parse_json(text)
        except ValueError:
            ans, status, err = {}, "failed", "the answer was not valid JSON%s" % (" (it was cut off)" if stop == "max_tokens" else "")
        sections, rejected = validate(ans, rep, ev)
        extra = {k: ans.get(k) for k in ("overall_conclusion", "confidence", "confidence_reason")} if isinstance(ans, dict) else {}
        kept = sum(len(s["findings"]) for s in sections)
        if status == "ok" and kept == 0:
            status, err = "failed", "no finding passed the checks"
        elif status == "ok" and rejected:
            status = "partial"
    except RuntimeError as exc:
        status, err = "failed", str(exc)
    out = {"assessment_version": PROMPT_VERSION, "database": db, "scope": scope, "run_id": run_id,
           "generated": now, "generated_at": time.strftime("%Y-%m-%d %H:%M:%S %Z", time.localtime(now)),
           "model": model, "status": status, "error": err, "usage": usage,
           "report": os.path.relpath(rp, ROOT), "report_sha256": hashlib.sha256(raw).hexdigest(),
           "read_only": "the model was given the report's figures only and no tools",
           "sections": sections, "rejected": rejected, **extra}
    d = os.path.dirname(rp)
    tmp = os.path.join(d, "ai.json.tmp")
    json.dump(out, open(tmp, "w"), indent=1, default=str)
    os.replace(tmp, os.path.join(d, "ai.json"))
    open(os.path.join(d, "ai.md"), "w").write(markdown(out))
    kept = sum(len(s["findings"]) for s in sections)
    print("[%s] AI assessment %s: %d findings passed the checks, %d rejected%s"
          % ("OK" if status != "failed" else "WARN", status, kept, len(rejected), (" -- " + err) if err else ""))
    print("[OK] Saved: %s/ai.json (and ai.md), separate from report.json" % os.path.relpath(d, ROOT))
    return 0 if status != "failed" else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
