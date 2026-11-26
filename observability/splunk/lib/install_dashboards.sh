#!/usr/bin/env bash
###############################################################################
# observability/splunk/lib/install_dashboards.sh  (dbplat-splunk-dashboards)
# Creates or updates every dashboard in observability/splunk/dashboards/*.xml
# in Splunk (app "search", shared). Run by Splunk DEPLOY; safe to run again.
# The admin password is read from the Splunk secret and passed on stdin.
# Writes runtime/state/splunk/dashboards.json (links shown in CONNECTION INFO;
# dbplat-workload-dashboards).
###############################################################################
set -uo pipefail
ROOT_DIR="${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
NS="${SPLUNK_NAMESPACE:-splunk}"
POD="${SPLUNK_POD:-splunk-s1-standalone-0}"
# dbplat-splunk-docker: Kubernetes Splunk pod, or the Docker Splunk container
DC="${SPLUNK_CONTAINER:-splunk-assessment}"
if [[ "${SCOPE:-}" != docker ]] && kubectl --request-timeout=15s get pod "${POD}" -n "${NS}" >/dev/null 2>&1; then
  in_splunk() { kubectl exec -i -n "${NS}" "${POD}" -- sh -c "$@"; }
  PW="$(kubectl get secret splunk-s1-standalone-secret-v1 -n "${NS}" -o jsonpath='{.data.password}' 2>/dev/null || true)"
  [[ -n "${PW}" ]] || PW="$(kubectl get secret splunk-splunk-secret -n "${NS}" -o jsonpath='{.data.password}' 2>/dev/null || true)"
elif [[ "$(docker inspect -f '{{.State.Running}}' "${DC}" 2>/dev/null)" == true ]]; then
  in_splunk() { docker exec -i "${DC}" sh -c "$@"; }
  PW="$(docker exec "${DC}" sh -c 'printf %s "${SPLUNK_PASSWORD:-}"' 2>/dev/null | base64 | tr -d '\n')"
else
  echo "[INFO] Splunk not deployed on this scope -- dashboards skipped"; exit 0
fi
[[ -n "${PW}" ]] || { echo "[WARN] Splunk admin password not found -- dashboards skipped"; exit 0; }
rc=0
STATE="${ROOT_DIR}/runtime/state/splunk/dashboards.json"
OK_LIST="$(mktemp)"
for f in "${ROOT_DIR}"/observability/splunk/dashboards/*.xml; do
  [[ -f "${f}" ]] || continue
  name="$(basename "${f}" .xml)"
  out="$( { printf '%s' "${PW}" | base64 -d; echo; cat "${f}"; } | in_splunk '
    read -r P; cat > /tmp/dbplat-dash.xml
    B=https://localhost:8089/servicesNS/nobody/search/data/ui/views
    code=$(curl -sk -m 30 -o /tmp/dbplat-dash.out -w "%{http_code}" -u "admin:$P" "$B/$0" --data-urlencode "eai:data@/tmp/dbplat-dash.xml")
    if [ "$code" = 404 ]; then
      code=$(curl -sk -m 30 -o /tmp/dbplat-dash.out -w "%{http_code}" -u "admin:$P" "$B" -d "name=$0" --data-urlencode "eai:data@/tmp/dbplat-dash.xml")
    fi
    echo "HTTP $code"; [ "$code" = 200 ] || [ "$code" = 201 ] || grep -o "<msg[^<]*" /tmp/dbplat-dash.out | head -2
    rm -f /tmp/dbplat-dash.xml /tmp/dbplat-dash.out' "${name}" 2>&1)"
  case "${out}" in
    "HTTP 200"*|"HTTP 201"*) echo "[OK] Dashboard ${name}: http://localhost:${SPLUNK_WEB_LOCAL_PORT:-18000}/en-US/app/search/${name}"
                             echo "${f}" >> "${OK_LIST}" ;;
    *) echo "[WARN] Dashboard ${name} not installed: ${out}"; rc=1 ;;
  esac
done
mkdir -p "$(dirname "${STATE}")"
python3 - "${OK_LIST}" "${STATE}" <<'PY'
import json, os, re, sys
out = []
for f in [l.strip() for l in open(sys.argv[1]) if l.strip()]:
    name = os.path.basename(f)[:-4]
    m = re.search(r"<label>([^<]*)</label>", open(f).read())
    kind = "assessment" if name.startswith("dbplat_assessment_") else ""   # dbplat-assessment-dashboards
    db = next((name[len(p):] for p in ("dbplat_workload_", "dbplat_assessment_") if name.startswith(p)), "*")
    out.append({"database": db, "kind": kind, "title": m.group(1) if m else name, "path": "/en-US/app/search/" + name})
json.dump({"tool": "splunk", "dashboards": out}, open(sys.argv[2], "w"), indent=1)
PY
rm -f "${OK_LIST}"
echo "[OK] Dashboard links for CONNECTION INFO: ${STATE#${ROOT_DIR}/}"
exit ${rc}
