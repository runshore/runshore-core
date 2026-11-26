#!/usr/bin/env bash
###############################################################################
# tools/newrelic/runshore_export_nr_dashboards.sh   (read-only)
# Exports from New Relic, into the repo, what is needed to build dashboards on real data:
#   1. every dashboard whose name contains "Database Observability" (your K8s - MYSQL / POSTGRES /
#      MONGODB ... (homelab-cluster) dashboards): full layout and NRQL, one JSON file each, in
#      observability/newrelic/dashboards/reference/  (no data, no keys -- layout and queries only)
#   2. the MongoDB metric names New Relic receives (for the MongoDB page of the full overview)
# Asks New Relic only (NerdGraph, User API key from ADMIN, never printed); changes nothing in New Relic.
# Report: observability/newrelic/dashboards/reference/export_<time>.txt (+ clipboard)
###############################################################################
set -uo pipefail
R="${REPO:-$HOME/platforrm-db-ob-release_v1}"
TS="$(date +%Y%m%d_%H%M%S)"
REF="$R/observability/newrelic/dashboards/reference"; mkdir -p "$REF"
OUT="$REF/export_$TS.txt"
SECRETS="$R/shared/secrets/runtime/secrets.env"
val() { [[ -f "$SECRETS" ]] && sed -n "s/^$1=//p" "$SECRETS" | tail -1 | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }

main() {
echo "== Export New Relic dashboards and MongoDB metric names == $(date '+%Y-%m-%d %H:%M:%S')   (read-only)"
local key lic acct ep
key="${NEW_RELIC_USER_API_KEY:-$(val NEW_RELIC_USER_API_KEY)}"; lic="${NEW_RELIC_LICENSE_KEY:-$(val NEW_RELIC_LICENSE_KEY)}"
acct="${NEW_RELIC_ACCOUNT_ID:-$(val NEW_RELIC_ACCOUNT_ID)}"
ep="https://api.newrelic.com/graphql"; [[ "$lic" == eu* || "$lic" == EU* ]] && ep="https://api.eu.newrelic.com/graphql"
[[ -n "$key" && "$key" != REPLACE_ME* && "$acct" =~ ^[0-9]+$ ]] || { echo "  [STOP] New Relic User API key or account ID not set (ADMIN)"; return 1; }
local hdr; hdr="$(mktemp)"; chmod 600 "$hdr"; printf 'API-Key: %s\n' "$key" > "$hdr"
python3 -I - "$hdr" "$ep" "$acct" "$REF" <<'PY'
import json, os, re, subprocess, sys
hdr, ep, acct, ref = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
def gql(q, v=None):
    p = subprocess.run(["curl", "-sS", "-m", "90", "-H", "@" + hdr, "-H", "Content-Type: application/json", ep, "--data-binary", "@-"],
                       input=json.dumps({"query": q, "variables": v or {}}), capture_output=True, text=True)
    try: d = json.loads(p.stdout)
    except ValueError: return None, ["no JSON answer"]
    return d.get("data"), [e.get("message", "") for e in d.get("errors") or []]

print("\n[1/2] Dashboards named '... Database Observability ...'")
print("+ NerdGraph entitySearch: type = 'DASHBOARD' AND name LIKE 'Database Observability'")
d, e = gql("query($q: String!) { actor { entitySearch(query: $q) { results { entities { guid name accountId } } } } }",
           {"q": "type = 'DASHBOARD' AND name LIKE 'Database Observability'"})
ents = [x for x in ((d or {}).get("actor", {}).get("entitySearch", {}).get("results", {}).get("entities") or [])
        if " / " not in x["name"] and int(x.get("accountId") or 0) == acct]
if e: print("  ERROR: " + "; ".join(e))
print("  found %d: %s" % (len(ents), ", ".join(x["name"] for x in ents) or "none"))
Q = """query($g: EntityGuid!) { actor { entity(guid: $g) { ... on DashboardEntity { name description permissions
  variables { name title type isMultiSelection replacementStrategy nrqlQuery { accountIds query } items { title value } defaultValues { value { string } } }
  pages { name description widgets { title layout { column row width height } visualization { id } rawConfiguration } } } } } }"""
for x in ents:
    d, e = gql(Q, {"g": x["guid"]})
    dash = (d or {}).get("actor", {}).get("entity")
    if e or not dash: print("  [WARN] %s: %s" % (x["name"], "; ".join(e) or "no answer")); continue
    slug = re.sub(r"[^a-z0-9]+", "-", x["name"].lower()).strip("-")
    path = os.path.join(ref, slug + ".json")
    json.dump(dash, open(path, "w"), indent=1)
    nw = sum(len(p["widgets"]) for p in dash["pages"])
    print("  [OK] %-60s %d page(s), %d widgets -> %s" % (x["name"][:60], len(dash["pages"]), nw, os.path.relpath(path, os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(ref)))))))
    for p in dash["pages"]:
        print("       page '%s':" % p["name"])
        for w in p["widgets"]:
            qs = [q.get("query", "") for q in (w.get("rawConfiguration") or {}).get("nrqlQueries", [])]
            print("         - %-40s %-18s %s" % ((w["title"] or "(no title)")[:40], w["visualization"]["id"][:18], (qs[0] if qs else "")[:110]))

print("\n[2/2] MongoDB metric names in New Relic (Metric, last day)")
q = "SELECT uniques(metricName, 1000) FROM Metric WHERE metricName LIKE 'mongodb%' SINCE 1 day ago"
print("+ NRQL: " + q)
d, e = gql("query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }", {"a": acct, "q": q})
if e: print("  ERROR: " + "; ".join(e))
rows = ((d or {}).get("actor", {}).get("account", {}).get("nrql", {}) or {}).get("results") or []
names = sorted({n for r in rows for v in r.values() if isinstance(v, list) for n in v})
print("  %d metric names:" % len(names))
for i in range(0, len(names), 3): print("   " + "  ".join("%-44s" % n for n in names[i:i + 3]))
json.dump(names, open(os.path.join(ref, "mongodb-metric-names.json"), "w"), indent=1)
PY
rm -f "$hdr"
echo; echo "Report: $OUT"
}

main 2>&1 | tee "$OUT"
pbcopy < "$OUT" 2>/dev/null && echo "[OK] report copied to the clipboard"
exit 0
