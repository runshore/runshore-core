#!/usr/bin/env python3
"""platform/lib/results_ledger.py  (dbplat-results-ledger)

One record per test check, for every database and scope, built from the evidence
files the tests already write (the tests themselves are unchanged):

  PITR        db-platform/<db>/runtime/evidence/<scope>/assessment_<YYYYmmdd_HHMMSS>_result.*
  FAILOVER    runtime/failover/<db>/<scope>/<run>/result.txt   (PostgreSQL "HA TEST" too)
  REPLICATION runtime/replication/<db>/<scope>/<run>/result.txt

  runtime/results/results.jsonl  (append-only; one JSON object per line)
    id, run_id, test_id (MYSQL-PITR), check (OVERALL | STEP-<n|name> | ORDER-<n>),
    check_id (MYSQL-PITR-ORDER-5001), database, scope, test, outcome (PASS|FAIL),
    detail, start, end (epoch), duration_s, platform_version + commit (what the
    repository was at when the test finished), evidence (path)

  python3 platform/lib/results_ledger.py sync     -> adds what is new, prints counts
  python3 platform/lib/results_ledger.py show [N] -> the last N records
A run that is still going (no verdict yet, file younger than 3 h) is left for later.
"""
import glob, hashlib, json, os, re, subprocess, sys, time

ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
LEDGER = os.path.join(ROOT, "runtime/results/results.jsonl")
DBS = ("mysql", "postgres", "mongodb", "sybase")
RUNNING_GRACE = 3 * 3600

_version_cache = {}


def version_at(epoch):
    """VERSION file and short commit of the repository at that moment (from git history)."""
    try:
        sha = subprocess.run(["git", "-C", ROOT, "rev-list", "-1", "--before=@%d" % int(epoch), "HEAD"],
                             capture_output=True, text=True, timeout=20).stdout.strip()
    except Exception:
        sha = ""
    if not sha:
        return "unversioned", ""
    if sha not in _version_cache:
        v = subprocess.run(["git", "-C", ROOT, "show", sha + ":VERSION"], capture_output=True, text=True).stdout.strip()
        _version_cache[sha] = v or "unversioned"
    return _version_cache[sha], sha[:7]


def run_start(name):
    m = re.search(r"(\d{8})_(\d{6})", name)
    if not m:
        return None
    try:
        return time.mktime(time.strptime(m.group(1) + m.group(2), "%Y%m%d%H%M%S"))
    except ValueError:
        return None


def utc_stamp(text, field="Timestamp"):
    pattern = r"^\s*" + re.escape(field) + r"\s*:\s*(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)Z"
    m = re.search(pattern, text, re.M)
    if not m:
        return None
    import calendar
    return calendar.timegm(time.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S"))
def record(db, scope, test, run_id, check, outcome, detail, start, end, evidence):
    test_id = "%s-%s" % (db.upper(), test)
    rid = hashlib.sha1(("%s|%s" % (evidence, check)).encode()).hexdigest()[:16]
    dur = round(end - start) if start and end and 0 <= end - start < 86400 else None
    ver, commit = version_at(end)
    return {"id": rid, "run_id": run_id, "test_id": test_id, "check": check,
            "check_id": "%s-%s" % (test_id, check), "database": db, "scope": scope, "test": test,
            "outcome": outcome, "detail": detail[:300], "start": start, "end": end, "duration_s": dur,
            "platform_version": ver, "commit": commit, "evidence": evidence}


def pitr_start(path, text, db, run_id, end):
    """(start epoch, where it came from) for one PITR run (dbplat-pitr-timing), or
    (None, "not recorded"). Only a time 10 s to 6 h before the end is believed.
    PITR result files are named when they are WRITTEN (the end), so the name is
    not a start time. In order:
      1. a "Start : <UTC>Z" line in the result
      2. the run's own log (db-platform/<db>/runtime/logs/*<run_id>*): when it was created
      3. the earliest epoch the test wrote into the result (e.g. the backup name
         pitr-demo-...-<epoch>: the backup is taken at the start of the test)
      4. the run id time (UTC), only when it is clearly before the end"""
    ok = lambda t: t is not None and 10 <= end - t <= 6 * 3600
    t = utc_stamp(text, "Start")
    if ok(t):
        return t, "Start line"
    for lg in sorted(glob.glob(os.path.join(ROOT, "db-platform", db, "runtime", "logs", "*%s*" % run_id))):
        try:
            t = getattr(os.stat(lg), "st_birthtime", None)
        except OSError:
            t = None
        if ok(t):
            return t, "run log created"
    eps = [int(e) for e in re.findall(r"(?<!\d)(1[6-9]\d{8})(?!\d)", text) if ok(int(e))]
    if eps:
        return min(eps), "first step in the result"
    m = re.search(r"(\d{8})_(\d{6})", run_id)
    if m:
        import calendar
        st = time.strptime(m.group(1) + m.group(2), "%Y%m%d%H%M%S")
        t = calendar.timegm(st)    # run ids are written in UTC (a local reading gave Sybase on Docker exactly 1 h)
        if ok(t):
            return t, "run id"
    return None, "not recorded"


def parse_pitr(path, db, scope):
    text = open(path, errors="replace").read()
    m = re.search(r"^\s*Result\s*:\s*(PASS|FAIL)", text, re.M)
    if not m:
        return []
    rel = os.path.relpath(path, ROOT)
    run_id = re.sub(r"_result\..*$", "", os.path.basename(path))
    end = utc_stamp(text, "Timestamp") or os.path.getmtime(path)
    start, _ = pitr_start(path, text, db, run_id, end)   # dbplat-pitr-timing
    out = [record(db, scope, "PITR", run_id, "OVERALL", m.group(1), "PITR assessment", start, end, rel)]
    seen = set()
    for sm in re.finditer(r"^\s+([A-Za-z0-9_]+)\.sh\s*:\s*(PASS|FAIL)\s*$", text, re.M):
        name = "STEP-" + sm.group(1).upper().replace("_", "-")
        if name not in seen:
            seen.add(name)
            out.append(record(db, scope, "PITR", run_id, name, sm.group(2), sm.group(0).strip(), start, end, rel))
    for om in re.finditer(r"^\s*(\d{4,5})\s*[|\s].*?\b(PASS|FAIL)\s*$", text, re.M):
        name = "ORDER-" + om.group(1)
        if name not in seen:
            seen.add(name)
            out.append(record(db, scope, "PITR", run_id, name, om.group(2), om.group(0).strip(), start, end, rel))
    return out


def scorecard(text):
    """Rows of a '... SCORECARD' table: [(name, PASS|FAIL, line)]."""
    rows, on = [], False
    for line in text.splitlines():
        if "SCORECARD" in line:
            on = True
            continue
        if on:
            m = re.match(r"^\s*([A-Za-z][A-Za-z0-9 /().-]*?)\s{2,}.*\b(PASS|FAIL)\s*$", line)
            if m and not m.group(1).strip().startswith(("Check", "Order", "Platform", "Assessment :")):
                rows.append((m.group(1).strip(), m.group(2), line.strip()))
    return rows


def steps_verdict(text):
    """Overall verdict of a FAILOVER / REPLICATION result file, None while unknown."""
    if re.search(r"TEST PASSED", text):
        return "PASS"
    if re.search(r"TEST FAILED", text):
        return "FAIL"
    m = re.findall(r"^\s*[A-Z]+ REPLICATION:\s*(PASS|FAIL)", text, re.M)
    if m:
        return m[-1]
    rows = scorecard(text)
    if rows:
        return "FAIL" if any(r[1] == "FAIL" for r in rows) else "PASS"
    m = re.findall(r"^\s*(?:Result|Replicated rows):\s*(PASS|FAIL)", text, re.M)
    return m[-1] if m else None


def slug(name):
    return re.sub(r"[^A-Z0-9]+", "-", name.upper()).strip("-")[:40]


def parse_steps(path, db, scope, test):
    text = open(path, errors="replace").read()
    rel = os.path.relpath(path, ROOT)
    run_id = os.path.basename(os.path.dirname(path))
    end = os.path.getmtime(path)
    verdict = steps_verdict(text)
    if verdict is None:
        if time.time() - end <= RUNNING_GRACE:
            return []               # still running
        verdict = "FAIL"            # never finished
    start = run_start(run_id)
    title = next((l.strip() for l in text.splitlines() if re.search(r"(FAILOVER|HA|REPLICATION)", l) and "—" in l), test)
    detail = title if verdict == "PASS" else (re.findall(r"^\[FAIL\].*$", text, re.M) or ["did not finish"])[-1]
    out = [record(db, scope, test, run_id, "OVERALL", verdict, detail, start, end, rel)]
    parts = re.split(r"^\[STEP (\d+)\]\s*(.*)$", text, flags=re.M)
    for i in range(1, len(parts) - 2, 3):
        n, name, body = parts[i], parts[i + 1].strip(), parts[i + 2]
        if re.search(r"^\[FAIL\]", body, re.M):
            oc, d = "FAIL", re.findall(r"^\[FAIL\].*$", body, re.M)[0]
        elif re.search(r"^\[(OK|PASS)\]", body, re.M) or verdict == "PASS":
            oc, d = "PASS", name
        else:
            continue
        out.append(record(db, scope, test, run_id, "STEP-%s" % n, oc, "%s: %s" % (name, d), start, end, rel))
    for name, oc, line in scorecard(text):
        out.append(record(db, scope, test, run_id, "CHECK-" + slug(name), oc, line, start, end, rel))
    return out


def scan():
    recs = []
    for db in DBS:
        for path in glob.glob(os.path.join(ROOT, "db-platform", db, "runtime/evidence/*/assessment_*_result.*")):
            recs += parse_pitr(path, db, os.path.basename(os.path.dirname(path)))
        for test, folder in (("FAILOVER", "failover"), ("REPLICATION", "replication")):
            for path in glob.glob(os.path.join(ROOT, "runtime", folder, db, "*/*/result.txt")):
                recs += parse_steps(path, db, os.path.basename(os.path.dirname(os.path.dirname(path))), test)
    return recs


def load():
    try:
        return [json.loads(l) for l in open(LEDGER) if l.strip()]
    except (OSError, ValueError):
        return []


def sync():
    have = {r["id"] for r in load()}
    new = [r for r in sorted(scan(), key=lambda r: (r["end"] or 0)) if r["id"] not in have]
    if new:
        os.makedirs(os.path.dirname(LEDGER), exist_ok=True)
        with open(LEDGER, "a") as f:
            for r in new:
                f.write(json.dumps(r) + "\n")
    return new


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "sync"
    if cmd == "sync":
        new = sync()
        total = len(load())
        runs = {(r["evidence"]) for r in new}
        print("[OK] results ledger: %d new check(s) from %d run(s); %d in total (%s)"
              % (len(new), len(runs), total, os.path.relpath(LEDGER, ROOT)))
    elif cmd == "show":
        n = int(sys.argv[2]) if len(sys.argv) > 2 else 20
        for r in load()[-n:]:
            print("%-32s %-4s %-10s %s  v%s" % (r["check_id"], r["outcome"], r["scope"],
                                               time.strftime("%Y-%m-%d %H:%M", time.localtime(r["end"])), r["platform_version"]))
    else:
        print(__doc__); sys.exit(2)


if __name__ == "__main__":
    main()
