#!/usr/bin/env bash
# Creates (or updates) every dbplat dashboard in PMM (dbplat-workload-dashboards):
#   dbplat-assessment-overview.json   Database Assessment Overview (all databases)
#   dbplat-workload-<db>.json         Workload - <database> (same layout for each;
#                                     built by build_workload_dashboards.py)
# For each query the first candidate whose metrics PMM really has is used; with
# none yet, the first candidate is kept and fills in once data arrives, so a
# dashboard is the same whatever is running when it is installed. Only a query
# whose generator gives no candidates at all (a fixed decision, never live data)
# becomes a short "not collected by PMM" note (dbplat-dashboard-no-data).
# Writes runtime/state/pmm/dashboards.json (links shown in CONNECTION INFO).
# Called by PMM DEPLOY; safe to run any time (same dashboards are overwritten).
# SCOPE=docker uses the PMM server container; kubernetes/aws/azure/gcp use pod pmm-0.
# The admin password is never printed.
set -Eeuo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${ROOT_DIR:-$(cd "${DIR}/../../.." && pwd)}"
STATE="${ROOT_DIR}/runtime/state/pmm/dashboards.json"
U="${PMM_ADMIN_USER:-admin}"; NS="${PMM_NAMESPACE:-pmm}"
API="https://127.0.0.1:8443/graph/api"

case "${SCOPE:-kubernetes}" in
    docker)
        C="$(docker ps --format '{{.Names}} {{.Image}}' | awk '$2 ~ /pmm-server/ {print $1; exit}')"
        [[ -n "${C}" ]] || { echo "[WARN] PMM server container not found -- dashboards not created"; exit 0; }
        in_pmm() { docker exec -i "${C}" sh -c "$1" _ "${U}"; }
        PW="${PMM_ADMIN_PASSWORD:-$(docker exec "${C}" sh -c 'printf %s "${PMM_ADMIN_PASSWORD:-${GF_SECURITY_ADMIN_PASSWORD:-}}"' 2>/dev/null || true)}"
        ;;
    *)
        in_pmm() { kubectl exec -i -n "${NS}" pmm-0 -- sh -c "$1" _ "${U}"; }
        PW="$(kubectl get secret pmm-secret -n "${NS}" -o jsonpath='{.data.PMM_ADMIN_PASSWORD}' 2>/dev/null | base64 --decode || true)"
        ;;
esac
[[ -n "${PW}" ]] || { echo "[WARN] PMM admin password not found -- dashboards not created"; exit 0; }

get() { printf '%s\n' "${PW}" | in_pmm 'IFS= read -r p; curl -sk -m 30 -u "$1:$p" '"${API}$1"'' 2>/dev/null || true; }
DS_JSON="$(printf '%s\n' "${PW}" | in_pmm 'IFS= read -r p; curl -sk -m 20 -u "$1:$p" '"${API}"'/datasources' 2>/dev/null || true)"
UID_M="$(printf '%s' "${DS_JSON}" | python3 -c '
import json, sys
try: ds = json.load(sys.stdin)
except Exception: sys.exit(0)
prom = [d for d in ds if isinstance(d, dict) and d.get("type") == "prometheus"]
pick = [d for d in prom if d.get("name") == "Metrics"] or [d for d in prom if d.get("isDefault")] or prom
print(pick[0]["uid"] if pick else "")')"
[[ -n "${UID_M}" ]] || { echo "[WARN] PMM metrics data source not found -- dashboards not created"; exit 0; }

# Metric names PMM has (to pick query candidates). Empty = keep the first candidate.
TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
printf '%s\n' "${PW}" | in_pmm 'IFS= read -r p; curl -sk -m 60 -u "$1:$p" '"${API}"'/datasources/proxy/uid/'"${UID_M}"'/api/v1/label/__name__/values' \
    > "${TMP}/names.json" 2>/dev/null || true

rc=0
: > "${TMP}/installed"
for JSON in "${DIR}"/*.json; do
    [[ -f "${JSON}" ]] || continue
    PAYLOAD="$(UID_M="${UID_M}" python3 - "${JSON}" "${TMP}/names.json" "${TMP}/missing" "${TMP}/waiting" <<'PY'
import json, os, re, sys
src, names_file, missing_file, waiting_file = sys.argv[1:]
try:
    names = set(json.load(open(names_file)).get("data") or []) or None
except Exception:
    names = None
def have(expr):
    return names is None or set(re.findall(r"([a-zA-Z_:][a-zA-Z0-9_:]*)\{", expr)) <= names
d = json.loads(json.dumps(json.load(open(src))).replace("${DS_METRICS}", os.environ["UID_M"]))
# The database is not sending data to PMM yet (not registered): keep the first
# candidates instead of judging by metrics that cannot exist yet.
up = d.pop("dbplatUp", None)
if names is not None and up and up not in names:
    names = None
missing, waiting, panels = [], [], []
for p in d.get("panels", []):
    kept = []
    for t in p.get("targets", []):
        cands = t.pop("dbplatCandidates", None)
        if cands is None:      # a plain query (e.g. the overview): use as written
            kept.append(t)
            continue
        if not cands:          # the generator gives no query: not collected by PMM
            continue
        pick = next((e for e in cands if have(e)), None)
        if pick is None:       # no data yet: keep the first, it fills in later
            pick = cands[0]
            if p.get("title", "?") not in waiting:
                waiting.append(p.get("title", "?"))
        t["expr"] = pick
        kept.append(t)
    if p.get("targets") and not kept:
        missing.append(p.get("title", "?"))
        p = {"id": p.get("id"), "type": "text", "title": p.get("title"), "gridPos": p.get("gridPos"),
             "options": {"mode": "markdown", "content": "Not collected by PMM for this database."}}
    elif p.get("targets"):
        p["targets"] = kept
    panels.append(p)
d["panels"] = panels
open(missing_file, "w").write(", ".join(missing))
open(waiting_file, "w").write(", ".join(waiting))
print(json.dumps({"dashboard": d, "overwrite": True, "message": "dbplat"}))
PY
)"
    TITLE="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["uid"] + "|" + d["title"])' "${JSON}")"
    CODE="$( { printf '%s\n' "${PW}"; printf '%s' "${PAYLOAD}"; } | in_pmm 'IFS= read -r p; curl -sk -m 30 -o /dev/null -w "%{http_code}" -u "$1:$p" -H "Content-Type: application/json" -X POST --data-binary @- '"${API}"'/dashboards/db' 2>/dev/null || true)"
    if [[ "${CODE}" == "200" ]]; then
        miss="$(cat "${TMP}/missing" 2>/dev/null)"; pend="$(cat "${TMP}/waiting" 2>/dev/null)"
        echo "[OK] Dashboard ready: ${TITLE#*|} (/graph/d/${TITLE%%|*})${miss:+ -- not collected by PMM: ${miss}}${pend:+ -- no data yet (fills in when it arrives): ${pend}}"
        echo "${TITLE}" >> "${TMP}/installed"
    else
        echo "[WARN] Dashboard ${TITLE#*|} not created (HTTP ${CODE:-none})"; rc=1
    fi
done

mkdir -p "$(dirname "${STATE}")"
python3 - "${TMP}/installed" "${STATE}" <<'PY'
import json, sys
rows = [l.strip().split("|", 1) for l in open(sys.argv[1]) if "|" in l]
out = []
for uid, title in rows:
    kind = "assessment" if uid.startswith("dbplat-assessment-") else ""   # dbplat-assessment-dashboards
    db = next((uid[len(p):] for p in ("dbplat-workload-", "dbplat-assessment-") if uid.startswith(p)), "*")
    out.append({"database": db, "kind": kind, "title": title, "path": "/graph/d/" + uid})
out.append({"database": "sybase", "title": "", "note": "PMM does not monitor Sybase ASE (Splunk and New Relic do)"})
json.dump({"tool": "pmm", "dashboards": out}, open(sys.argv[2], "w"), indent=1)
PY
echo "[OK] Dashboard links for CONNECTION INFO: ${STATE#${ROOT_DIR}/}"
exit ${rc}
