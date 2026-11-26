#!/usr/bin/env bash
###############################################################################
# tools/client-apps/check_app_deployments.sh  [wordpress|idurar|django|sybasejava|all]   (default: all)
#   bash tools/client-apps/check_app_deployments.sh django      (one app)
#
# Baseline before the client-app refactor: confirms each RunShore client app
# deploys and passes, starting from a cleaned state (local minikube scope).
#
#   WordPress   -> MySQL        clean: runshore_apps.sh stop wordpress
#                               deploy: wordpress/setup/setup-wordpress.sh
#   IDURAR      -> MongoDB      clean: runshore_apps.sh stop idurar
#                               deploy: runshore_apps.sh setup idurar (its one question answered y)
#   Django      -> PostgreSQL   clean: runshore_apps.sh stop django
#                               deploy: django/setup/setup-django-postgres.sh
#   Sybase Java -> SAP ASE      clean: sybase-java/teardown.sh (rows exported first)
#                               deploy: sybase-java/deploy.sh
#
# Only Sybase Java has a teardown today; the other three are cleaned by stopping
# them (giving them deploy.sh/teardown.sh is the refactor).
# Each app is then checked here, independently of its own script (the launcher
# always exits 0, so exit codes alone are not trusted).
# An app whose database is not deployed is NOT TESTED: deploy that database in
# the UI and run this again for that app.
#
# Never touches the databases' own deployments, assessmentdb, httpd/8000,
# secure.sh or git. No password is printed. Report: tools/client-apps/runtime/
# reports/ (git-ignored), also copied to the clipboard.
# Each app's clean and deploy output is shown line by line as it runs (and kept in
# full under the report's folder).
###############################################################################
set -uo pipefail
APPS="$(cd "$(dirname "$0")" && pwd)"            # tools/client-apps (this script lives there)
REPO="$(cd "$APPS/../.." && pwd)"
LAUNCHER="$APPS/runshore_apps.sh"
CTX="${KUBE_CONTEXT:-minikube}"
WANT="${1:-all}"
TS="$(date +%Y%m%d_%H%M%S)"
RPT="$APPS/runtime/reports"
OUT="$RPT/check_app_deployments_$TS.txt"
LOGD="$RPT/check_app_deployments_$TS"

run()  { echo "+ $*"; "$@"; }
# "  | " in front of every line, passed on as soon as each line arrives (sed would hold
# its output in blocks when writing into a pipe, so a long deploy went quiet)
prefix() { local l; while IFS= read -r l || [ -n "$l" ]; do printf '  | %s\n' "$l"; done; }
k()    { kubectl --context "$CTX" --request-timeout=15s "$@"; }
code() { local c; c="$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$1" 2>/dev/null)"; echo "${c:-000}"; }
say()  { echo; echo "=== $*"; }
ok()   { echo "  [OK] $*"; }
bad()  { echo "  [FAIL] $*"; FAILED=1; }

# ---------------------------------------------------------------- databases (read-only)
db_wordpress()  { k get svc -A --no-headers 2>/dev/null | awk '$2=="pxc-db-haproxy"{f=1} END{exit !f}'; }
db_idurar()     { [ "$(k get psmdb -n mongodb -o jsonpath='{.items[0].status.state}' 2>/dev/null)" = ready ]; }
db_django()     { [ -n "$(k get pods -n postgres -l cnpg.io/cluster=platform-postgres,role=primary -o name 2>/dev/null)" ]; }
db_sybasejava() { [ "$(k get deployment platform-sybase -n sybase -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" = 1 ]; }
dbname() { case "$1" in wordpress) echo MySQL;; idurar) echo MongoDB;; django) echo PostgreSQL;; sybasejava) echo "Sybase ASE";; esac; }
label()  { case "$1" in wordpress) echo WordPress;; idurar) echo IDURAR;; django) echo Django;; sybasejava) echo "Sybase Java";; esac; }

# ---------------------------------------------------------------- clean + deploy
clean_app() {
  case "$1" in
    sybasejava) run bash "$APPS/sybase-java/teardown.sh";;
    *)          run bash "$LAUNCHER" stop "$1";;
  esac
}
deploy_app() {
  case "$1" in
    wordpress)  run bash "$APPS/wordpress/setup/setup-wordpress.sh";;
    idurar)     run env RUNSHORE_TEST_ANSWER=y bash "$LAUNCHER" setup idurar;;
    django)     run bash "$APPS/django/setup/setup-django-postgres.sh";;
    sybasejava) run bash "$APPS/sybase-java/deploy.sh";;
  esac
}

# ---------------------------------------------------------------- independent checks
idurar_dir() { for d in "$APPS/idurar/application" "$APPS/idurar-erp-crm-master"; do [ -f "$d/backend/package.json" ] && { echo "$d"; return; }; done; }
verify_app() {
  local c b d m
  case "$1" in
    wordpress)
      c="$(code http://127.0.0.1:8088/)"
      case "$c" in 2*|3*) ok "http://127.0.0.1:8088/ answers HTTP $c";; *) bad "http://127.0.0.1:8088/ answers HTTP $c";; esac
      b="$(curl -sL -m 10 http://127.0.0.1:8088/ 2>/dev/null)"
      if grep -q 'Error establishing a database connection' <<< "$b"; then bad "WordPress page shows a database connection error"
      elif [ -n "$b" ]; then ok "WordPress page renders without a database error"
      else bad "WordPress page is empty"; fi
      d="$(curl -s -o /dev/null -m 10 -w '%{redirect_url}' http://127.0.0.1:8088/ 2>/dev/null)"
      case "$d" in *wp-admin/install.php*) bad "WordPress is not installed (http://127.0.0.1:8088/ redirects to wp-admin/install.php)";;
        *) ok "WordPress is installed (no redirect to the install page)";; esac ;;
    idurar)
      c="$(code http://localhost:3000/)"; [ "$c" = 200 ] && ok "frontend http://localhost:3000/ HTTP 200" || bad "frontend http://localhost:3000/ HTTP $c"
      c="$(code http://localhost:8888/api/)"
      case "$c" in 000|5*) bad "backend http://localhost:8888/api/ HTTP $c";; *) ok "backend http://localhost:8888/api/ answers HTTP $c";; esac
      d="$(idurar_dir)"
      echo "+ (cd ${d#$REPO/}/backend && node: connect with IDURAR's .env, count admins)   (password not shown)"
      m="$(cd "$d/backend" 2>/dev/null && node -e '
        require("dotenv").config({ path: ".env" });
        require("mongoose").connect(process.env.DATABASE, { serverSelectionTimeoutMS: 15000 })
          .then(async (m) => { console.log(await m.connection.db.collection("admins").countDocuments()); process.exit(0); })
          .catch((e) => { console.log("ERR " + e.message.replace(/\/\/[^@]*@/, "//****@")); process.exit(1); });' 2>&1 | tail -1)"
      case "$m" in ''|*[!0-9]*) bad "MongoDB check: ${m:-no answer}";; 0) bad "MongoDB idurar database has no admin";; *) ok "MongoDB idurar database reachable through 127.0.0.1:27018, $m admin(s)";; esac ;;
    django)
      c="$(code http://127.0.0.1:8001/admin/login/)"; [ "$c" = 200 ] && ok "http://127.0.0.1:8001/admin/login/ HTTP 200" || bad "http://127.0.0.1:8001/admin/login/ HTTP $c"
      if grep -q '\[PASS\] PostgreSQL database' "$LOGD/django.log" 2>/dev/null; then ok "$(grep -o 'PostgreSQL database .*' "$LOGD/django.log" | tail -1)"
      else bad "setup did not report its PostgreSQL table check"; fi ;;
    sybasejava)
      b="$(curl -s -m 10 http://127.0.0.1:8082/api/health 2>/dev/null)"
      grep -q '"database" *: *"connected"' <<< "$b" && ok "/api/health: database connected" || bad "/api/health: ${b:-no answer}"
      m="$(curl -s -m 10 http://127.0.0.1:8082/api/summary 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["order_count"])' 2>/dev/null)"
      [ "$m" = 7 ] && ok "7 orders (3 seed + 4 smoke test) -- started from empty tables" || bad "order count ${m:-unknown}, expected 7 after a clean deploy" ;;
  esac
}

# ---------------------------------------------------------------- main
main() {
echo "== RunShore client apps: deployment check (clean -> deploy -> verify) == $(date '+%Y-%m-%d %H:%M:%S %Z')"
case "$WANT" in all) APPLIST="wordpress idurar django sybasejava";; wordpress|idurar|django|sybasejava) APPLIST="$WANT";;
  *) echo "usage: bash $0 [wordpress|idurar|django|sybasejava|all]"; return 2;; esac

say "1. Preflight (read-only)"
for t in kubectl curl python3 node php java mvn lsof; do
  if command -v "$t" >/dev/null; then echo "  [OK] $t"; else echo "  [WARN] $t not found"; fi
done
[ -x "$LAUNCHER" ] || [ -f "$LAUNCHER" ] || { echo "  [STOP] $LAUNCHER not found"; return 1; }
echo "+ kubectl --context $CTX get --raw /readyz"
k get --raw /readyz >/dev/null 2>&1 || { echo "  [STOP] minikube ($CTX) is not reachable. Start it, then run this again."; return 1; }
ok "minikube API reachable"
CUR="$(kubectl config current-context 2>/dev/null)"; echo "  kubectl current context: ${CUR:-none}"

PLAN=""; SKIP=""
for a in $APPLIST; do
  if ! "db_$a"; then SKIP="$SKIP $a"; echo "  $(label $a): $(dbname $a) NOT deployed -> NOT TESTED"
  elif [ "$a" = sybasejava ] && [ "$CUR" != "$CTX" ]; then SKIP="$SKIP $a"; echo "  Sybase Java: kubectl current context is '$CUR', not '$CTX' (its scripts use the current context) -> NOT TESTED"
  else PLAN="$PLAN $a"; echo "  $(label $a): $(dbname $a) deployed -> clean, deploy, verify"; fi
done
[ -n "$PLAN" ] || { echo; echo "  Nothing to test: deploy a database in the UI first."; summary; return 1; }
case " $PLAN " in *" sybasejava "*) echo; echo "  Note: Sybase Java teardown exports then DROPS its 3 tables in runshore_app (database kept); deploy rebuilds them.";; esac

echo
printf '  Run clean -> deploy -> verify for:%s? (Type y and Enter. Do not paste other commands while this waits.) ' "$PLAN"
if [ -n "${RUNSHORE_TEST_ANSWER:-}" ]; then ans="$RUNSHORE_TEST_ANSWER"; echo "$ans"; else read -r ans < /dev/tty || ans=""; echo; fi
[ "$ans" = y ] || { echo "  Not run -- nothing changed."; return 0; }
mkdir -p "$LOGD"

n=1
for a in $PLAN; do
  n=$((n+1)); FAILED=0; t0=$(date +%s)
  say "$n. $(label $a) ($(dbname $a))"
  echo "--- clean (now) -> next: deploy"
  clean_app "$a" 2>&1 | tee "$LOGD/$a-clean.log" | prefix; rc=${PIPESTATUS[0]}
  [ $rc = 0 ] || bad "clean exited $rc"
  if [ $FAILED = 0 ]; then
    echo "--- deploy (now) -> next: verify"
    deploy_app "$a" 2>&1 | tee "$LOGD/$a.log" | prefix; rc=${PIPESTATUS[0]}
    [ $rc = 0 ] || bad "deploy exited $rc"
    grep -qE '^[[:space:]]*\[(FAIL|STOP)\]' "$LOGD/$a.log" && bad "deploy reported: $(grep -E '^[[:space:]]*\[(FAIL|STOP)\]' "$LOGD/$a.log" | head -1 | sed 's/^[[:space:]]*//')"
    echo "--- verify (now)"
    verify_app "$a"
  fi
  secs=$(( $(date +%s) - t0 ))
  if [ $FAILED = 0 ]; then RES="$RES|$a PASS ${secs}s"; else RES="$RES|$a FAIL ${secs}s"; fi
done
summary
}

summary() {
  say "RESULT"
  local all=1 a r
  for a in wordpress idurar django sybasejava; do
    case " $APPLIST " in *" $a "*) ;; *) continue;; esac
    r="$(tr '|' '\n' <<< "${RES:-}" | awk -v a="$a" '$1==a{print $2" ("$3")"}')"
    case " $SKIP " in *" $a "*) r="NOT TESTED ($(dbname $a) not deployed, or wrong kubectl context)";; esac
    [ -n "$r" ] || r="NOT RUN"
    case "$r" in PASS*) ;; *) all=0;; esac
    printf '  %-12s %-11s %s\n' "$(label $a)" "$(dbname $a)" "$r"
  done
  echo
  if [ $all = 1 ]; then echo "  ALL PASSED -- ready to refactor."; else echo "  NOT all passed -- fix or deploy the missing database before refactoring."; fi
  [ -d "$LOGD" ] && echo "  Full logs: ${LOGD#$REPO/}/"
  [ $all = 1 ]
}

RES=""; SKIP=""; APPLIST=""
mkdir -p "$RPT"
main 2>&1 | tee "$OUT"; RC=${PIPESTATUS[0]}
echo "Report: ${OUT#$REPO/}"
command -v pbcopy >/dev/null && pbcopy < "$OUT" && echo "[OK] copied to clipboard"
exit $RC
