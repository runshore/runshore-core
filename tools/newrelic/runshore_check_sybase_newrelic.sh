#!/usr/bin/env bash
###############################################################################
# tools/newrelic/runshore_check_sybase_newrelic.sh   (read-only)
# Why do the New Relic Sybase dashboards show no metrics? Checks the whole path, in order:
#   1. RunShore's registration status for Sybase + New Relic (what the UI shows)
#   2. the collector: deployment newrelic-sybase-nridb (namespace newrelic) -- ready, restarts,
#      and errors in its log (lines mentioning a password or key are never shown)
#   3. ASE: the "newrelic" login exists, has mon_role, "enable monitoring" is on, and the MDA
#      (monitoring) tables the collector reads exist in master and answer
#   4. New Relic: SYBASE events in the last 30 min, the newest event, the attributes the
#      dashboards chart (Transactions, LogicalReads, PhysicalWrites, Connections, NumDeadlocks),
#      container metrics for namespace sybase, and the two Sybase dashboards
# Changes nothing. Keys and passwords are read from the usual places and never printed.
# Report: db-platform/sybase/runtime/evidence/kubernetes/newrelic_check_<time>.txt (+ clipboard)
###############################################################################
set -uo pipefail
R="${REPO:-$HOME/platforrm-db-ob-release_v1}"
TS="$(date +%Y%m%d_%H%M%S)"
EVD="$R/db-platform/sybase/runtime/evidence/kubernetes"; mkdir -p "$EVD"
OUT="$EVD/newrelic_check_$TS.txt"
CTX="${KUBE_CONTEXT:-minikube}"
k() { kubectl --context "$CTX" "$@"; }
SECRETS="$R/shared/secrets/runtime/secrets.env"
val() { [[ -f "$SECRETS" ]] && sed -n "s/^$1=//p" "$SECRETS" | tail -1 | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }
nosecrets() { grep -viE 'password|passwd|secret|api[-_ ]?key|licen[cs]e|token|pwd'; }

main() {
echo "== New Relic + Sybase: where do the metrics stop? == $(date '+%Y-%m-%d %H:%M:%S')   (read-only)"

echo; echo "[1/4] RunShore registration status (what the UI shows)"
echo "+ curl http://localhost:8080/api/v1/registration/status/sybase/newrelic?scope=kubernetes"
curl -s -m 60 'http://localhost:8080/api/v1/registration/status/sybase/newrelic?scope=kubernetes' \
  | python3 -c 'import json,sys
try: j=json.load(sys.stdin); print("  registered:", j.get("registered"), "--", j.get("reason",""))
except Exception: print("  (no answer from the RunShore backend)")'

echo; echo "[2/4] Collector: deployment newrelic-sybase-nridb (namespace newrelic)"
echo "+ kubectl get deployment,pods -n newrelic (nridb)"
k get deployment newrelic-sybase-nridb -n newrelic -o wide 2>&1 | sed 's/^/  /'
k get pods -n newrelic 2>/dev/null | grep -E 'NAME|nridb' | sed 's/^/  /'
local pod; pod="$(k get pods -n newrelic -o name 2>/dev/null | grep nridb | head -1)"
if [ -n "$pod" ]; then
  echo "+ kubectl logs -n newrelic $pod --tail=300   (errors only; lines with a password or key are hidden)"
  k logs -n newrelic "$pod" --tail=300 2>&1 > "$EVD/.nridb_$TS.log"
  local errs; errs="$(grep -iE 'error|exception|fail|denied|refused|timeout|login|unable|cannot' "$EVD/.nridb_$TS.log" | nosecrets | tail -15)"
  if [ -n "$errs" ]; then echo "$errs" | cut -c1-220 | sed 's/^/    /'; else echo "    (no error lines in the last 300)"; fi
  echo "  last 5 log lines:"; tail -5 "$EVD/.nridb_$TS.log" | nosecrets | cut -c1-220 | sed 's/^/    /'
  rm -f "$EVD/.nridb_$TS.log"
else
  echo "  [!] no nridb pod -- the collector is not running (press REGISTER for Sybase + New Relic)"
fi

echo; echo "[3/4] ASE: the newrelic login and monitoring"
local spod; spod="$(k get pods -n sybase -l app.kubernetes.io/instance=platform-sybase -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
if [ -z "$spod" ]; then echo "  [!] no Sybase pod found"
else
  echo "+ kubectl exec -n sybase $spod -c sybase -- isql -U<admin from Secret platform-sybase-credentials, not shown>"
  SU="$(k get secret platform-sybase-credentials -n sybase -o jsonpath='{.data.username}' | base64 --decode)"
  SP="$(k get secret platform-sybase-credentials -n sybase -o jsonpath='{.data.password}' | base64 --decode)"
  k exec -i -n sybase "$spod" -c sybase -- env SU="$SU" SP="$SP" sh -c '. /opt/sap/SYBASE.sh; /opt/sap/OCS-16_1/bin/isql -SSYBASE -U"$SU" -P"$SP" -w 300 -b' <<'SQL' 2>&1 | grep -E 'NR_|MON_|MDA_|Msg [0-9]' | sed 's/^ */  /'
select "NR_LOGIN=" + convert(varchar, count(*)) from master..syslogins where name = "newrelic"
go
select "NR_MONROLE=" + convert(varchar, count(*)) from master..sysloginroles lr, master..syssrvroles r, master..syslogins l where lr.srid = r.srid and lr.suid = l.suid and l.name = "newrelic" and r.name = "mon_role"
go
select "MON_ENABLED=" + convert(varchar, c.value) from master..syscurconfigs c, master..sysconfigures f where c.config = f.config and f.name = "enable monitoring"
go
select "MDA_IN_MASTER=" + convert(varchar, count(*)) from master..sysobjects where name in ("monTables", "monState", "monDataCache", "monLocks", "monNetworkIO", "monProcessActivity", "monProcessObject", "monStatementCache", "monSysExecutionTime", "monTempdbActivity", "monThread")
go
select "MDA_MONTABLES_ROWS=" + convert(varchar, count(*)) from master..monTables
go
select "MDA_MONSTATE_READ=" + convert(varchar, count(*)) from master..monState
go
SQL
  unset SU SP
  echo "  (expected: NR_LOGIN=1, NR_MONROLE=1, MON_ENABLED=1, MDA_IN_MASTER=11 -- the MDA tables the"
  echo "   collector reads --, MDA_MONTABLES_ROWS above 0, MDA_MONSTATE_READ=1; a missing MDA_ line means"
  echo "   that query failed: the MDA table is not there or cannot be read)"
fi

echo; echo "[4/4] New Relic: is Sybase data arriving?"
local key lic acct ep
key="${NEW_RELIC_USER_API_KEY:-$(val NEW_RELIC_USER_API_KEY)}"; lic="${NEW_RELIC_LICENSE_KEY:-$(val NEW_RELIC_LICENSE_KEY)}"
acct="${NEW_RELIC_ACCOUNT_ID:-$(val NEW_RELIC_ACCOUNT_ID)}"
ep="https://api.newrelic.com/graphql"; [[ "$lic" == eu* || "$lic" == EU* ]] && ep="https://api.eu.newrelic.com/graphql"
if [[ -z "$key" || "$key" == REPLACE_ME* || ! "$acct" =~ ^[0-9]+$ ]]; then
  echo "  [!] New Relic User API key or account ID not set (ADMIN) -- cannot ask New Relic"
else
  local hdr; hdr="$(mktemp)"; chmod 600 "$hdr"; printf 'API-Key: %s\n' "$key" > "$hdr"
  python3 -I - "$hdr" "$ep" "$acct" <<'PY'
import json, subprocess, sys, datetime
hdr, ep, acct = sys.argv[1], sys.argv[2], int(sys.argv[3])
def gql(q, v):
    p = subprocess.run(["curl", "-sS", "-m", "60", "-H", "@" + hdr, "-H", "Content-Type: application/json", ep, "--data-binary", "@-"],
                       input=json.dumps({"query": q, "variables": v}), capture_output=True, text=True)
    try: d = json.loads(p.stdout)
    except ValueError: return None, ["no JSON answer"]
    return d.get("data"), [e.get("message", "") for e in d.get("errors") or []]
def nrql(q):
    d, e = gql("query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }", {"a": acct, "q": q})
    if e or not d: return None, "; ".join(e) or "no data"
    return d["actor"]["account"]["nrql"]["results"], None
def show(label, q):
    print("+ NRQL: " + q)
    r, err = nrql(q)
    if err: print("  %s: ERROR %s" % (label, err)); return None
    return r
r = show("events", "SELECT count(*) FROM SYBASE SINCE 30 minutes ago")
if r is not None: print("  SYBASE events in the last 30 minutes: %s" % r[0].get("count"))
r = show("newest", "SELECT max(timestamp) FROM SYBASE SINCE 1 week ago")
if r is not None:
    ts = r[0].get("max.timestamp") or r[0].get("max(timestamp)")
    print("  newest SYBASE event: %s" % (datetime.datetime.fromtimestamp(ts / 1000, datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC") if ts else "none in the last week"))
r = show("keys", "SELECT keyset() FROM SYBASE SINCE 1 day ago")
if r is not None:
    keys = set()
    for row in r:
        for v in row.values():
            if isinstance(v, list):
                for k in v: keys.add(k.get("key") if isinstance(k, dict) else str(k))
    want = ["Transactions", "LogicalReads", "PhysicalWrites", "Connections", "NumDeadlocks"]
    print("  attributes the dashboards chart: " + ", ".join("%s %s" % (w, "yes" if w in keys else "MISSING") for w in want))
    if keys: print("  (SYBASE has %d attributes in the last day)" % len(keys))
r = show("types", "SHOW EVENT TYPES SINCE 1 day ago")
if r is not None:
    types = [v for row in r for v in row.values() if isinstance(v, str)] + [x for row in r for v in row.values() if isinstance(v, list) for x in v if isinstance(x, str)]
    near = sorted({t for t in types if "syb" in t.lower() or "nri" in t.lower() or "dbplat" in t.lower()})
    print("  event types mentioning sybase / nri: %s" % (", ".join(near) or "none"))
r = show("k8s", "SELECT count(*) FROM K8sContainerSample WHERE namespaceName = 'sybase' SINCE 30 minutes ago")
if r is not None: print("  container samples for namespace sybase (last 30 min): %s" % r[0].get("count"))
d, e = gql("query { actor { entitySearch(query: \"type = 'DASHBOARD' AND name LIKE 'Sybase'\") { results { entities { name } } } } }", {})
names = [x["name"] for x in ((d or {}).get("actor", {}).get("entitySearch", {}).get("results", {}).get("entities") or [])]
print("  dashboards with 'Sybase' in the name: %s" % (", ".join(sorted(names)) or ("ERROR " + "; ".join(e) if e else "none")))
PY
  rm -f "$hdr"
fi
echo; echo "Report: $OUT"
}

main 2>&1 | tee "$OUT"
pbcopy < "$OUT" 2>/dev/null && echo "[OK] report copied to the clipboard"
exit 0
