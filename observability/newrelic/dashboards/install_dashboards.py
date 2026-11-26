#!/usr/bin/env python3
"""observability/newrelic/dashboards/install_dashboards.py  (dbplat-workload-dashboards)

Creates or updates every dbplat-*.json dashboard in New Relic through NerdGraph
and writes runtime/state/newrelic/dashboards.json (links shown in CONNECTION INFO).
Called by install_dashboards.sh, which supplies the User API key in a header
file (the key is never printed or put on a command line).

Every widget keeps a query, so a dashboard is the same whatever is running
when it is installed (dbplat-dashboard-no-data):
  - the first candidate query that runs and has data is kept;
  - with no data yet, the first candidate is kept and fills in once data arrives;
  - only a widget whose generator gives no query at all (a fixed decision, never
    live data) becomes a short "not collected" note.
"""
import argparse, glob, json, os, subprocess, sys

NOTE = "Not collected by New Relic for %s."


def gql(args, query, variables=None):
    body = json.dumps({"query": query, "variables": variables or {}})
    p = subprocess.run(["curl", "-sS", "-m", "60", "-H", "@" + args.header, "-H", "Content-Type: application/json",
                        args.endpoint, "--data-binary", "@-"], input=body, capture_output=True, text=True)
    if p.returncode != 0:
        return None, ["curl: " + (p.stderr.strip() or "exit %d" % p.returncode)]
    try:
        doc = json.loads(p.stdout)
    except ValueError:
        return None, ["not JSON: " + p.stdout[:200]]
    errs = [e.get("message", str(e)) for e in (doc.get("errors") or [])]
    return doc.get("data"), errs


def nrql(args, q):
    data, errs = gql(args, "query($a: Int!, $q: Nrql!) { actor { account(id: $a) { nrql(query: $q) { results } } } }",
                     {"a": args.account, "q": q})
    if errs or not data:
        return None
    try:
        return data["actor"]["account"]["nrql"]["results"]
    except (KeyError, TypeError):
        return None


def has_number(rows):
    for r in rows or []:
        for k, v in r.items():
            if k in ("facet", "beginTimeSeconds", "endTimeSeconds") or k.startswith("_"):
                continue
            if isinstance(v, (int, float)) and not isinstance(v, bool):
                return True
    return False


def pick(args, widget, judge):
    """(query, waiting). No candidates = not collected (the generator decided).
    Otherwise always a query: the first with data, else the first (waiting=True)."""
    cs = widget["candidates"]
    if not cs:
        return None, False
    if not judge:
        return cs[0]["nrql"], False
    for c in cs:
        q = c["nrql"] if " SINCE " in c["nrql"] else c["nrql"] + " SINCE 30 minutes ago"
        if has_number(nrql(args, c["probe"])) and nrql(args, q) is not None:
            return c["nrql"], False
    return cs[0]["nrql"], True


def widget_input(args, w, q, label):
    layout = {"column": w["column"], "row": w["row"], "width": w["width"], "height": w["height"]}
    if q is None:
        return {"title": w["title"], "layout": layout, "visualization": {"id": "viz.markdown"},
                "rawConfiguration": {"text": NOTE % label}}, True
    return {"title": w["title"], "layout": layout, "visualization": {"id": w["viz"]},
            "rawConfiguration": {"nrqlQueries": [{"accountIds": [args.account], "query": q}]}}, False


def find_guid(args, name, known):
    if known:
        data, errs = gql(args, "query($g: EntityGuid!) { actor { entity(guid: $g) { guid name } } }", {"g": known})
        if not errs and data and (data["actor"].get("entity") or {}).get("name") == name:
            return known
    data, errs = gql(args, "query($q: String!) { actor { entitySearch(query: $q) { results { entities { guid name accountId } } } } }",
                     {"q": "type = 'DASHBOARD' AND name = '%s'" % name.replace("'", "\\'")})
    if errs or not data:
        return None
    for e in data["actor"]["entitySearch"]["results"]["entities"]:
        if e.get("name") == name and int(e.get("accountId") or 0) == args.account:
            return e["guid"]
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True)
    ap.add_argument("--state", required=True)
    ap.add_argument("--header", required=True)
    ap.add_argument("--endpoint", required=True)
    ap.add_argument("--account", type=int, default=0)
    args = ap.parse_args()

    if not args.account:
        data, errs = gql(args, "{ actor { accounts { id name } } }")
        accts = (data or {}).get("actor", {}).get("accounts") or []
        if errs or not accts:
            print("[WARN] New Relic did not accept the User API key (%s) -- dashboards not installed" % "; ".join(errs or ["no accounts"]))
            return 1
        args.account = int(accts[0]["id"])
    print("[INFO] New Relic account %d" % args.account)

    old = {}
    try:
        for r in json.load(open(args.state)).get("dashboards", []):
            old[r.get("title")] = r.get("guid")
    except (OSError, ValueError):
        pass

    rows, rc = [], 0
    for path in sorted(glob.glob(os.path.join(args.dir, "dbplat-*.json"))):
        spec = json.load(open(path))
        judge = True
        if spec.get("kind") == "assessment":   # dbplat-assessment-dashboards: our own events, one query each
            judge = False
        elif spec.get("up"):
            r = nrql(args, spec["up"]) or [{}]
            judge = (r[0].get("count") or 0) > 0
        pages, missing, waiting = [], [], []
        for pg in spec["pages"]:
            widgets = []
            for w in pg["widgets"]:
                wj = judge
                if w.get("up"):
                    r = nrql(args, w["up"]) or [{}]
                    wj = (r[0].get("count") or 0) > 0
                q, wait = pick(args, w, wj)
                wi, miss = widget_input(args, w, q, w.get("label") or spec["label"])
                widgets.append(wi)
                if miss:
                    missing.append(w["title"])
                if wait:
                    waiting.append(w["title"])
            pages.append({"name": pg["name"], "widgets": widgets})
        dash = {"name": spec["name"], "description": spec.get("description", ""), "permissions": "PUBLIC_READ_WRITE", "pages": pages}
        if spec.get("variables"):   # dbplat-assessment-scope: the Scope picker
            dash["variables"] = spec["variables"]
        guid = find_guid(args, spec["name"], old.get(spec["name"]))
        if guid:
            data, errs = gql(args, "mutation($g: EntityGuid!, $d: DashboardInput!) { dashboardUpdate(guid: $g, dashboard: $d) { entityResult { guid } errors { description } } }",
                             {"g": guid, "d": dash})
            res = (data or {}).get("dashboardUpdate") or {}
        else:
            data, errs = gql(args, "mutation($a: Int!, $d: DashboardInput!) { dashboardCreate(accountId: $a, dashboard: $d) { entityResult { guid } errors { description } } }",
                             {"a": args.account, "d": dash})
            res = (data or {}).get("dashboardCreate") or {}
        errs = errs + [e.get("description", "") for e in (res.get("errors") or [])]
        guid = ((res.get("entityResult") or {}).get("guid")) or guid
        if errs or not guid:
            print("[WARN] Dashboard %s not installed: %s" % (spec["name"], "; ".join(errs) or "no answer"))
            rc = 1
            continue
        url = "https://%s/redirect/entity/%s" % ("one.eu.newrelic.com" if ".eu." in args.endpoint else "one.newrelic.com", guid)
        note = (" -- not collected by New Relic: " + ", ".join(missing)) if missing else ""
        note += (" -- no data yet (fills in when it arrives): " + ", ".join(waiting)) if waiting else ""
        note += "" if judge or spec.get("kind") == "assessment" else (   # assessment: our own test results
            " (%s has no data in New Relic yet: fills in once it is registered)" % spec["label"])
        print("[OK] Dashboard %s%s" % (spec["name"], note))
        rows.append({"database": spec["database"], "kind": spec.get("kind", ""), "title": spec["name"], "url": url, "guid": guid})
    os.makedirs(os.path.dirname(args.state), exist_ok=True)
    json.dump({"tool": "newrelic", "dashboards": rows}, open(args.state, "w"), indent=1)
    print("[OK] Dashboard links for CONNECTION INFO: runtime/state/newrelic/dashboards.json")
    return rc


if __name__ == "__main__":
    sys.exit(main())
