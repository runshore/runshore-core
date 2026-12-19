#!/usr/bin/env bash
###############################################################################
# apps/sybase-java/deploy.sh
#
# Deploys the Spring Boot Customer Orders application on SAP ASE (database
# runshore_app) from scratch, or completes a partial deployment. All phases run
# WITHOUT asking (by request, 9 Nov); the script stops at the first failure.
# Each phase is idempotent: what already exists and is correct is left as it is;
# what is missing is installed (phase 2 checks the server-side pieces first).
#
# The app is started EARLY (phase 6) so the Customer Orders page is on screen
# while the database is built: it shows an empty "waiting for the tables" view,
# then 0 orders after the schema, 3 after the seed, +4 after the smoke test.
# The Workload card follows: Not run -> Seeding -> Seeded -> Running -> Finished.
#
#   1. Preflight     tools, cluster, ASE pod, files present
#   2. Storage       check, in order, and install only what is missing:
#                    app volumes sybase-app-data/-log (kubernetes/deploy.sh; a kept
#                    volume from an earlier install is released first), their mounts
#                    in platform-sybase (kubernetes/apply-sybase-app-mounts.sh -- this
#                    restarts the ASE pod once), devices runshore_app_data_dev/_log_dev
#                    (db-platform/sybase/.../build_storage.sh), database runshore_app
#                    (sql/create_app_database.sql). Admin login from Secret
#                    platform-sybase-credentials, never printed. assessmentdb untouched.
#   3. Relay         deployment/runshore-app-ase-relay (kubernetes/ase-relay.yaml)
#   4. Build         Maven package of application/ (offline first); the app is
#                    stopped first; the previous JAR is backed up and restored
#                    if the build fails
#   5. App login     runshore_app + Secret runshore-app-credentials (create or
#                    reuse) and its database user (grants come in phase 7)
#   6. Start         runshore_apps.sh start sybasejava: the homepage opens and
#                    shows the empty view
#   7. Schema        sql/schema.sql -> 14 checks; then SELECT grants for
#                    runshore_app (write grants revoked) -> 11 checks, login tests
#   8. Seed data     sql/seed.sql (missing rows only) -> 10 checks; Workload
#                    card: Seeding (before the first row), then Seeded
#   9. Workload login runshore_workload: SELECT + INSERT/UPDATE on customer_orders,
#                    Secret runshore-workload-credentials -> 14 checks, tests
#  10. Smoke test    a short bounded workload (6 cycles, every 3rd rolled back):
#                    4 commits, 2 verified rollbacks, +4 orders, seed intact
#
# Uses the files in this folder (sql/, kubernetes/, application/), the shared lib.sh
# and, in phase 2 only, the platform's own build_storage.sh. Undo: teardown.sh.
# Safety: runshore_app only. Never assessmentdb, the platform-sybase
# Deployment, its collectors, Splunk or git. No password is printed.
###############################################################################
set -Eeuo pipefail
SJ_NO_PROMPT=1   # runs all phases without asking (by request, 9 Nov); stops at the first failure
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
sj_init_report "deploy"
BK="$HOME/Downloads/runshore_backups/sybasejava_deploy_$TS"
BUILD_STORAGE="$REPO/db-platform/sybase/deploy/kubernetes/build_storage.sh"
APP_PVS="sybase-app-data:sybase-app-data-pv sybase-app-log:sybase-app-log-pv"

# ---------------------------------------------------------------- 1
phase_start "1/10 Preflight" "Read-only: tools, cluster, ASE (answers as the administrator) and the files this deploy uses."
for t in kubectl python3 java mvn curl; do command -v $t >/dev/null || fail "$t not found"; done
# runshore-java25-v1: the app is built for Java 25 (pom java.version); stop here on an older Java.
JV="$(java -version 2>&1 | sed -nE 's/.*version "([0-9]+)[^"]*".*/\1/p' | head -n 1)"
[[ "$JV" =~ ^[0-9]+$ && "$JV" -ge 25 ]] || fail "Java 25 or newer needed (found: $(java -version 2>&1 | grep -m1 -i version || echo none)). Linux: sudo apt-get install -y openjdk-25-jdk-headless"
echo "[OK] $(java -version 2>&1 | sed -n 1p); $(mvn -v 2>/dev/null | sed -n 1p)"
kubectl get --raw='/readyz' >/dev/null 2>&1 || fail "Kubernetes API not reachable"
[[ "$(kubectl get deployment "$DEPLOY" -n "$NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" == 1 ]] || fail "platform-sybase is not ready"
echo "[OK] platform-sybase ready"
for f in "$EXEC" "$MANIFEST" "$LAUNCHER" "$APPDIR/pom.xml" \
         "$SQLD"/schema.sql "$SQLD"/verify_schema.sql "$SQLD"/seed.sql "$SQLD"/verify_seed.sql \
         "$SQLD"/check_app_login.sql "$SQLD"/grant_app_login.sql "$SQLD"/verify_app_login.sql "$SQLD"/app_login_select_test.sql "$SQLD"/app_login_write_test.sql \
         "$SQLD"/check_workload_login.sql "$SQLD"/grant_workload_login.sql "$SQLD"/verify_workload_login.sql "$SQLD"/workload_login_select_test.sql "$SQLD"/workload_login_write_test.sql \
         "$SQLD"/check_app_storage.sql "$SQLD"/create_app_database.sql "$SQLD"/ase_ping.sql \
         "$SJ_DIR"/kubernetes/deploy.sh "$SJ_DIR"/kubernetes/sybase-app-storage.yaml "$SJ_DIR"/kubernetes/apply-sybase-app-mounts.sh "$BUILD_STORAGE"; do
  [[ -f "$f" ]] || fail "missing: ${f#$REPO/}"
done
echo "[OK] all files present"
grep -q 'revoke insert, update, delete' "$SQLD/grant_app_login.sql" || fail "sql/grant_app_login.sql is the old version (no revokes)"
grep -q 'SELECT @@identity AS order_id' "$APPDIR/src/main/java/uk/co/runshore/sybase/CustomerOrderWorkload.java" 2>/dev/null || fail "CustomerOrderWorkload.java is missing or the first version"
run_master "$SQLD/ase_ping.sql" "ASE answers"; (( SQL_OK == 1 )) && grep -q 'ASE_PING=1' <<< "$OUT" || fail "ASE does not answer SQL as the administrator (Secret $ADMIN_SECRET)"
echo "[OK] ASE answers SQL as the administrator"

# ---------------------------------------------------------------- 2
phase_start "2/10 Storage" "Check, in order, what runshore_app needs on the server and install only what is missing: volumes, mounts, devices, database. assessmentdb is never touched."
# 2a. volumes: both claims Bound?
NEED_PVC=0
for pair in $APP_PVS; do
  pvc="${pair%%:*}"; pv="${pair#*:}"
  ph="$(kubectl get pvc "$pvc" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  if [[ "$ph" == Bound ]]; then echo "[OK] volume $pvc: Bound"; continue; fi
  echo "[INFO] volume $pvc: ${ph:-missing} -- will be created"; NEED_PVC=1
  pvph="$(kubectl get pv "$pv" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  if [[ "$pvph" == Released ]]; then   # kept from an earlier install: free it so the new claim can bind
    run kubectl patch pv "$pv" --type=json -p '[{"op":"remove","path":"/spec/claimRef"}]'
  fi
done
if (( NEED_PVC == 1 )); then
  run bash "$SJ_DIR/kubernetes/deploy.sh" || fail "app volumes could not be created"
fi
# 2b. mounts: does platform-sybase mount both claims?
CLAIMS="$(kubectl get deployment "$DEPLOY" -n "$NS" -o jsonpath='{.spec.template.spec.volumes[*].persistentVolumeClaim.claimName}' 2>/dev/null || true)"
if [[ " $CLAIMS " == *" sybase-app-data "* && " $CLAIMS " == *" sybase-app-log "* ]]; then
  echo "[OK] platform-sybase mounts sybase-app-data and sybase-app-log"
else
  echo "[INFO] platform-sybase does not mount the app volumes -- attaching them (the ASE pod restarts once; assessment volumes unchanged)"
  run bash "$SJ_DIR/kubernetes/apply-sybase-app-mounts.sh" || fail "app volumes could not be mounted"
  wait_ase_sql 600
fi
# 2c/2d. devices and database
run_master "$SQLD/check_app_storage.sql" "storage check"; (( SQL_OK == 1 )) || fail "could not read devices/databases"
if [[ "$(marker DEV_DATA)" == 1 && "$(marker DEV_LOG)" == 1 ]]; then
  echo "[OK] devices runshore_app_data_dev and runshore_app_log_dev exist"
else
  echo "[INFO] devices missing (data=$(marker DEV_DATA) log=$(marker DEV_LOG)) -- running the platform storage converger"
  echo "+ SYBASE_USER=<from Secret $ADMIN_SECRET> SYBASE_PASSWORD=<from Secret, not shown> bash ${BUILD_STORAGE#$REPO/}"
  set +e
  SYBASE_USER="$(secret_value "$ADMIN_SECRET" username)" SYBASE_PASSWORD="$(secret_value "$ADMIN_SECRET" password)" bash "$BUILD_STORAGE" > "$WORK/build_storage.out" 2>&1
  BRC=$?; set -e
  tail -25 "$WORK/build_storage.out"
  (( BRC == 0 )) || fail "build_storage.sh failed (exit $BRC)"
  run_master "$SQLD/check_app_storage.sql" "storage check"
  [[ "$(marker DEV_DATA)" == 1 && "$(marker DEV_LOG)" == 1 ]] || fail "devices still missing after build_storage.sh"
  echo "[OK] devices created"
fi
if [[ "$(marker APPDB)" == 1 ]]; then
  echo "[OK] database runshore_app exists"
else
  echo "[INFO] database runshore_app missing -- creating it on its own devices (500M data, 200M log)"
  run_master "$SQLD/create_app_database.sql" "create database"
  (( SQL_OK == 1 )) && grep -q 'RUNSHORE_APP_CREATE_BATCH_COMPLETED' <<< "$OUT" || fail "create database runshore_app failed"
  run_master "$SQLD/check_app_storage.sql" "storage check"
  [[ "$(marker APPDB)" == 1 ]] || fail "runshore_app still missing after create"
  echo "[OK] database runshore_app created"
fi
printf "select 'DB_CHECK=' + db_name()\ngo\n" > "$WORK/dbcheck.sql"
run_sql "$WORK/dbcheck.sql" "database check"
(( SQL_OK == 1 )) && grep -q 'DB_CHECK=runshore_app' <<< "$OUT" || fail "runshore_app is not online"
echo "[OK] runshore_app online"

# ---------------------------------------------------------------- 3
phase_start "3/10 Relay" "Apply deployment/$RELAY (127.0.0.1:15000 -> relay -> svc/platform-sybase:5000). platform-sybase is not touched."
set +e; DIFF="$(kubectl diff -f "$MANIFEST" 2>&1)"; DRC=$?; set -e
if (( DRC == 0 )); then echo "[OK] relay already as in the manifest"
elif (( DRC == 1 )); then run kubectl apply -f "$MANIFEST"
else printf '%s\n' "$DIFF"; fail "kubectl diff failed"; fi
run kubectl rollout status "deployment/$RELAY" -n "$NS" --timeout=120s || fail "relay not ready"

# ---------------------------------------------------------------- 4
phase_start "4/10 Build" "Stop the app, back up the JAR, build application/ with Maven (offline first). Build failure restores the previous JAR."
apps stop sybasejava || true
mkdir -p "$BK"; [[ -f "$JAR" ]] && run cp -p "$JAR" "$BK/"
# runshore-jconn-ensure: a fresh machine has no SAP jConnect in ~/.m2; register the customer-supplied JAR once
JC_VER=16.1; JC_LOCAL="$HOME/.m2/repository/com/sybase/jconn42/$JC_VER/jconn42-$JC_VER.jar"
if [[ ! -s "$JC_LOCAL" ]]; then
  # runshore-jconnect-find-v1: from SYBASE_JCONNECT_JAR, an SAP Open Client / ASE on this machine, or the
  # RunShore Sybase pod (the customer's own ASE) -- apps/sybase-java/find_jconnect.sh says where it looked.
  JC_SRC="$(bash "$REPO/apps/sybase-java/find_jconnect.sh")" || fail "SAP jConnect 16.1+ (jconn42.jar) not found (see above)."
  rm -rf "$HOME/.m2/repository/com/sybase/jconn42"   # also clears Maven's cached 'not found'
  echo "+ mvn install:install-file ${JC_SRC#$REPO/} -> com.sybase:jconn42:$JC_VER (local Maven repository)"
  mvn -q --batch-mode org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
    -Dfile="$JC_SRC" -DgroupId=com.sybase -DartifactId=jconn42 -Dversion="$JC_VER" -Dpackaging=jar -DgeneratePom=true \
    || fail "registering jconn42.jar with Maven failed"
  [[ -s "$JC_LOCAL" ]] && echo "[OK] SAP jConnect registered with Maven" || fail "jconn42 not in ~/.m2 after install-file"
fi
echo "+ (cd application && mvn -q -o -DskipTests package)"
if ! (cd "$APPDIR" && mvn -q -o -DskipTests package); then
  echo "[INFO] offline build failed; retrying online"
  if ! (cd "$APPDIR" && mvn -q -DskipTests package); then
    [[ -f "$BK/$(basename "$JAR")" ]] && cp -p "$BK/$(basename "$JAR")" "$JAR" && echo "[INFO] previous JAR restored"
    fail "build failed"
  fi
fi
echo "[OK] built $(ls -lh "$JAR" | awk '{print $5}') ${JAR#$REPO/}"

# ---------------------------------------------------------------- 5
phase_start "5/10 App login" "Login $APP_LOGIN + Secret $APP_SECRET (create or reuse) and its database user in runshore_app, so the app can start before the tables exist. SELECT grants follow in phase 7."
ensure_login "$APP_LOGIN" "$APP_SECRET" sybase-java "$SQLD/check_app_login.sql"
run_sql "$SQLD/grant_app_login.sql" "app user"; (( SQL_OK == 1 )) || fail "app user mapping failed"
echo "[OK] $APP_LOGIN ready to log in (grants on existing tables applied, if any)"

# ---------------------------------------------------------------- 6
phase_start "6/10 Start" "runshore_apps.sh start sybasejava: the Customer Orders page opens (fresh start) and shows the empty view until the tables exist. Keep it on screen."
apps start sybasejava || fail "the app did not start"
H="$(http_get /api/health)"; grep -q '"database" *: *"connected"' <<< "$H" || fail "/api/health: $H"
S="$(http_get /api/summary)"; grep -q '"order_count"' <<< "$S" || fail "/api/summary: $S"
P="$(http_get /)"; grep -q 'id="workloadState"' <<< "$P" || fail "homepage is not the current version"
echo "[OK] app up: /api/health connected; /api/summary $S"

# From here on, wait 6 s before each phase so the open page (5 s refresh) shows every step.
SJ_PHASE_PAUSE=6
# ---------------------------------------------------------------- 7
phase_start "7/10 Schema" "Run sql/schema.sql in runshore_app (creates missing tables; rebuilds an old shape only if the table is EMPTY), 14 checks; then SELECT grants for $APP_LOGIN (11 checks, login tests). The page then shows 0 orders."
run_sql "$SQLD/schema.sql" "schema"; (( SQL_OK == 1 )) || fail "schema.sql did not complete cleanly"
run_sql "$SQLD/verify_schema.sql" "verify schema"; checks_ok 14 VERIFY_SCHEMA_ALL_CHECKS_OK || fail "schema checks failed"
echo "[OK] schema: 14 checks passed"

run_sql "$SQLD/grant_app_login.sql" "app grants"; (( SQL_OK == 1 )) || fail "app grants failed"
run_sql "$SQLD/verify_app_login.sql" "verify app login"; checks_ok 11 VERIFY_APP_LOGIN_ALL_CHECKS_OK || fail "app login checks failed"
run_as "$APP_LOGIN" "$APP_SECRET" "$SQLD/app_login_select_test.sql" yes
(( ARC == 0 )) && grep -q "APP_LOGIN=$APP_LOGIN" <<< "$AOUT" && grep -q APP_SELECT_TEST_END <<< "$AOUT" || fail "$APP_LOGIN cannot log in or read"
echo "[OK] $APP_LOGIN: 11 checks (SELECT only, no other grant, no roles); logs in and reads"
# Writes are proved impossible from the grants (verify_app_login.sql), not by
# attempting them, so no "permission denied" messages appear. The live refusal
# test is kept in sql/app_login_write_test.sql (run it as the login when wanted).

# ---------------------------------------------------------------- 8
# Workload card status: the same file the workload writes and the page reads
# (~/.runshore-apps/sybasejava-workload.status). SEEDING is written BEFORE the first
# seed row and the page reads the orders before the status, so the seed orders are
# never shown under "Not run". A running workload's status is never overwritten.
seed_status() {     # seed_status <STATE> "<detail>"
  local sf="$ST/sybasejava-workload.status" st="" pid=""
  st="$(sed -n 's/^state=//p' "$sf" 2>/dev/null || true)"
  pid="$(sed -n 's/^pid=//p' "$sf" 2>/dev/null || true)"
  case "$st" in STARTING|RUNNING|STOPPING)
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      echo "  workload status left as $st (a workload is running, PID $pid)"; return 0; fi;;
  esac
  mkdir -p "$ST"
  if printf 'state=%s\ndetail=%s\nupdated=%s\n' "$1" "$2" "$(date '+%Y-%m-%dT%H:%M:%S%z')" > "$sf.tmp" && mv -f "$sf.tmp" "$sf"; then
    echo "+ workload status -> state=$1 detail=\"$2\"   (${sf/#$HOME/~})"
  else echo "  [WARN] could not write ${sf/#$HOME/~}"; fi
}
phase_start "8/10 Seed data" "Run sql/seed.sql (inserts only the missing seed rows), then 10 checks. The Workload card shows Seeding before the first seed row and Seeded once the checks pass; the page then shows the 3 seed orders."
seed_status SEEDING "loading seed data (sql/seed.sql)"
run_sql "$SQLD/seed.sql" "seed"; (( SQL_OK == 1 )) || { seed_status SEED_FAILED "seed.sql did not complete cleanly"; fail "seed.sql did not complete cleanly"; }
run_sql "$SQLD/verify_seed.sql" "verify seed"; checks_ok 10 VERIFY_SEED_ALL_CHECKS_OK || { seed_status SEED_FAILED "seed checks failed"; fail "seed checks failed"; }
echo "[OK] seed: 10 checks passed"
SEED_N="$(http_get /api/summary | python3 -c 'import json,sys; print(json.load(sys.stdin)["order_count"])' 2>/dev/null || echo "?")"
seed_status SEEDED "$SEED_N seed orders loaded; workload not run yet"

# ---------------------------------------------------------------- 9
phase_start "9/10 Workload login" "Login $WL_LOGIN + Secret $WL_SECRET (create or reuse): SELECT on 3 tables + INSERT/UPDATE on customer_orders, 14 checks, then write tests in a rolled-back transaction."
ensure_login "$WL_LOGIN" "$WL_SECRET" sybase-java-workload "$SQLD/check_workload_login.sql"
run_sql "$SQLD/grant_workload_login.sql" "workload grants"; (( SQL_OK == 1 )) || fail "workload grants failed"
run_sql "$SQLD/verify_workload_login.sql" "verify workload login"; checks_ok 14 VERIFY_WORKLOAD_LOGIN_ALL_CHECKS_OK || fail "workload login checks failed"
run_as "$WL_LOGIN" "$WL_SECRET" "$SQLD/workload_login_select_test.sql" yes
(( ARC == 0 )) && grep -q "APP_LOGIN=$WL_LOGIN" <<< "$AOUT" || fail "$WL_LOGIN cannot log in or read"
echo "[OK] $WL_LOGIN: 14 checks (SELECT on 3 tables, INSERT/UPDATE on customer_orders only); logs in and reads"
# DELETE / other writes / DDL are proved absent from the grants (verify_workload_login.sql);
# INSERT and UPDATE are exercised for real by the smoke test in phase 10.

# ---------------------------------------------------------------- 10
phase_start "10/10 Smoke test" "Bounded workload in the foreground as $WL_LOGIN: 6 cycles, every 3rd rolled back -> 4 commits, 2 verified rollbacks, +4 orders. Nothing is deleted. 2 s between cycles (~15 s), so the page shows Running and the orders climb 3 -> 7."
BEFORE_N="$(http_get /api/summary | python3 -c 'import json,sys; print(json.load(sys.stdin)["order_count"])')"
mkdir -p "$EVD" "$ST"; EV="$EVD/workload-smoke-$TS.log"; WLOG="$ST/sybasejava-workload-smoke-$TS.log"; SF="$ST/sybasejava-workload.status"
# "$SF" is not removed: it says Seeded (phase 8) until the workload's first write
# (STARTING), so the card never drops back to "Not run". The checks below need
# state=FINISHED, which only this run's workload writes.
export SYBASE_DB_USER="$WL_LOGIN"; SYBASE_DB_PASSWORD="$(secret_value "$WL_SECRET" password)"; export SYBASE_DB_PASSWORD
[[ -n "$SYBASE_DB_PASSWORD" ]] || fail "could not read the workload password"
echo "+ SYBASE_DB_USER=$WL_LOGIN SYBASE_DB_PASSWORD=<from Secret, not shown> java -jar ${JAR#$REPO/} --spring.profiles.active=workload --spring.main.web-application-type=none ... max-cycles=6 rollback-every=3"
( cd "$APPDIR" && exec java -jar "$JAR" --spring.profiles.active=workload --spring.main.web-application-type=none \
    --spring.datasource.hikari.maximum-pool-size=2 --spring.datasource.hikari.data-source-properties.APPLICATIONNAME=runshore-sybase-workload \
    --runshore.workload.workers=1 --runshore.workload.pause-ms=2000 --runshore.workload.max-cycles=6 --runshore.workload.max-minutes=5 \
    --runshore.workload.rollback-every=3 --runshore.workload.status-file="$SF" --runshore.workload.evidence-file="$EV" ) > "$WLOG" 2>&1 &
WPID=$!; unset SYBASE_DB_PASSWORD
RC=""
for i in $(seq 1 120); do if ! kill -0 "$WPID" 2>/dev/null; then RC=0; wait "$WPID" || RC=$?; break; fi; sleep 1; done
[[ -n "$RC" ]] || { kill "$WPID" 2>/dev/null; fail "smoke test still running after 120 s (stopped)"; }
echo "--- evidence"; sed 's/^/  /' "$EV" 2>/dev/null || true
sv() { grep "^$1=" "$SF" 2>/dev/null | cut -d= -f2-; }
AFTER_N="$(http_get /api/summary | python3 -c 'import json,sys; print(json.load(sys.stdin)["order_count"])')"
WPW="$(secret_value "$WL_SECRET" password)"; LEAK=0; grep -qF -- "$WPW" "$WLOG" "$EV" 2>/dev/null && LEAK=1; unset WPW
run_sql "$SQLD/verify_seed.sql" "verify seed"
if [[ "$RC" == 0 && "$(sv state)" == FINISHED && "$(sv commits)" == 4 && "$(sv rollbacks)" == 2 && "$(sv failures)" == 0 \
      && "$((AFTER_N - BEFORE_N))" == 4 && "$LEAK" == 0 ]] && checks_ok 10 VERIFY_SEED_ALL_CHECKS_OK; then
  echo "[OK] smoke test: 4 commits, 2 verified rollbacks, orders $BEFORE_N -> $AFTER_N, seed intact, no password in logs"
else
  echo "--- workload log (last 25 lines)"; tail -25 "$WLOG" | sed 's/^/  /'
  fail "smoke test: exit $RC state=$(sv state) commits=$(sv commits) rollbacks=$(sv rollbacks) failures=$(sv failures) orders $BEFORE_N->$AFTER_N leak=$LEAK last_error=$(sv last_error)"
fi
echo; echo "[DONE] Customer Orders deployed and verified. App: http://127.0.0.1:8082/   Undo: bash ${SJ_DIR#$REPO/}/teardown.sh"
