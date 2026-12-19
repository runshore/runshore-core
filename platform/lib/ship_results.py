#!/usr/bin/env python3
"""platform/lib/ship_results.py  (dbplat-results-ship)

Brings the results ledger up to date (results_ledger.py) and sends every record a
deployed monitoring tool has not had yet -- all databases, every scope:

  Splunk     sourcetype dbplat:assessment (Kubernetes: HEC inside the pod; Docker: HEC
             on localhost with the token Splunk DEPLOY saved)
  New Relic  DbplatTestResult events (Event API; insert key + account ID from ADMIN)
  PMM        metrics into PMM's metrics store (dbplat_test_result, dbplat_test_run_result,
             dbplat_test_run_duration_seconds), admin password on stdin

What each tool already has: runtime/state/results/<tool>.sent (record ids). The first
send includes the whole history. Secrets are never printed or put on a command line.
Run after every action from the app (backend) and by each tool's DEPLOY:
  python3 platform/lib/ship_results.py [--dry-run]
"""
import json, os, re, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(HERE, "../.."))
os.environ["ROOT_DIR"] = ROOT
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "observability/splunk/lib"))
import results_ledger  # noqa: E402

STATE = os.path.join(ROOT, "runtime/state/results")
SECRETS = os.path.join(ROOT, "shared/secrets/runtime/secrets.env")
DRY = "--dry-run" in sys.argv


def run(cmd, stdin=None, timeout=60):
    try:
        p = subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout + p.stderr
    except Exception as exc:
        return 1, str(exc)


def run_split(cmd, stdin=None, timeout=60):
    """Like run(), but stdout and stderr apart (dbplat-pmm-import-answer): kubectl
    adds notes on stderr (for example 'Defaulted container "pmm" out of: pmm,
    pmm-init (init)' on the cloud PMM pod) that are not PMM's answer."""
    try:
        p = subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except Exception as exc:
        return 1, "", str(exc)


def import_answer(rc, out, err):
    """(accepted, what to report) for one PMM import attempt."""
    code = out.strip()[-3:]
    if rc == 0 and code in ("200", "204"):
        return True, code
    note = next((l.strip() for l in err.splitlines() if l.strip() and not l.startswith("Defaulted container")), "")
    return False, "HTTP %s%s" % (code if code.isdigit() else "none", (" -- " + note[:160]) if note else "")


def ok(cmd):
    return run(cmd, timeout=20)[0] == 0


def secret_env(key):
    try:
        for line in open(SECRETS):
            if line.startswith(key + "="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    except OSError:
        pass
    return ""


def running(container):
    rc, out = run(["docker", "inspect", "-f", "{{.State.Running}}", container], timeout=20)
    return rc == 0 and out.strip().startswith("true")


def sent_ids(tool):
    try:
        return set(open(os.path.join(STATE, tool + ".sent")).read().split())
    except OSError:
        return set()


def mark_sent(tool, ids):
    os.makedirs(STATE, exist_ok=True)
    with open(os.path.join(STATE, tool + ".sent"), "a") as f:
        for i in ids:
            f.write(i + "\n")


def batches(seq, n):
    for i in range(0, len(seq), n):
        yield seq[i:i + n]


# ---------------------------------------------------------------- Splunk
def splunk_sender():
    import workload_to_splunk as w
    if ok(["kubectl", "--request-timeout=15s", "get", "svc", "splunk-s1-standalone-service", "-n", "splunk"]):
        return "kubernetes", w.Feed()
    if running(os.environ.get("SPLUNK_CONTAINER", "splunk-assessment")):
        return "docker", w.DockerFeed()
    return None, None


def ship_splunk(records):
    where, feed = splunk_sender()
    if not feed:
        return "not deployed"
    done = []
    for b in batches(records, 200):
        events = [{"time": r["end"], "host": "%s-tests" % r["database"], "source": "dbplat-results",
                   "sourcetype": "dbplat:assessment", "index": "main", "event": r} for r in b]
        if DRY or feed.send(events):
            done += [r["id"] for r in b]
        else:
            return "%d sent, then Splunk refused (%s)" % (len(done), where)
    return done, where


# ---------------------------------------------------------------- New Relic
def nr_deployed():
    return ok(["kubectl", "--request-timeout=15s", "get", "ns", "newrelic"]) or running("newrelic-infra-monitor")


def ship_newrelic(records):
    if not nr_deployed():
        return "not deployed"
    key, acct, lic = secret_env("NEW_RELIC_INSERT_KEY"), secret_env("NEW_RELIC_ACCOUNT_ID"), secret_env("NEW_RELIC_LICENSE_KEY")
    if not key or not acct.isdigit():
        return "needs New Relic Insert Key and Account ID in ADMIN"
    host = "insights-collector.eu01.nr-data.net" if lic.lower().startswith("eu") else "insights-collector.newrelic.com"
    url = "https://%s/v1/accounts/%s/events" % (host, acct)
    fd, hdr = tempfile.mkstemp()
    with os.fdopen(fd, "w") as fh:
        fh.write("X-Insert-Key: %s\nContent-Type: application/json\n" % key)
    done, now = [], time.time()
    try:
        for b in batches(records, 500):
            evs = []
            for r in b:
                e = {"eventType": "DbplatTestResult"}
                e.update({k: v for k, v in r.items() if v is not None and k != "id"})
                e["record_id"] = r["id"]
                if r["end"] and now - r["end"] < 23 * 3600:   # older timestamps are not accepted: kept as ended_at
                    e["timestamp"] = int(r["end"])
                e["ended_at"] = int(r["end"] or now)
                evs.append(e)
            if DRY:
                done += [r["id"] for r in b]
                continue
            rc, out = run(["curl", "-sS", "-m", "30", "-H", "@" + hdr, "-X", "POST", url, "--data-binary", "@-"],
                          stdin=json.dumps(evs))
            if rc == 0 and '"success":true' in out.replace(" ", ""):
                done += [r["id"] for r in b]
            else:
                return "%d sent, then New Relic refused (%s)" % (len(done), out.strip()[:120] or "no answer")
    finally:
        os.unlink(hdr)
    return done, host


# ---------------------------------------------------------------- PMM
def pmm_exec():
    if ok(["kubectl", "--request-timeout=15s", "get", "pod", "pmm-0", "-n", "pmm"]):
        rc, b64 = run(["kubectl", "get", "secret", "pmm-secret", "-n", "pmm", "-o", "jsonpath={.data.PMM_ADMIN_PASSWORD}"])
        import base64
        pw = base64.b64decode(b64.strip()).decode() if rc == 0 and b64.strip() else ""
        return "kubernetes", ["kubectl", "exec", "-i", "-n", "pmm", "pmm-0", "--"], pw
    rc, out = run(["docker", "ps", "--format", "{{.Names}} {{.Image}}"], timeout=20)
    c = next((l.split()[0] for l in out.splitlines() if "pmm-server" in l), None) if rc == 0 else None
    if c:
        rc, pw = run(["docker", "exec", c, "sh", "-c", 'printf %s "${PMM_ADMIN_PASSWORD:-${GF_SECURITY_ADMIN_PASSWORD:-admin}}"'])
        return "docker", ["docker", "exec", "-i", c], pw.strip() if rc == 0 else "admin"
    return None, None, None


def esc(v):
    return str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def prom_lines(r):
    ms = int((r["end"] or time.time()) * 1000)
    val = 1 if r["outcome"] == "PASS" else 0
    lab = lambda d: ",".join('%s="%s"' % (k, esc(v)) for k, v in d.items())
    base = {"database": r["database"], "scope": r["scope"], "test": r["test"]}
    out = ["dbplat_test_result{%s} %d %d" % (lab(dict(base, check=r["check"], check_id=r["check_id"],
                                                       version=r["platform_version"], run_id=r["run_id"])), val, ms)]
    if r["check"] == "OVERALL":
        out.append("dbplat_test_run_result{%s} %d %d" % (lab(base), val, ms))
        if r.get("duration_s") is not None:
            out.append("dbplat_test_run_duration_seconds{%s} %d %d" % (lab(base), r["duration_s"], ms))
    return out


def ship_pmm(records):
    where, ex, pw = pmm_exec()
    if not ex:
        return "not deployed"
    if not pw:
        return "PMM admin password not found"
    paths = ["/victoriametrics/api/v1/import/prometheus", "/prometheus/api/v1/import/prometheus"]
    done = []
    for b in batches(sorted(records, key=lambda r: r["end"] or 0), 1000):
        body = "\n".join(l for r in b for l in prom_lines(r)) + "\n"
        if DRY:
            done += [r["id"] for r in b]
            continue
        accepted, answer = False, ""
        for path in paths:
            script = ('IFS= read -r p; curl -sk -m 60 -o /dev/null -w "%%{http_code}" -u "admin:$p" '
                      '-X POST --data-binary @- "https://127.0.0.1:8443%s"' % path)
            accepted, answer = import_answer(*run_split(ex + ["sh", "-c", script], stdin=pw + "\n" + body))
            if accepted:
                paths = [path]
                break
        if not accepted:
            return "%d sent, then PMM refused the import (%s)" % (len(done), answer)
        done += [r["id"] for r in b]
    return done, where


def main():
    new = results_ledger.sync()
    allrec = results_ledger.load()
    print("[OK] results ledger: %d new check(s), %d in total" % (len(new), len(allrec)))
    rc = 0
    for tool, fn in (("splunk", ship_splunk), ("newrelic", ship_newrelic), ("pmm", ship_pmm)):
        have = sent_ids(tool)
        todo = [r for r in allrec if r["id"] not in have]
        if not todo:
            print("[OK] %-8s up to date" % tool)
            continue
        res = fn(todo)
        if isinstance(res, str):
            if res == "not deployed":
                print("[INFO] %-8s not deployed -- %d result(s) wait for it" % (tool, len(todo)))
            else:
                print("[WARN] %-8s %s" % (tool, res)); rc = 1
            continue
        ids, where = res
        if not DRY:
            mark_sent(tool, ids)
        print("[OK] %-8s %d result(s) sent (%s)%s" % (tool, len(ids), where, " [dry run]" if DRY else ""))
    return rc


if __name__ == "__main__":
    sys.exit(main())
