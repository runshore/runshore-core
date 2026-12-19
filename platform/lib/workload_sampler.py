#!/usr/bin/env python3
"""
platform/lib/workload_sampler.py  (dbplat-workload-sampler)

Saves what one workload run did, as evidence, while it runs -- for the Workload Report.
Same for MySQL, PostgreSQL, MongoDB and Sybase, on every scope. Works without Splunk,
PMM or New Relic: it reuses the collector code of the Splunk workload feed
(observability/splunk/lib/workload_to_splunk.py -- Feed/Stats, DockerFeed/DockerStats)
but writes to local files instead of sending anything.

  every 10 s  the workload's own progress lines, parsed     kind "workload"
  every 30 s  database counters per node (as rates)         kind "dbstats"
              CPU and memory per container                  kind "resources"

  workload_sampler.py start  <db> <scope> [run start, epoch]   (from workload_timer.sh arm)
  workload_sampler.py stop   <db> [reason]                     (from disarm / fire)
  workload_sampler.py status <db>

Output: runtime/evidence/workload/<scope>/<db>/<run id>/run.json and samples.jsonl
(run id = the run's start time, YYYYmmdd_HHMMSS). A restart (Mac restarted) appends to the
same run. It stops by itself 2 min after the workload time limit, or after
SAMPLER_MAX_HOURS (default 6) when there is no limit, so it never fills the disk.
Read-only towards the databases. Passwords are read by the reused code from the
Kubernetes secrets and passed on stdin; they are never written here.
Nothing printed here contains the word the app reads as "workload is on".
"""
import json, os, signal, subprocess, sys, time

ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
STATE = os.path.join(ROOT, "runtime/state/workload")
DBS = ("mysql", "postgres", "mongodb", "sybase")
INTERVAL = float(os.environ.get("SAMPLER_INTERVAL", "10"))
STATS_EVERY = float(os.environ.get("SAMPLER_STATS_EVERY", "30"))
MAX_HOURS = float(os.environ.get("SAMPLER_MAX_HOURS", "6"))
GRACE = 120          # seconds after the workload time limit


def say(msg):
    if os.environ.get("SAMPLER_QUIET") != "1":
        print(msg, flush=True)


def run_id(t):
    return time.strftime("%Y%m%d_%H%M%S", time.localtime(t))


def paths(db):
    return os.path.join(STATE, db + ".sampler.pid"), os.path.join(STATE, db + ".sampler.run"), \
           os.path.join(STATE, db + ".sampler.log")


def alive(db):
    pid_file = paths(db)[0]
    try:
        pid = int(open(pid_file).read().strip())
        os.kill(pid, 0)
    except (OSError, ValueError):
        return None
    try:
        cmd = subprocess.run(["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True).stdout
    except OSError:
        cmd = ""
    return pid if ("workload_sampler.py run " + db) in cmd else None


def read_json(path):
    try:
        return json.load(open(path))
    except Exception:
        return None


def write_json(path, doc):
    tmp = path + ".tmp"
    with open(tmp, "w") as fh:
        json.dump(doc, fh, indent=1)
    os.replace(tmp, path)


def timer_deadline(db):
    try:
        for line in open(os.path.join(STATE, db + ".timer")):
            if line.startswith("deadline="):
                return float(line.split("=", 1)[1])
    except (OSError, ValueError):
        pass
    return None


def kube_context(scope):
    """The exact --context the platform's own scripts use for this scope (resolve_scope.sh)."""
    if scope == "docker":
        return None
    rs = os.path.join(ROOT, "shared/env/resolve_scope.sh")
    if not os.path.isfile(rs):
        return ""
    try:
        p = subprocess.run(["bash", "-c", 'source "$0" >/dev/null 2>&1; printf %s "${KUBE_CONTEXT:-}"', rs],
                           capture_output=True, text=True, timeout=30, env=dict(os.environ, SCOPE=scope))
        return p.stdout.strip()
    except Exception:
        return ""


# ------------------------------------------------------------------ start / stop / status
def start(db, scope, t0):
    pid = alive(db)
    if pid:
        rd = (open(paths(db)[1]).read().strip() if os.path.exists(paths(db)[1]) else "")
        say("[INFO] Workload evidence: already on (%s)" % rd)
        return 0
    os.makedirs(STATE, exist_ok=True)
    rd = os.path.join("runtime/evidence/workload", scope, db, run_id(t0))
    log = open(paths(db)[2], "a")
    p = subprocess.Popen([sys.executable, os.path.abspath(__file__), "run", db, scope, str(int(t0))],
                         stdin=subprocess.DEVNULL, stdout=log, stderr=log, cwd=ROOT,
                         start_new_session=True, env=dict(os.environ, ROOT_DIR=ROOT))
    open(paths(db)[0], "w").write(str(p.pid))
    open(paths(db)[1], "w").write(rd)
    say("[INFO] Workload evidence: saved every %ds to %s/" % (int(INTERVAL), rd))
    return 0


def stop(db, reason):
    pid_file, run_file, _ = paths(db)
    rd = open(run_file).read().strip() if os.path.exists(run_file) else ""   # read before it ends
    pid = alive(db)
    if pid:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
        for _ in range(50):
            if not alive(db):
                break
            time.sleep(0.1)
    run_json = os.path.join(ROOT, rd, "run.json") if rd else ""
    doc = read_json(run_json) if run_json else None
    if doc is not None and not doc.get("ended"):            # it died without closing the run
        doc.update(ended=time.time(), end_reason=reason)
        write_json(run_json, doc)
    elif doc is not None and reason and doc.get("end_reason") in (None, "stopped"):
        doc["end_reason"] = reason
        write_json(run_json, doc)
    for f in (pid_file, run_file):
        try:
            os.remove(f)
        except OSError:
            pass
    if doc is not None:
        say("[INFO] Workload evidence saved: %s/ (%d samples)" % (rd, doc.get("samples", 0)))
    return 0


def status(db):
    pid = alive(db)
    rd = open(paths(db)[1]).read().strip() if os.path.exists(paths(db)[1]) else ""
    print("Workload evidence: %s" % (("on, " + rd) if pid else "off"))
    return 0


# ------------------------------------------------------------------ the sampling loop
def run(db, scope, t0):
    lib = os.path.join(ROOT, "observability/splunk/lib")
    sys.path.insert(0, lib)
    import workload_to_splunk as w
    docker = scope == "docker"
    ctx = kube_context(scope)
    if ctx:
        orig = w.kubectl
        w.kubectl = lambda *a, **k: orig("--context", ctx, *a, **k)
    feed = w.DockerFeed() if docker else w.Feed()
    stats = w.DockerStats() if docker else w.Stats()

    rid = run_id(t0)
    out_dir = os.path.join(ROOT, "runtime/evidence/workload", scope, db, rid)
    os.makedirs(out_dir, exist_ok=True)
    run_json, samples = os.path.join(out_dir, "run.json"), os.path.join(out_dir, "samples.jsonl")
    doc = read_json(run_json) or {
        "database": db, "scope": scope, "run_id": rid, "started": t0,
        "kube_context": ctx if ctx else ("docker" if docker else "(current context)"),
        "interval_s": INTERVAL, "stats_every_s": STATS_EVERY,
        "source": "workload_sampler.py: workload progress lines (workload pod log / platform log), "
                  "database counters per node and CPU/memory per container -- the Splunk feed's collectors",
        "kinds": {"workload": "the workload tool's own progress line, parsed (ops_per_sec, latency_ms, errors, ...)",
                  "dbstats": "database counters per node; *_per_sec = change since the previous sample / seconds",
                  "resources": "kubectl top: cpu_millicores, memory_mib per container"},
        "samples": 0, "counts": {}, "ended": None, "end_reason": None, "restarts": 0}
    if doc.get("sampler_started"):
        doc["restarts"] = doc.get("restarts", 0) + 1
    doc["sampler_started"] = time.time()
    doc["ended"], doc["end_reason"] = None, None
    write_json(run_json, doc)

    state = {"stop": None}
    signal.signal(signal.SIGTERM, lambda *_: state.update(stop="stopped"))
    signal.signal(signal.SIGINT, lambda *_: state.update(stop="stopped"))
    last_stats, seen_timer = 0.0, False
    print(time.strftime("%H:%M:%S"), "sampler", db, scope, rid, "context", doc["kube_context"], flush=True)
    while state["stop"] is None:
        now = time.time()
        dl = timer_deadline(db)
        seen_timer = seen_timer or dl is not None
        if dl is not None and now > dl + GRACE:
            state["stop"] = "time limit"; break
        if dl is None and seen_timer:
            state["stop"] = "workload stopped"; break
        if now - t0 > MAX_HOURS * 3600:
            state["stop"] = "sampler limit of %g h" % MAX_HOURS; break
        events = []
        try:
            events += [e for e in feed.collect() if e["event"].get("database") == db]
        except Exception as exc:
            print(time.strftime("%H:%M:%S"), "workload lines:", str(exc)[:160], flush=True)
        if now - last_stats >= STATS_EVERY:
            last_stats = now
            for get in (getattr(stats, db), stats.resources):
                try:
                    events += [e for e in get(now) if e["event"].get("database") == db]
                except Exception as exc:
                    print(time.strftime("%H:%M:%S"), get.__name__, str(exc)[:160], flush=True)
        if events:
            with open(samples, "a") as fh:
                for e in events:
                    kind = e.get("sourcetype", "x:other").split(":", 1)[1]
                    row = {"t": e.get("time", now), "kind": kind}
                    row.update({k: v for k, v in e["event"].items() if k != "database"})
                    fh.write(json.dumps(row, separators=(",", ":"), default=str) + "\n")
                    doc["counts"][kind] = doc["counts"].get(kind, 0) + 1
            doc["samples"] = sum(doc["counts"].values())
            doc["last_sample"] = now
            write_json(run_json, doc)
        slept = 0.0
        while slept < INTERVAL and state["stop"] is None:
            time.sleep(0.5); slept += 0.5
    doc["ended"], doc["end_reason"] = time.time(), state["stop"]
    write_json(run_json, doc)
    print(time.strftime("%H:%M:%S"), "sampler ended:", state["stop"], doc["samples"], "samples", flush=True)
    for f in paths(db)[:2]:
        try:
            if f.endswith(".pid") and open(f).read().strip() != str(os.getpid()):
                continue
            os.remove(f)
        except OSError:
            pass
    return 0


def main(argv):
    if len(argv) < 3 or argv[1] not in ("start", "stop", "status", "run") or argv[2] not in DBS:
        print("usage: workload_sampler.py start <db> <scope> [start] | stop <db> [reason] | status <db>")
        return 2
    cmd, db = argv[1], argv[2]
    if cmd == "start":
        scope = (argv[3] if len(argv) > 3 and argv[3] else "kubernetes").lower()
        t0 = float(argv[4]) if len(argv) > 4 and argv[4].isdigit() else time.time()
        return start(db, scope, t0)
    if cmd == "stop":
        return stop(db, argv[3] if len(argv) > 3 and argv[3] else "stopped")
    if cmd == "status":
        return status(db)
    return run(db, argv[3], float(argv[4]))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
