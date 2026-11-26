#!/usr/bin/env bash
###############################################################################
# tools/newrelic/runshore_inspect_event_keys.sh <EventType> [word]   (read-only)
# Lists the exact attribute names New Relic has for an event type in the last day (optionally only
# those containing <word>), with each one's latest value -- so dashboard queries use real names.
#   e.g.  bash tools/newrelic/runshore_inspect_event_keys.sh MysqlSample innodb
#         bash tools/newrelic/runshore_inspect_event_keys.sh PostgresSlowQueries
# Asks New Relic only (User API key from ADMIN, never printed); changes nothing.
# Report: observability/newrelic/dashboards/reference/keys_<EventType>_<time>.txt (+ clipboard)
###############################################################################
set -uo pipefail
R="${REPO:-$HOME/platforrm-db-ob-release_v1}"
EV="${1:-}"; WORD="${2:-}"
[[ "$EV" =~ ^[A-Za-z][A-Za-z0-9_]*$ ]] || { echo "usage: bash $0 <EventType> [word]   e.g. MysqlSample innodb"; exit 2; }
[[ -z "$WORD" || "$WORD" =~ ^[A-Za-z0-9_.]+$ ]] || { echo "word: letters, digits, _ and . only"; exit 2; }
TS="$(date +%Y%m%d_%H%M%S)"
REF="$R/observability/newrelic/dashboards/reference"; mkdir -p "$REF"
OUT="$REF/keys_${EV}_$TS.txt"
SECRETS="$R/shared/secrets/runtime/secrets.env"
val() { [[ -f "$SECRETS" ]] && sed -n "s/^$1=//p" "$SECRETS" | tail -1 | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }
main() {
echo "== New Relic attribute names: $EV${WORD:+ (containing '$WORD')} == $(date '+%Y-%m-%d %H:%M:%S')   (read-only)"
local key lic acct ep
key="${NEW_RELIC_USER_API_KEY:-$(val NEW_RELIC_USER_API_KEY)}"; lic="${NEW_RELIC_LICENSE_KEY:-$(val NEW_RELIC_LICENSE_KEY)}"
acct="${NEW_RELIC_ACCOUNT_ID:-$(val NEW_RELIC_ACCOUNT_ID)}"
ep="https://api.newrelic.com/graphql"; [[ "$lic" == eu* || "$lic" == EU* ]] && ep="https://api.eu.newrelic.com/graphql"
[[ -n "$key" && "$key" != REPLACE_ME* && "$acct" =~ ^[0-9]+$ ]] || { echo "  [STOP] New Relic User API key or account ID not set (ADMIN)"; return 1; }
local hdr; hdr="$(mktemp)"; chmod 600 "$hdr"; printf 'API-Key: %s\n' "$key" > "$hdr"
python3 -I - "$hdr" "$ep" "$acct" "$EV" "$WORD" <<'PY'
import json, re, subprocess, sys
hdr, ep, acct, ev, word = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5].lower()
SECRETISH = re.compile(r"pass|pwd|secret|token|licen|api.?key|insert.?key", re.I)
def nrql(q):
    p = subprocess.run(["curl", "-sS", "-m", "90", "-H", "@" + hdr, "-H", "Content-Type: application/json", ep, "--data-binary", "@-"],
                       input=json.dumps({"query": "query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }",
                                         "variables": {"a": acct, "q": q}}), capture_output=True, text=True)
    try: d = json.loads(p.stdout)
    except ValueError: return None, "no JSON answer"
    e = [x.get("message", "") for x in d.get("errors") or []]
    return (None, "; ".join(e)) if e else (d["data"]["actor"]["account"]["nrql"]["results"], None)
q = "SELECT count(*) FROM %s SINCE 1 day ago" % ev
r, e = nrql(q); print("+ NRQL: " + q)
if e: print("  ERROR: " + e); sys.exit()
print("  events in the last day: %s" % r[0].get("count"))
if not r[0].get("count"): print("  (none -- this event type is not being received)"); sys.exit()
q = "SELECT keyset() FROM %s SINCE 1 day ago" % ev
r, e = nrql(q); print("+ NRQL: " + q)
if e: print("  ERROR: " + e); sys.exit()
keys = sorted({x["key"] for x in r if isinstance(x, dict) and "key" in x} |
              {k["key"] for x in r if isinstance(x, dict) for v in x.values() if isinstance(v, list) for k in v if isinstance(k, dict) and "key" in k})
keys = [k for k in keys if word in k.lower()] if word else keys
print("  %d attribute(s)%s:" % (len(keys), " containing '%s'" % word if word else ""))
for i in range(0, len(keys), 40):
    chunk = keys[i:i + 40]
    sel = ", ".join("latest(`%s`) AS `%s`" % (k, k) for k in chunk if not SECRETISH.search(k))
    vals = {}
    if sel:
        rr, ee = nrql("SELECT %s FROM %s SINCE 1 day ago" % (sel, ev))
        if rr: vals = rr[0]
    for k in chunk:
        v = "***" if SECRETISH.search(k) else str(vals.get(k, ""))[:50]
        print("   %-60s %s" % (k, v))
PY
rm -f "$hdr"
echo; echo "Report: $OUT"
}
main 2>&1 | tee "$OUT"
pbcopy < "$OUT" 2>/dev/null && echo "[OK] report copied to the clipboard"
exit 0
