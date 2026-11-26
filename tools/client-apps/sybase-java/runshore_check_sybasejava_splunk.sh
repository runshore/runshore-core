#!/usr/bin/env bash
###############################################################################
# runshore_check_sybasejava_splunk.sh
#
# Purpose : READ-ONLY check of the Customer Orders app path and of what Splunk
#           sees from SAP ASE. Works before and after the Sybase Splunk
#           registration (done from the UI; this script never registers).
# Steps   :
#   1. ASE pod: containers (collector sidecars present = registered), age and
#      restarts; relay ready; ASE answers (read-only login check).
#   2. App path: if the app is not running, starts it with runshore_apps.sh,
#      calls /api/health and /api/orders 5 times.
#   3. Splunk details come from the platform's CONNECTION INFO (RunShore UI
#      backend, http://localhost:9999/api/v1/connection-info): Web UI URL
#      (local scope: http://localhost:18000/), namespace, service and the
#      credential secret. If the UI backend is not running, the same defaults
#      CONNECTION INFO uses are taken. The Web UI must answer.
#      If registered: waits 70 s (collector runs every 30 s, Fluent Bit flushes
#      every 5 s), then asks Splunk (read-only searches through its management
#      API inside the Splunk pod) and prints ready-made Web UI search links:
#        - sourcetype sybase:ase:activity, last 10 min, count by kind
#        - the latest kind=server lines (connections include the app's 3)
#      Fluent Bit wraps each line as JSON {"log": "..."}, so the searches take
#      the key=value pairs out of the "log" field (spath + rex).
#        - sourcetype sybase:ase (errorlog), last 60 min, count
#      The Splunk admin password is found the same way as the platform does
#      (secrets with a "password" key, tried against the management API) and is
#      passed only through stdin and a curl config on stdin: never printed,
#      never on a command line.
#      If not registered: raises an ALERT (banner in the report, a macOS
#      notification, exit code 2) telling you to register Sybase from the UI.
#   4. Leaves the app running, like the other client apps once started
#      (stop: bash tools/client-apps/runshore_apps.sh stop sybasejava).
# Safety  : no changes to the repo, ASE, the Sybase Deployment, its collectors or
#           Splunk. Output copied to the clipboard.
###############################################################################
set -Euo pipefail
REPO="${RUNSHORE_REPO:-$HOME/platforrm-db-ob-release_v1}"
APPS="$REPO/tools/client-apps"
NS="sybase"; DEPLOY="platform-sybase"; RELAY="runshore-app-ase-relay"; SNS="${SPLUNK_NAMESPACE:-splunk}"
REPORT="$(mktemp)"; STARTED=0
finish(){
  if (( STARTED )); then echo; echo "=== 4. app left running (like the other client apps); stop it with: bash tools/client-apps/runshore_apps.sh stop sybasejava ==="; fi
  sleep 0.3; command -v pbcopy >/dev/null && pbcopy < "$REPORT" && echo "(report copied to clipboard)"
}
trap finish EXIT
exec > >(tee "$REPORT") 2>&1
run(){ echo "+ $*"; "$@"; }

echo "=== 1. ASE pod and relay ==="
run kubectl get deployment "$DEPLOY" -n "$NS" -o jsonpath='{range .spec.template.spec.containers[*]}{.name}{"\n"}{end}'
CONTAINERS="$(kubectl get deployment "$DEPLOY" -n "$NS" -o jsonpath='{.spec.template.spec.containers[*].name}')"
if [[ " $CONTAINERS " == *" sybase-splunk-collector "* ]]; then REG=1; echo "[INFO] Splunk registration: REGISTERED (collector sidecars present)"
else
  REG=0
  echo
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo "[ALERT] Sybase is NOT registered with Splunk (no collector sidecars on $DEPLOY)."
  echo "        Splunk receives nothing from ASE. Register Sybase from the UI (REGISTER)."
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo
  command -v osascript >/dev/null && osascript -e 'display notification "Sybase is NOT registered with Splunk. Register it from the RunShore UI." with title "RunShore" sound name "Basso"' >/dev/null 2>&1 || true
fi
run kubectl get pods -n "$NS" -o wide
[[ "$(kubectl get deployment "$RELAY" -n "$NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" == "1" ]] && echo "[OK] relay $RELAY ready" || echo "[WARN] relay $RELAY not ready"
echo "+ execute_sql.sh sql/check_app_login.sql (read-only)"
CK="$(cd "$REPO" && bash "$APPS/sybase-java/execute_sql.sh" "$APPS/sybase-java/sql/check_app_login.sql" 2>&1)"
if printf '%s\n' "$CK" | grep -q 'LOGIN_EXISTS=1'; then echo "[OK] ASE answers; login runshore_app exists"
else echo "[FAIL] ASE did not answer the read-only check. Executor output:"; printf '%s\n' "$CK" | sed 's/^/    /'; exit 1; fi

echo; echo "=== 2. app path ==="
ST_OUT="$(bash "$APPS/runshore_apps.sh" status sybasejava 2>&1)"
if printf '%s\n' "$ST_OUT" | grep -q 'app :8082 running'; then echo "[OK] app already running (left running at the end)"
else
  echo "+ runshore_apps.sh start sybasejava"
  bash "$APPS/runshore_apps.sh" start sybasejava 2>&1 | grep -vE 'copied to clipboard|^Report'
  STARTED=1
fi
OK=0
for i in 1 2 3 4 5; do
  c="$(curl -s -o /dev/null -m 5 -w '%{http_code}' http://127.0.0.1:8082/api/orders || echo 000)"; [[ "$c" == 200 ]] && OK=$((OK+1)); sleep 1
done
echo "+ curl /api/orders x5 -> $OK x HTTP 200"
(( OK == 5 )) && echo "[OK] app path works after the pod change (relay + keeper + pool reconnect)" || { echo "[FAIL] app path: only $OK/5 requests succeeded"; exit 1; }
curl -s -m 5 http://127.0.0.1:8082/api/health; echo

echo; echo "=== 3. what Splunk sees ==="
if (( REG == 0 )); then
  echo "[ALERT] Sybase is not registered with Splunk: nothing to search."
  echo "[DONE] app path verified. Register Sybase from the UI, then run this script again."
  exit 2
fi
# Splunk details from CONNECTION INFO (same source as the UI)
CI="$(curl -s -m 10 http://localhost:9999/api/v1/connection-info 2>/dev/null || true)"
read -r WEBUI CI_NS CI_SECRET < <(printf '%s' "$CI" | python3 -c '
import json, sys
def find(o):
    if isinstance(o, dict):
        if o.get("platform") == "splunk" and o.get("webUI"): return o
        for v in o.values():
            r = find(v)
            if r: return r
    if isinstance(o, list):
        for v in o:
            r = find(v)
            if r: return r
try: s = find(json.load(sys.stdin)) or {}
except Exception: s = {}
print(s.get("webUI", "-"), s.get("namespace", "-"), s.get("secretUsed", "-"))' 2>/dev/null || echo "- - -")
if [[ "${WEBUI:--}" == "-" ]]; then
  WEBUI="http://localhost:18000/"; CI_SECRET="splunk-splunk-secret"
  echo "[WARN] RunShore UI backend (localhost:9999) not answering; using the CONNECTION INFO defaults"
else
  [[ "$CI_NS" != "-" ]] && SNS="$CI_NS"
  echo "[OK] CONNECTION INFO: Splunk Web UI $WEBUI, namespace $SNS, credentials secret $([[ "$CI_SECRET" == "-" ]] && echo "(not reported)" || echo "$CI_SECRET")"
fi
WC="$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$WEBUI" || echo 000)"
[[ "$WC" != 000 ]] && echo "[OK] Splunk Web UI $WEBUI answers (HTTP $WC)" || echo "[WARN] Splunk Web UI $WEBUI does not answer (is the platform's Splunk web access running?)"
SPOD="$(kubectl get pods -n "$SNS" -l app.kubernetes.io/instance=splunk-connect --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)"
[[ -n "$SPOD" ]] || SPOD="$(kubectl get pods -n "$SNS" -o name 2>/dev/null | grep standalone | head -1 | sed 's#pod/##')"
[[ -n "$SPOD" ]] || { echo "[FAIL] no running Splunk pod in namespace $SNS"; exit 1; }
echo "[INFO] Splunk pod: $SPOD"
# find the admin password: same approach as observability/splunk/lib/ensure_splunk_hec_token.sh,
# but the password only travels through stdin
ADMIN_SECRET=""
for s in $( [[ "${CI_SECRET:--}" != "-" ]] && echo "$CI_SECRET"; kubectl get secrets -n "$SNS" -o name | sed 's#secret/##' | grep -vx "${CI_SECRET:-none}"); do
  kubectl get secret "$s" -n "$SNS" -o jsonpath='{.data.password}' 2>/dev/null | grep -q . || continue
  code="$(kubectl get secret "$s" -n "$SNS" -o jsonpath='{.data.password}' | base64 --decode |
    kubectl exec -i -n "$SNS" "$SPOD" -- sh -c 'IFS= read -r pw; printf "user = \"admin:%s\"\n" "$pw" | curl -sk -K - -o /dev/null -w "%{http_code}" https://localhost:8089/services/server/info' 2>/dev/null)"
  [[ "$code" == 200 ]] && { ADMIN_SECRET="$s"; break; }
done
[[ -n "$ADMIN_SECRET" ]] || { echo "[FAIL] could not find the Splunk admin password in namespace $SNS"; exit 1; }
echo "[OK] Splunk admin credentials found in secret $ADMIN_SECRET (not shown)"
search(){  # search(query): runs a read-only export search inside the Splunk pod, prints CSV
  kubectl get secret "$ADMIN_SECRET" -n "$SNS" -o jsonpath='{.data.password}' | base64 --decode |
    kubectl exec -i -n "$SNS" "$SPOD" -- sh -c 'IFS= read -r pw; printf "user = \"admin:%s\"\n" "$pw" | curl -sk -K - https://localhost:8089/services/search/jobs/export -d output_mode=csv --data-urlencode "search=$1"' _ "$1"
}
echo "[INFO] waiting 70 s for the collector (every 30 s) and Fluent Bit (every 5 s)"; sleep 70
Q1='search index=main sourcetype="sybase:ase:activity" earliest=-10m | spath log | rex field=log "kind=(?<kind>\S+)" | stats count by kind'
echo "+ splunk search: $Q1"; R1="$(search "$Q1")"; printf '%s\n' "$R1"
Q2='search index=main sourcetype="sybase:ase:activity" earliest=-10m | spath log | rex field=log "kind=(?<kind>\S+)" | rex field=log "connections=(?<connections>\d+) active=(?<active>\d+) blocked=(?<blocked>\d+)" | search kind=server | head 6 | table _time connections active blocked'
echo "+ splunk search: $Q2"; R2="$(search "$Q2")"; printf '%s\n' "$R2"
Q3='search index=main sourcetype="sybase:ase" earliest=-60m | stats count'
echo "+ splunk search: $Q3"; R3="$(search "$Q3")"; printf '%s\n' "$R3"
printf '%s\n' "$R1" | grep -Eq '^"?server"?,' && echo "[OK] Splunk receives sybase:ase:activity (server lines include the app's sessions)" || echo "[WARN] no kind=server activity in the last 10 min yet"
link(){ python3 -c 'import sys, urllib.parse as u; print(sys.argv[1].rstrip("/") + "/en-US/app/search/search?" + u.urlencode({"q": sys.argv[2], "earliest": "-60m", "latest": "now"}))' "$WEBUI" "$1"; }
echo; echo "--- open in the Splunk Web UI (log in as admin; password: CONNECTION INFO in the RunShore UI)"
echo "  ASE activity, server lines (connections include the app's sessions):"
echo "    $(link 'search index=main sourcetype="sybase:ase:activity" | spath log | rex field=log "kind=(?<kind>\S+)" | rex field=log "connections=(?<connections>\d+) active=(?<active>\d+) blocked=(?<blocked>\d+)" | search kind=server | timechart span=1m max(connections) as connections max(active) as active max(blocked) as blocked')"
echo "  ASE activity by kind:"
echo "    $(link 'search index=main sourcetype="sybase:ase:activity" | spath log | rex field=log "kind=(?<kind>\S+)" | stats count by kind')"
echo "  ASE errorlog:"
echo "    $(link 'search index=main sourcetype="sybase:ase"')"
echo; echo "[DONE] read-only check complete."
