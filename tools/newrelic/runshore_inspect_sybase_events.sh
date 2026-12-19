#!/usr/bin/env bash
###############################################################################
# tools/newrelic/runshore_inspect_sybase_events.sh   (read-only)
# What exactly does New Relic's Sybase collector (nri-db) send? Needed to build working Sybase
# dashboards: every attribute name of the SYBASE events (exact spelling and case), which attribute
# tells the 12 collector queries (monState, monDataCache, ...) apart, a few sample events,
# the dashboards' current attribute names tried in both spellings, and New Relic's integration
# errors. Asks New Relic only (NerdGraph, User API key from ADMIN, never printed); changes nothing.
# Report: db-platform/sybase/runtime/evidence/kubernetes/newrelic_events_<time>.txt (+ clipboard)
###############################################################################
set -uo pipefail
R="${REPO:-$HOME/platforrm-db-ob-release_v1}"
TS="$(date +%Y%m%d_%H%M%S)"
EVD="$R/db-platform/sybase/runtime/evidence/kubernetes"; mkdir -p "$EVD"
OUT="$EVD/newrelic_events_$TS.txt"
SECRETS="$R/shared/secrets/runtime/secrets.env"
val() { [[ -f "$SECRETS" ]] && sed -n "s/^$1=//p" "$SECRETS" | tail -1 | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }

main() {
echo "== New Relic SYBASE events: names and contents == $(date '+%Y-%m-%d %H:%M:%S')   (read-only)"
local key lic acct ep
key="${NEW_RELIC_USER_API_KEY:-$(val NEW_RELIC_USER_API_KEY)}"; lic="${NEW_RELIC_LICENSE_KEY:-$(val NEW_RELIC_LICENSE_KEY)}"
acct="${NEW_RELIC_ACCOUNT_ID:-$(val NEW_RELIC_ACCOUNT_ID)}"
ep="https://api.newrelic.com/graphql"; [[ "$lic" == eu* || "$lic" == EU* ]] && ep="https://api.eu.newrelic.com/graphql"
if [[ -z "$key" || "$key" == REPLACE_ME* || ! "$acct" =~ ^[0-9]+$ ]]; then
  echo "  [STOP] New Relic User API key or account ID not set (ADMIN)"; return 1
fi
local hdr; hdr="$(mktemp)"; chmod 600 "$hdr"; printf 'API-Key: %s\n' "$key" > "$hdr"
python3 -I - "$hdr" "$ep" "$acct" <<'PY'
import json, re, subprocess, sys
hdr, ep, acct = sys.argv[1], sys.argv[2], int(sys.argv[3])
SECRETISH = re.compile(r"pass|pwd|secret|token|licen|api.?key|insert.?key", re.I)
def nrql(q):
    body = json.dumps({"query": "query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }",
                       "variables": {"a": acct, "q": q}})
    p = subprocess.run(["curl", "-sS", "-m", "90", "-H", "@" + hdr, "-H", "Content-Type: application/json", ep, "--data-binary", "@-"],
                       input=body, capture_output=True, text=True)
    try: d = json.loads(p.stdout)
    except ValueError: return None, "no JSON answer"
    errs = [e.get("message", "") for e in d.get("errors") or []]
    if errs: return None, "; ".join(errs)
    try: return d["data"]["actor"]["account"]["nrql"]["results"], None
    except (KeyError, TypeError): return None, "unexpected answer"
def run(title, q):
    print("\n--- " + title); print("+ NRQL: " + q)
    r, e = nrql(q)
    if e: print("  ERROR: " + e)
    return r or []

# 1. every attribute (keyset() answers one row per attribute: {"key": ..., "type": ...})
rows = run("1. Every SYBASE attribute (last 30 minutes)", "SELECT keyset() FROM SYBASE SINCE 30 minutes ago")
keys = []
for row in rows:
    if isinstance(row, dict) and "key" in row: keys.append((row.get("key"), row.get("type", "")))
    elif isinstance(row, dict):
        for v in row.values():
            if isinstance(v, list):
                for x in v:
                    if isinstance(x, dict) and "key" in x: keys.append((x["key"], x.get("type", "")))
                    elif isinstance(x, str): keys.append((x, ""))
keys = sorted(set(keys), key=lambda k: k[0].lower())
print("  %d attributes:" % len(keys))
line = ""
for k, t in keys:
    item = "%s%s" % (k, "(%s)" % t[:3] if t else "")
    if len(line) + len(item) > 110: print("   " + line); line = ""
    line += item + "  "
if line: print("   " + line)
names = [k for k, _ in keys]

# 2. which attribute tells the collector's queries apart
cands = [k for k in names if re.search(r"query|command|provider|source|table|name|metric|event", k, re.I) and not SECRETISH.search(k)]
for c in cands[:6]:
    r = run("2. Rows per value of '%s' (does it name the query?)" % c,
            "SELECT count(*) FROM SYBASE FACET `%s` SINCE 30 minutes ago LIMIT 20" % c)
    for row in r:
        fv = row.get("facet"); fv = fv if not isinstance(fv, list) else "/".join(map(str, fv))
        print("   %-50s %s" % (str(fv)[:50], row.get("count")))

# 3. sample events
r = run("3. Three sample events (values cut to 60 characters; anything secret-looking hidden)",
        "SELECT * FROM SYBASE SINCE 10 minutes ago LIMIT 3")
for i, ev in enumerate(r, 1):
    print("  event %d:" % i)
    for k in sorted(ev, key=str.lower):
        v = "***" if SECRETISH.search(k) else str(ev[k])[:60]
        print("     %-32s %s" % (k, v))

# 4. the dashboards' attribute names, as written and in lowercase
want = ["Transactions", "Connections", "NumDeadlocks", "LogicalReads", "PhysicalWrites", "PhysicalReads", "CacheSearches", "LockWaits", "CPUTime", "WaitTime"]
lower = {n.lower(): n for n in names}
print("\n--- 4. The dashboards' attribute names: present as written? under another spelling?")
for w in want:
    print("   %-16s as written: %-4s   actual spelling: %s" % (w, "yes" if w in names else "no", lower.get(w.lower(), "(not sent at all)")))

# 5. integration errors
r = run("5. New Relic integration errors (last day)", "SELECT count(*) FROM NrIntegrationError FACET category, message SINCE 1 day ago LIMIT 10")
for row in r:
    fv = row.get("facet"); fv = " | ".join(map(str, fv)) if isinstance(fv, list) else str(fv)
    print("   %5s  %s" % (row.get("count"), fv[:150]))
if not r: print("   (none, or none readable)")
PY
rm -f "$hdr"
echo; echo "Report: $OUT"
}

main 2>&1 | tee "$OUT"
pbcopy < "$OUT" 2>/dev/null && echo "[OK] report copied to the clipboard"
exit 0
