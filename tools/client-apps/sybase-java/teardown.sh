#!/usr/bin/env bash
###############################################################################
# tools/client-apps/sybase-java/teardown.sh
#
# Removes the Spring Boot Customer Orders application from RunShore, in the
# reverse order of deploy.sh. Runs all phases WITHOUT asking (by request,
# 9 Nov); stops at the first failure. Safe to rerun: what is already gone is
# reported and skipped (also on a fresh ASE without runshore_app). The rows
# are always exported before the tables go.
#
#   1. Stop          workload (graceful), app, its port-forward
#                    (runshore_apps.sh stop sybasejava)
#   2. Relay         delete deployment/runshore-app-ase-relay only
#   3. Logins        drop database users and server logins runshore_workload
#                    and runshore_app (sql/drop_app_logins.sql), then delete
#                    Secrets runshore-workload-credentials, runshore-app-credentials
#   4. Tables        export every row to runtime/assessments/sybasejava/
#                    (sql/export_app_data.sql), then DROP customer_orders,
#                    products, customers (sql/drop_app_schema.sql).
#                    IRREVERSIBLE for the data (the export is the record).
#   5. Local files   remove the app's PID/status files in ~/.runshore-apps
#                    (logs are kept)
#
# Kept on purpose: the runshore_app DATABASE and its devices/PVCs (created by
# the Sybase storage setup), the built JAR and all source/SQL files, the
# evidence and logs. Never touched: assessmentdb, the platform-sybase
# Deployment, its collectors, Splunk, git.
# Redeploy afterwards: deploy.sh. No password is printed.
###############################################################################
set -Eeuo pipefail
SJ_NO_PROMPT=1   # teardown runs without phase prompts
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
sj_init_report "teardown"
kubectl get --raw='/readyz' >/dev/null 2>&1 || fail "Kubernetes API not reachable"

# ---------------------------------------------------------------- 1
phase_start "1/5 Stop" "Stop the workload, the app and its port-forward, then make sure http://127.0.0.1:8082/ is no longer served: any leftover Customer Orders Java process (also one started by hand or by an earlier test) is stopped (TERM, -9 after 20 s). Other programs are never killed."
apps stop sybasejava || true
# Leftovers not tracked by runshore_apps.sh: only Java processes running this app's JAR.
JAVA_RE='^([^ ]*/)?java '
for p in $(pgrep -f 'sybase-customer-orders-1.0.0.jar' || true); do
  cmd="$(ps -o command= -p "$p" 2>/dev/null || true)"
  [[ "$cmd" =~ $JAVA_RE ]] || continue
  echo "[INFO] leftover Customer Orders process PID $p: $(cut -c1-100 <<< "$cmd")"
  run kill "$p" || true
  for i in $(seq 1 40); do kill -0 "$p" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$p" 2>/dev/null; then run kill -9 "$p" || true; fi
done
L="$(lsof -nP -iTCP:8082 -sTCP:LISTEN -t 2>/dev/null || true)"
[[ -z "$L" ]] || fail "port 8082 is held by another program (PID $L: $(ps -o command= -p "$L" 2>/dev/null | cut -c1-80)); it was left alone"
C="$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://127.0.0.1:8082/ 2>/dev/null || true)"
[[ -z "$C" || "$C" == 000 ]] || fail "http://127.0.0.1:8082/ still answers (HTTP $C)"
echo "[OK] app and workload stopped; http://127.0.0.1:8082/ no longer answers (an open browser tab will show a connection error)"

# ---------------------------------------------------------------- 2
phase_start "2/5 Relay" "Delete deployment/$RELAY (namespace $NS). platform-sybase and its collectors are not touched."
if kubectl get deployment "$RELAY" -n "$NS" >/dev/null 2>&1; then
  run kubectl delete deployment "$RELAY" -n "$NS" --wait=true
else echo "[OK] relay already removed"; fi
echo "[INFO] platform-sybase (unchanged): $(kubectl get deployment "$DEPLOY" -n "$NS" -o jsonpath='{.status.readyReplicas}/{.spec.replicas} ready, containers {.spec.template.spec.containers[*].name}')"

# ---------------------------------------------------------------- 3
phase_start "3/5 Logins" "Drop users and logins $WL_LOGIN and $APP_LOGIN (sql/drop_app_logins.sql), then delete Secrets $WL_SECRET and $APP_SECRET."
# Does runshore_app exist at all? (A fresh ASE has none: then there are no database users
# or tables, only possibly leftover server logins.)
run_master "$SQLD/check_app_storage.sql" "storage check"; (( SQL_OK == 1 )) || fail "could not read the server state"
APPDB="$(marker APPDB)"
if [[ "$APPDB" == 1 ]]; then
  run_sql "$SQLD/drop_app_logins.sql" "drop logins"
  (( SQL_OK == 1 )) && [[ "$(marker LOGINS_LEFT)" == 0 && "$(marker USERS_LEFT)" == 0 ]] || fail "logins/users not removed (are sessions still open?)"
  echo "[OK] logins and users removed"
elif [[ "$(marker APP_LOGINS)" == 0 ]]; then
  echo "[OK] database runshore_app does not exist and no app logins are on the server -- nothing to drop"
else
  echo "[INFO] database runshore_app does not exist; dropping the leftover server logins"
  run_master "$SQLD/drop_app_logins_master.sql" "drop logins (master)"
  (( SQL_OK == 1 )) && [[ "$(marker LOGINS_LEFT)" == 0 ]] || fail "leftover logins not removed (are sessions still open?)"
  echo "[OK] leftover logins removed"
fi
for s in "$WL_SECRET" "$APP_SECRET"; do
  if secret_exists "$s"; then run kubectl delete secret "$s" -n "$NS"; else echo "[OK] Secret $s already removed"; fi
done

# ---------------------------------------------------------------- 4
phase_start "4/5 Tables" "Export all rows to runtime/assessments/sybasejava/, then DROP customer_orders, products, customers in runshore_app. The data cannot be recovered except from the export."
if [[ "$APPDB" != 1 ]]; then
  echo "[OK] database runshore_app does not exist -- no tables to export or drop"
else
mkdir -p "$EVD"; EXPORT="$EVD/teardown-export-$TS.txt"
run_sql "$SQLD/export_app_data.sql" "export"
(( SQL_OK == 1 )) || fail "export failed; nothing dropped"
printf '%s\n' "$OUT" > "$EXPORT"
echo "[OK] export saved: ${EXPORT#$REPO/} (customers=$(marker EXPORT_customers), products=$(marker EXPORT_products), orders=$(marker EXPORT_customer_orders))"
run_sql "$SQLD/drop_app_schema.sql" "drop tables"
(( SQL_OK == 1 )) && [[ "$(marker TABLES_LEFT)" == 0 ]] || fail "tables not dropped"
echo "[OK] tables dropped; database runshore_app kept"
fi

# ---------------------------------------------------------------- 5
phase_start "5/5 Local files" "Remove ~/.runshore-apps/sybasejava-*.pid and the workload status file (logs kept)."
for f in "$ST"/sybasejava-*.pid "$ST/sybasejava-workload.status"; do
  if [[ -e "$f" ]]; then run rm -f "$f"; fi
done
echo "[OK] local state files removed"
echo; echo "[DONE] Customer Orders removed. Kept: $([[ "$APPDB" == 1 ]] && echo "database runshore_app, ")JAR, sources, SQL files, evidence (${EVD#$REPO/}). Redeploy: bash ${SJ_DIR#$REPO/}/deploy.sh"
