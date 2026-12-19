#!/usr/bin/env python3
"""
observability/splunk/lib/workload_to_splunk.py  (dbplat-workload-feed)

Sends every database workload's own progress lines to Splunk, so Splunk shows
the workload (transactions per second, latency, errors) next to the database's
logs. One process for all four databases on the current scope (Kubernetes, or
Docker with FEED_SCOPE=docker -- see dbplat-splunk-docker below):

  MySQL      sysbench pod mysql/mysql-sysbench-workload      "[ 10s ] ... tps: 171.20 ..."
  PostgreSQL pgbench progress in the platform's workload log  "progress: 5.0 s, 812.3 tps, ..."
  MongoDB    YCSB pod mongodb/mongodb-ycsb-workload           "... 480.2 current ops/sec; ..."
  Sybase     runner log inside the ASE pod                    "SYBASE_PROGRESS ... ops_sec=90.91 ..."

Every 10 s it collects new lines and posts them in one batch to Splunk HEC from
inside the Splunk pod (kubectl exec ... curl https://localhost:8088). The HEC
token is read from the Splunk secret and passed on stdin -- never printed and
never on a command line. Databases that are not deployed are simply skipped.

Splunk: index=main sourcetype="dbplat:workload"  fields: database, ops_per_sec,
latency_ms, errors, line, plus each tool's extra figures (see parse(), dbplat-report-fields).
Also every 30 s (dbplat-db-stats): sourcetype="dbplat:dbstats" (InnoDB / pg_stat_database /
serverStatus / ASE counters per node, as rates) and sourcetype="dbplat:resources" (CPU, memory
per container, from the Kubernetes metrics server).
"""
import json, os, re, subprocess, sys, time, base64

ROOT = os.environ.get("ROOT_DIR") or os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
NS_SPLUNK = os.environ.get("SPLUNK_NAMESPACE", "splunk")
SPLUNK_POD = os.environ.get("SPLUNK_POD", "splunk-s1-standalone-0")
SECRETS = ["splunk-s1-standalone-secret-v1", "splunk-splunk-secret"]
INTERVAL = float(os.environ.get("WORKLOAD_FEED_INTERVAL", "10"))
PG_LOG = os.path.join(ROOT, "runtime/logs/platform/workload_platform_postgres_kubernetes.log")


def kubectl(*args, stdin=None, timeout=30):
    try:
        p = subprocess.run(["kubectl", *args], input=stdin, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout
    except Exception:
        return 1, ""


def num(pattern, line):
    m = re.search(pattern, line)
    return float(m.group(1)) if m else None


def ycsb_latency(line):
    """dbplat-report-fields-ycsb: YCSB status blocks as this platform's YCSB prints them,
    "[READ AverageLatency(us)=643.36] [UPDATE-FAILED AverageLatency(us)=30000321]"
    -> {"READ": 643.36, "UPDATE-FAILED": 30000321.0}  (microseconds; average only)"""
    return {op: float(v) for op, v in re.findall(r"\[([A-Z][A-Z-]*) AverageLatency\(us\)=([0-9.]+)\]", line)}


def parse(db, line):
    """-> dict of fields, or None if the line is not a progress line.
    ops_per_sec, latency_ms and errors are the common fields. dbplat-report-fields: each
    tool's extra figures follow -- only what that tool prints, nothing derived. What
    latency_ms means differs by tool: sysbench p95, pgbench average, YCSB first average
    (YCSB here prints only an average per operation: <op>_avg_ms; latency_ms = READ average)."""
    if db == "mysql" and "tps:" in line:
        rwo = re.search(r"\(r/w/o: ([0-9.]+)/([0-9.]+)/([0-9.]+)\)", line)
        return {"ops_per_sec": num(r"tps: ([0-9.]+)", line),
                "latency_ms": num(r"lat \(ms,95%\): ([0-9.]+)", line),
                "errors": num(r"err/s: ([0-9.]+)", line),
                "threads": num(r"thds: ([0-9]+)", line),
                "qps": num(r"qps: ([0-9.]+)", line),
                "reads_per_sec": float(rwo.group(1)) if rwo else None,
                "writes_per_sec": float(rwo.group(2)) if rwo else None,
                "other_per_sec": float(rwo.group(3)) if rwo else None,
                "reconnects_per_sec": num(r"reconn/s: ([0-9.]+)", line)}
    if db == "postgres" and line.startswith("progress:"):
        return {"ops_per_sec": num(r", ([0-9.]+) tps", line),
                "latency_ms": num(r"lat ([0-9.]+) ms", line),
                "errors": num(r"([0-9]+) failed", line),
                "latency_stddev_ms": num(r"stddev ([0-9.]+)", line)}
    if db == "mongodb" and "current ops/sec" in line:
        f = {"ops_per_sec": num(r"([0-9.]+) current ops/sec", line),
             "latency_ms": (lambda us: us / 1000 if us is not None else None)(num(r"Avg(?:erage)?=([0-9.]+)", line)),
             "errors": None}
        for op, us in ycsb_latency(line).items():
            f[op.lower().replace("-", "_") + "_avg_ms"] = us / 1000
        if f.get("read_avg_ms") is not None:     # dbplat-mongodb-latency: YCSB READ average
            f["latency_ms"] = f["read_avg_ms"]
        return f
    if db == "sybase" and "SYBASE_PROGRESS" in line:
        return {"ops_per_sec": num(r"ops_sec=([0-9.]+)", line),
                "latency_ms": None,
                "errors": num(r"failed=([0-9]+)", line),
                "elapsed_s": num(r"elapsed=([0-9.]+)", line),
                "operations": num(r"operations=([0-9]+)", line)}
    return None


class Feed:
    def __init__(self):
        self.last = {}          # source -> last timestamp / offset seen
        self.token = None

    # ---- sources -------------------------------------------------------
    def pod_lines(self, db, ns, pod, container=None):
        """New lines from a pod's log, using kubectl --timestamps to avoid repeats."""
        key = f"{ns}/{pod}"
        args = ["logs", pod, "-n", ns, "--timestamps"]
        if container:
            args += ["-c", container]
        since = self.last.get(key)
        args += ["--since-time", since] if since else ["--since=30s"]
        rc, out = kubectl(*args)
        if rc != 0:
            return []
        rows = []
        for raw in out.splitlines():
            ts, _, line = raw.partition(" ")
            if since and norm(ts) <= norm(since):
                continue
            self.last[key] = ts
            rows.append((ts, line))
        return rows

    def pg_lines(self):
        try:
            size = os.path.getsize(PG_LOG)
        except OSError:
            return []
        off = self.last.get("pg")
        if off is None:          # first look: start from now, never resend history
            self.last["pg"] = size
            return []
        if size < off:           # log was restarted
            off = 0
        with open(PG_LOG, "r", errors="replace") as f:
            f.seek(off)
            data = f.read()
            self.last["pg"] = f.tell()
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        return [(now, l) for l in data.splitlines()]

    def sybase_lines(self):
        rc, out = kubectl("get", "pods", "-n", "sybase", "-o",
                          "jsonpath={range .items[*]}{.metadata.name}{\"\\n\"}{end}")
        pod = next((p for p in out.split() if p.startswith("platform-sybase-")), None)
        if rc != 0 or not pod:
            return []
        rc, out = kubectl("exec", "-n", "sybase", "-c", "sybase", pod, "--",
                          "sh", "-c", "tail -n 50 /tmp/sybase_workload_runtime.log 2>/dev/null")
        rows, since = [], self.last.get("sybase")
        for line in out.splitlines():
            ts = line.split(" ", 1)[0]
            if "SYBASE_PROGRESS" not in line or (since and ts <= since):
                continue
            self.last["sybase"] = ts
            rows.append((ts, line))
        return rows

    def collect(self):
        events = []
        sources = [
            ("mysql", lambda: self.pod_lines("mysql", "mysql", "mysql-sysbench-workload")),
            ("postgres", self.pg_lines),
            ("mongodb", lambda: self.pod_lines("mongodb", "mongodb", "mongodb-ycsb-workload")),
            ("sybase", self.sybase_lines),
        ]
        for db, get in sources:
            for ts, line in get():
                fields = parse(db, line.strip())
                if fields is None:
                    continue
                ev = {"database": db, "line": line.strip()[:400]}
                ev.update({k: v for k, v in fields.items() if v is not None})
                events.append({"time": to_epoch(ts), "host": f"{db}-workload", "source": "dbplat-workload",
                               "sourcetype": "dbplat:workload", "index": "main", "event": ev})
        return events

    # ---- delivery ------------------------------------------------------
    def hec_token(self):
        if self.token:
            return self.token
        for s in SECRETS:
            rc, out = kubectl("get", "secret", s, "-n", NS_SPLUNK, "-o", "jsonpath={.data.hec_token}")
            if rc == 0 and out.strip():
                self.token = base64.b64decode(out.strip()).decode().strip()
                return self.token
        return None

    def send(self, events):
        token = self.hec_token()
        if not token or not events:
            return False
        body = token + "\n" + "".join(json.dumps(e) for e in events)
        rc, out = kubectl("exec", "-i", "-n", NS_SPLUNK, SPLUNK_POD, "--", "sh", "-c",
                          'read -r T; curl -sk -m 20 -H "Authorization: Splunk $T" '
                          'https://localhost:8088/services/collector/event --data-binary @-',
                          stdin=body)
        ok = rc == 0 and '"code":0' in out.replace(" ", "")
        if not ok and "Invalid token" in out:
            self.token = None
        return ok


def norm(ts):
    """RFC3339 with any number of fraction digits -> sortable string."""
    m = re.match(r"([^.Z+]+)(?:\.(\d+))?", ts)
    return (m.group(1) + "." + (m.group(2) or "").ljust(9, "0")) if m else ts


def to_epoch(ts):
    m = re.match(r"(\d{4}-\d\d-\d\d)[T ](\d\d:\d\d:\d\d)", ts)
    if not m:
        return time.time()
    t = time.strptime(m.group(1) + " " + m.group(2), "%Y-%m-%d %H:%M:%S")
    off = re.search(r"([+-])(\d\d):?(\d\d)$", ts)
    base = __import__("calendar").timegm(t)
    if off:
        sign = 1 if off.group(1) == "+" else -1
        base -= sign * (int(off.group(2)) * 3600 + int(off.group(3)) * 60)
    return base



# --------------------------------------------------------------------------
# dbplat-db-stats: database internals + CPU/memory, every STATS_EVERY seconds
#   sourcetype dbplat:dbstats    one event per database node: gauges as-is,
#                                counters as *_per_sec (difference to last sample)
#   sourcetype dbplat:resources  one event per container: cpu_millicores, memory_mib
# Passwords are read from the Kubernetes secrets and sent on stdin.
# --------------------------------------------------------------------------
STATS_EVERY = float(os.environ.get("DB_STATS_INTERVAL", "30"))

MYSQL_VARS = {
    "gauge": ["Threads_connected", "Threads_running", "Innodb_buffer_pool_pages_data",
              "Innodb_buffer_pool_pages_free", "Innodb_buffer_pool_pages_dirty", "wsrep_cluster_size",
              "wsrep_local_recv_queue", "wsrep_local_send_queue", "wsrep_flow_control_paused"],
    "counter": ["Questions", "Com_select", "Com_insert", "Com_update", "Com_delete", "Com_commit",
                "Innodb_rows_read", "Innodb_rows_inserted", "Innodb_rows_updated", "Innodb_rows_deleted",
                "Innodb_buffer_pool_read_requests", "Innodb_buffer_pool_reads", "Innodb_data_read",
                "Innodb_data_written", "Innodb_row_lock_waits", "Innodb_log_waits", "Slow_queries",
                "Aborted_connects"],
}
PG_COUNTERS = ["xact_commit", "xact_rollback", "tup_returned", "tup_fetched", "tup_inserted",
               "tup_updated", "tup_deleted", "blks_read", "blks_hit", "deadlocks"]
MONGO_COUNTERS = ["insert", "query", "update", "delete", "getmore", "command", "net_in", "net_out"]
SYBASE_COUNTERS = ["cpu_busy", "io_busy", "idle", "logins", "total_read", "total_write"]


def secret(ns, names, key):
    for n in names:
        rc, out = kubectl("get", "secret", n, "-n", ns, "-o", "jsonpath={.data." + key.replace(".", "\\.") + "}")
        if rc == 0 and out.strip():
            return base64.b64decode(out.strip()).decode().strip()
    return None


def pods(ns, selector=None, prefix=None):
    args = ["get", "pods", "-n", ns, "--field-selector=status.phase=Running",
            "-o", "jsonpath={range .items[*]}{.metadata.name}{\"\\n\"}{end}"]
    if selector:
        args += ["-l", selector]
    rc, out = kubectl(*args)
    names = out.split() if rc == 0 else []
    return [n for n in names if not prefix or n.startswith(prefix)]


def to_num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def parse_mysql_status(text):
    vals = {}
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) == 2:
            vals[parts[0]] = parts[1]
    return vals


def parse_psql(text):
    lines = [l for l in text.splitlines() if l.strip()]
    if len(lines) < 2:
        return {}
    return dict(zip(lines[0].split("|"), lines[1].split("|")))


def parse_sybase(text):
    for line in text.splitlines():
        nums = re.findall(r"-?\d+", line)
        if len(nums) >= 7 and "|" in line:
            keys = SYBASE_COUNTERS + ["connections"]
            return dict(zip(keys, nums[:7]))
    return {}


def parse_cpu(v):
    v = v.strip()
    if v.endswith("m"):
        return float(v[:-1])
    n = to_num(v)
    return n * 1000 if n is not None else None


def parse_mem(v):
    v = v.strip()
    for suf, mul in (("Ki", 1 / 1024), ("Mi", 1), ("Gi", 1024), ("Ti", 1048576)):
        if v.endswith(suf):
            n = to_num(v[: -len(suf)])
            return round(n * mul, 1) if n is not None else None
    n = to_num(v)
    return round(n / 1048576, 1) if n is not None else None


class Stats:
    def __init__(self):
        self.prev = {}      # (db, node) -> (time, {counter: value})
        self.warned = set()

    def rates(self, db, node, now, counters):
        key = (db, node)
        out = {}
        if key in self.prev:
            t0, old = self.prev[key]
            dt = now - t0
            if dt > 0:
                for k, v in counters.items():
                    if k in old and v is not None and old[k] is not None and v >= old[k]:
                        out[k + "_per_sec"] = round((v - old[k]) / dt, 2)
        self.prev[key] = (now, counters)
        return out

    def ev(self, sourcetype, db, now, fields):
        return {"time": now, "host": f"{db}-db", "source": "dbplat-dbstats", "sourcetype": sourcetype,
                "index": "main", "event": dict(database=db, **fields)}

    def warn(self, what, msg):
        if what not in self.warned:
            self.warned.add(what)
            print(time.strftime("%H:%M:%S"), "stats", what, "unavailable:", msg[:160], flush=True)

    def mysql(self, now):
        events = []
        nodes = pods("mysql", "app.kubernetes.io/component=pxc")
        if not nodes:
            return events
        pw = secret("mysql", ["internal-pxc-db", "pxc-db-secrets"], "root")
        if not pw:
            return events
        names = MYSQL_VARS["gauge"] + MYSQL_VARS["counter"] + ["wsrep_local_state_comment"]
        sql = "SHOW GLOBAL STATUS WHERE Variable_name IN (%s)" % ",".join("'%s'" % n for n in names)
        for node in nodes:
            rc, out = kubectl("exec", "-i", "-n", "mysql", node, "-c", "pxc", "--", "sh", "-c",
                              'read -r P; MYSQL_PWD="$P" mysql -uroot -N -B -e "$0"', sql, stdin=pw + "\n")
            vals = parse_mysql_status(out) if rc == 0 else {}
            if not vals:
                self.warn("mysql " + node, out or "no answer")
                continue
            f = {"node": node, "state": vals.get("wsrep_local_state_comment", "")}
            for g in MYSQL_VARS["gauge"]:
                if to_num(vals.get(g)) is not None:
                    f[g.lower()] = to_num(vals[g])
            f.update(self.rates("mysql", node, now, {c.lower(): to_num(vals.get(c)) for c in MYSQL_VARS["counter"]}))
            rr, rd = f.get("innodb_buffer_pool_read_requests_per_sec"), f.get("innodb_buffer_pool_reads_per_sec")
            if rr:
                f["buffer_pool_hit_pct"] = round(100 * (1 - (rd or 0) / rr), 2)
            events.append(self.ev("dbplat:dbstats", "mysql", now, f))
        return events

    def postgres(self, now):
        events = []
        prim = [p for p in pods("postgres", "role=primary") if "pitr" not in p]
        if not prim:
            return events
        node = prim[0]
        sql = ("select sum(numbackends) as numbackends, " + ", ".join("sum(%s) as %s" % (c, c) for c in PG_COUNTERS) +
               " from pg_stat_database")
        rc, out = kubectl("exec", "-n", "postgres", node, "-c", "postgres", "--", "psql", "-U", "postgres", "-A",
                          "-F", "|", "-P", "footer=off", "-c", sql)
        vals = parse_psql(out) if rc == 0 else {}
        if not vals:
            self.warn("postgres", out or "no answer")
            return events
        f = {"node": node, "numbackends": to_num(vals.get("numbackends"))}
        f.update(self.rates("postgres", node, now, {c: to_num(vals.get(c)) for c in PG_COUNTERS}))
        hit, rd = f.get("blks_hit_per_sec"), f.get("blks_read_per_sec")
        if hit is not None and (hit + (rd or 0)) > 0:
            f["cache_hit_pct"] = round(100 * hit / (hit + (rd or 0)), 2)
        events.append(self.ev("dbplat:dbstats", "postgres", now, f))
        return events

    def mongodb(self, now):
        events = []
        nodes = pods("mongodb", "app.kubernetes.io/component=mongod")
        if not nodes:
            return events
        pw = secret("mongodb", ["internal-mongodb-psmdb-db-users", "mongodb-psmdb-db-secrets"],
                    "MONGODB_CLUSTER_ADMIN_PASSWORD")
        if not pw:
            return events
        js = ('var s=db.serverStatus();print(JSON.stringify({connections:s.connections.current,'
              'insert:s.opcounters.insert,query:s.opcounters.query,update:s.opcounters.update,'
              'delete:s.opcounters.delete,getmore:s.opcounters.getmore,command:s.opcounters.command,'
              'net_in:s.network.bytesIn,net_out:s.network.bytesOut,'
              'cache_mb:s.wiredTiger.cache["bytes currently in the cache"]/1048576,'
              'primary:db.hello().isWritablePrimary}))')
        for node in nodes:
            rc, out = kubectl("exec", "-i", "-n", "mongodb", node, "-c", "mongod", "--", "sh", "-c",
                              'read -r P; mongosh --quiet -u clusterAdmin -p "$P" --authenticationDatabase admin '
                              '--eval "$0" admin', js, stdin=pw + "\n")
            line = next((l for l in out.splitlines() if l.startswith("{")), "") if rc == 0 else ""
            try:
                vals = json.loads(line)
            except Exception:
                self.warn("mongodb " + node, out or "no answer")
                continue
            f = {"node": node, "connections": vals.get("connections"), "cache_mb": round(vals.get("cache_mb") or 0, 1),
                 "primary": vals.get("primary")}
            f.update(self.rates("mongodb", node, now, {c: to_num(vals.get(c)) for c in MONGO_COUNTERS}))
            events.append(self.ev("dbplat:dbstats", "mongodb", now, f))
        return events

    def sybase(self, now):
        events = []
        node = next(iter(pods("sybase", prefix="platform-sybase-")), None)
        if not node:
            return events
        pw = secret("sybase", ["platform-sybase-credentials"], "password")
        if not pw:
            return events
        sql = ("set nocount on\ngo\nselect @@cpu_busy, @@io_busy, @@idle, @@connections, @@total_read, "
               "@@total_write, (select count(*) from master..sysprocesses where suid > 0)\ngo\n")
        rc, out = kubectl("exec", "-i", "-n", "sybase", node, "-c", "sybase", "--", "sh", "-c",
                          'read -r P; . /opt/sap/SYBASE.sh >/dev/null 2>&1; '
                          '/opt/sap/OCS-16_1/bin/isql -w300 -b -s"|" -Usa -P"$P" -SSYBASE',
                          stdin=pw + "\n" + sql)
        vals = parse_sybase(out) if rc == 0 else {}
        if not vals:
            self.warn("sybase", out or "no answer")
            return events
        f = {"node": node, "connections": to_num(vals.get("connections"))}
        f.update(self.rates("sybase", node, now, {c: to_num(vals.get(c)) for c in SYBASE_COUNTERS}))
        events.append(self.ev("dbplat:dbstats", "sybase", now, f))
        return events

    def resources(self, now):
        events = []
        for db, ns in (("mysql", "mysql"), ("postgres", "postgres"), ("mongodb", "mongodb"), ("sybase", "sybase")):
            rc, out = kubectl("top", "pod", "-n", ns, "--containers", "--no-headers")
            if rc != 0:
                continue
            for line in out.splitlines():
                p = line.split()
                if len(p) >= 4:
                    events.append(self.ev("dbplat:resources", db, now, {
                        "pod": p[0], "container": p[1], "cpu_millicores": parse_cpu(p[2]),
                        "memory_mib": parse_mem(p[3])}))
        return events

    def collect(self):
        now = time.time()
        events = []
        for f in (self.mysql, self.postgres, self.mongodb, self.sybase, self.resources):
            try:
                events += f(now)
            except Exception as exc:
                self.warn(f.__name__, str(exc))
        return events

# --------------------------------------------------------------------------
# dbplat-splunk-docker: the same feed on the Docker scope (FEED_SCOPE=docker)
#   workload lines : the workload log files on this machine (the Docker workloads
#                    run here and append to them)
#   stats          : docker exec into <db>-assessment; passwords stay inside the
#                    containers (their own environment) or come from the platform env
#                    file and go on stdin
#   resources      : docker stats (CPU %, memory) per database container
#   delivery       : Docker Splunk's HEC port on localhost, token from Splunk DEPLOY's
#                    state file, sent in a header file (never on a command line)
# --------------------------------------------------------------------------
DOCKER_LOGS = {
    "mysql": "/tmp/mysql_workload.log",
    "postgres": os.path.join(ROOT, "runtime/logs/platform/workload_platform_postgres_docker.log"),
    "mongodb": os.path.join(ROOT, "runtime/logs/platform/workload_platform_mongodb_docker.log"),
    "sybase": os.path.join(ROOT, "runtime/logs/platform/workload_platform_sybase_docker.log"),
}
DOCKER_CONTAINERS = {"mysql": "mysql-assessment", "postgres": "postgres-assessment",
                     "mongodb": "mongodb-assessment", "sybase": "sybase-assessment"}
HEC_TOKEN_FILE = os.path.join(ROOT, "shared/state/splunk/hec-token")
HEC_PORT = os.environ.get("SPLUNK_HEC_PORT", "18088")


def docker(*args, stdin=None, timeout=30):
    try:
        p = subprocess.run(["docker", *args], input=stdin, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout + p.stderr
    except Exception:
        return 1, ""


def running(container):
    rc, out = docker("inspect", "-f", "{{.State.Running}}", container)
    return rc == 0 and out.strip().startswith("true")


def env_file_value(keys, files=("shared/env/runtime.env",)):
    for rel in files:
        try:
            text = open(os.path.join(ROOT, rel)).read()
        except OSError:
            continue
        for k in keys:
            m = re.findall(r'^\s*(?:export\s+)?%s=["\']?([^"\'\n]*)["\']?' % re.escape(k), text, re.M)
            if m and m[-1] and "${" not in m[-1]:
                return m[-1]
    return None


def image_sa_password():
    """The sa password the Sybase image was built with: SY_CFG_ASE_PASSWORD in
    db-platform/sybase/image/response-file.txt, the one place it is kept (no copy here)."""
    try:
        text = open(os.path.join(ROOT, "db-platform/sybase/image/response-file.txt")).read()
    except OSError:
        return ""
    m = re.findall(r"^SY_CFG_ASE_PASSWORD=(.*)$", text, re.M)
    return m[-1].strip() if m else ""


class DockerFeed(Feed):
    def file_lines(self, key, path):
        try:
            size = os.path.getsize(path)
        except OSError:
            return []
        off = self.last.get(key)
        if off is None:          # first look: start from now, never resend history
            self.last[key] = size
            return []
        if size < off:           # log was restarted
            off = 0
        with open(path, "r", errors="replace") as f:
            f.seek(off)
            data = f.read()
            self.last[key] = f.tell()
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        return [(now, l) for l in data.splitlines()]

    def collect(self):
        events = []
        for db, path in DOCKER_LOGS.items():
            if not running(DOCKER_CONTAINERS[db]):
                continue
            for ts, line in self.file_lines(db, path):
                fields = parse(db, line.strip())
                if fields is None:
                    continue
                ev = {"database": db, "line": line.strip()[:400]}
                ev.update({k: v for k, v in fields.items() if v is not None})
                events.append({"time": to_epoch(ts), "host": f"{db}-workload", "source": "dbplat-workload",
                               "sourcetype": "dbplat:workload", "index": "main", "event": ev})
        return events

    def hec_token(self):
        if not self.token:
            try:
                self.token = open(HEC_TOKEN_FILE).read().strip() or None
            except OSError:
                self.token = None
        return self.token

    def send(self, events):
        token = self.hec_token()
        if not token or not events:
            return False
        import tempfile
        fd, hdr = tempfile.mkstemp()
        try:
            with os.fdopen(fd, "w") as fh:
                fh.write("Authorization: Splunk %s\n" % token)
            body = "".join(json.dumps(e) for e in events)
            p = subprocess.run(["curl", "-sk", "-m", "20", "-H", "@" + hdr,
                                "https://localhost:%s/services/collector/event" % HEC_PORT, "--data-binary", "@-"],
                               input=body, capture_output=True, text=True, timeout=30)
            out = p.stdout
        except Exception:
            out = ""
        finally:
            os.unlink(hdr)
        ok = '"code":0' in out.replace(" ", "")
        if not ok and "Invalid token" in out:
            self.token = None
        return ok


class DockerStats(Stats):
    def mysql(self, now):
        c = DOCKER_CONTAINERS["mysql"]
        if not running(c):
            return []
        names = MYSQL_VARS["gauge"] + MYSQL_VARS["counter"] + ["wsrep_local_state_comment"]
        sql = "SHOW GLOBAL STATUS WHERE Variable_name IN (%s)" % ",".join("'%s'" % n for n in names)
        rc, out = docker("exec", "-i", c, "sh", "-c", 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -N -B -e "$0"', sql)
        vals = parse_mysql_status(out) if rc == 0 else {}
        if not vals:
            self.warn("mysql " + c, out or "no answer")
            return []
        f = {"node": c, "state": vals.get("wsrep_local_state_comment", "") or "standalone"}
        for g in MYSQL_VARS["gauge"]:
            if to_num(vals.get(g)) is not None:
                f[g.lower()] = to_num(vals[g])
        f.update(self.rates("mysql", c, now, {k.lower(): to_num(vals.get(k)) for k in MYSQL_VARS["counter"]}))
        rr, rd = f.get("innodb_buffer_pool_read_requests_per_sec"), f.get("innodb_buffer_pool_reads_per_sec")
        if rr:
            f["buffer_pool_hit_pct"] = round(100 * (1 - (rd or 0) / rr), 2)
        return [self.ev("dbplat:dbstats", "mysql", now, f)]

    def postgres(self, now):
        c = DOCKER_CONTAINERS["postgres"]
        if not running(c):
            return []
        sql = ("select sum(numbackends) as numbackends, " + ", ".join("sum(%s) as %s" % (k, k) for k in PG_COUNTERS) +
               " from pg_stat_database")
        rc, out = docker("exec", c, "sh", "-c", 'psql -U "${POSTGRES_USER:-postgres}" -A -F "|" -P footer=off -c "$0"', sql)
        vals = parse_psql(out) if rc == 0 else {}
        if not vals:
            self.warn("postgres", out or "no answer")
            return []
        f = {"node": c, "numbackends": to_num(vals.get("numbackends"))}
        f.update(self.rates("postgres", c, now, {k: to_num(vals.get(k)) for k in PG_COUNTERS}))
        hit, rd = f.get("blks_hit_per_sec"), f.get("blks_read_per_sec")
        if hit is not None and (hit + (rd or 0)) > 0:
            f["cache_hit_pct"] = round(100 * hit / (hit + (rd or 0)), 2)
        return [self.ev("dbplat:dbstats", "postgres", now, f)]

    def mongodb(self, now):
        c = DOCKER_CONTAINERS["mongodb"]
        if not running(c):
            return []
        user = env_file_value(["MONGODB_USER"], ("shared/env/runtime.env", "db-platform/mongodb/shared/env/mongodb.env")) or "root"
        pw = env_file_value(["MONGODB_PASSWORD"], ("shared/env/runtime.env", "db-platform/mongodb/shared/env/mongodb.env"))
        if not pw:
            return []
        js = ('var s=db.serverStatus();print(JSON.stringify({connections:s.connections.current,'
              'insert:s.opcounters.insert,query:s.opcounters.query,update:s.opcounters.update,'
              'delete:s.opcounters.delete,getmore:s.opcounters.getmore,command:s.opcounters.command,'
              'net_in:s.network.bytesIn,net_out:s.network.bytesOut,'
              'cache_mb:s.wiredTiger.cache["bytes currently in the cache"]/1048576,'
              'primary:db.hello().isWritablePrimary}))')
        rc, out = docker("exec", "-i", c, "sh", "-c",
                         'read -r P; mongosh --quiet -u "$0" -p "$P" --authenticationDatabase admin --eval "$1" admin',
                         user, js, stdin=pw + "\n")
        line = next((l for l in out.splitlines() if l.startswith("{")), "") if rc == 0 else ""
        try:
            vals = json.loads(line)
        except Exception:
            self.warn("mongodb " + c, out or "no answer")
            return []
        f = {"node": c, "connections": vals.get("connections"), "cache_mb": round(vals.get("cache_mb") or 0, 1),
             "primary": vals.get("primary")}
        f.update(self.rates("mongodb", c, now, {k: to_num(vals.get(k)) for k in MONGO_COUNTERS}))
        return [self.ev("dbplat:dbstats", "mongodb", now, f)]

    def sybase(self, now):
        c = DOCKER_CONTAINERS["sybase"]
        if not running(c):
            return []
        pw = env_file_value(["SYBASE_SA_PASSWORD", "SYBASE_PASSWORD"]) or image_sa_password()   # else the image's build value
        sql = ("set nocount on\ngo\nselect @@cpu_busy, @@io_busy, @@idle, @@connections, @@total_read, "
               "@@total_write, (select count(*) from master..sysprocesses where suid > 0)\ngo\n")
        rc, out = docker("exec", "-i", c, "sh", "-c",
                         'read -r P; . /opt/sap/SYBASE.sh >/dev/null 2>&1; '
                         'isql -w300 -b -s"|" -Usa -P"$P" -SSYBASE', stdin=pw + "\n" + sql)
        vals = parse_sybase(out) if rc == 0 else {}
        if not vals:
            self.warn("sybase", out or "no answer")
            return []
        f = {"node": c, "connections": to_num(vals.get("connections"))}
        f.update(self.rates("sybase", c, now, {k: to_num(vals.get(k)) for k in SYBASE_COUNTERS}))
        return [self.ev("dbplat:dbstats", "sybase", now, f)]

    def resources(self, now):
        names = [DOCKER_CONTAINERS[d] for d in DOCKER_CONTAINERS if running(DOCKER_CONTAINERS[d])]
        if not names:
            return []
        rc, out = docker("stats", "--no-stream", "--format", "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}", *names, timeout=60)
        if rc != 0:
            return []
        by_name = {v: k for k, v in DOCKER_CONTAINERS.items()}
        events = []
        for line in out.splitlines():
            p = line.split("|")
            if len(p) != 3 or p[0] not in by_name:
                continue
            cpu = to_num(p[1].strip().rstrip("%"))
            mem = parse_mem(p[2].split("/")[0].strip().replace("iB", "i").replace("B", ""))
            events.append(self.ev("dbplat:resources", by_name[p[0]], now, {
                "pod": p[0], "container": by_name[p[0]],
                "cpu_millicores": round(cpu * 10, 1) if cpu is not None else None,   # 100 % = 1 core = 1000m
                "memory_mib": mem}))
        return events


def main():
    once = "--once" in sys.argv
    docker_scope = os.environ.get("FEED_SCOPE", "kubernetes") == "docker"   # dbplat-splunk-docker
    feed = DockerFeed() if docker_scope else Feed()
    stats = DockerStats() if docker_scope else Stats()
    print(time.strftime("%H:%M:%S"), "feed started, scope:", "docker" if docker_scope else "kubernetes", flush=True)
    last_stats = 0.0
    while True:
        try:
            events = feed.collect()
            if time.time() - last_stats >= STATS_EVERY:
                last_stats = time.time()
                events += stats.collect()
            if events:
                ok = feed.send(events)
                counts = {}
                for e in events:
                    k = e["event"]["database"] + ("" if e["sourcetype"] == "dbplat:workload" else "/" + e["sourcetype"].split(":")[1])
                    counts[k] = counts.get(k, 0) + 1
                print(time.strftime("%H:%M:%S"), "sent" if ok else "NOT sent", counts, flush=True)
        except Exception as exc:  # keep running no matter what
            print(time.strftime("%H:%M:%S"), "error:", exc, flush=True)
        if once:
            return
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
