#!/usr/bin/env bash
# runshore_apps.sh  start|stop|status  [wordpress|idurar|django|sybasejava|all]   (default: status all)
#                   setup idurar   (one time: database user, backend/.env, npm install, IDURAR's own setup)
# Starts and stops the client apps that use the RunShore databases (local Minikube scope).
#
#  wordpress  PHP built-in server on 127.0.0.1:8088 + a kubectl port-forward 127.0.0.1:13307 -> MySQL
#             (pxc-db-haproxy:3306). The port-forward runs under the platform's keeper
#             (platform/lib/keep_forwarding.sh), so it comes back when MySQL's pods restart.
#             The WordPress folder: WP_DIR=..., or the one saved last time, or taken from the PHP
#             server already running on 8088 (its -t folder or working folder).
#             stop ends a running WordPress workload first (gracefully, wordpress/workload.sh), then the app.
#  idurar     backend (node, :8888) + frontend (vite, :3000) + a port-forward 127.0.0.1:27018 to the
#             RunShore MongoDB PRIMARY (follows a failover). Needs "setup idurar" once.
#             stop ends a running IDURAR workload first (gracefully, idurar/workload.sh), then the app.
#  django     Django on 127.0.0.1:8001 + a port-forward 127.0.0.1:5433 -> RunShore PostgreSQL
#             (svc/platform-postgres-rw, under the keeper). start runs django/setup/setup-django-postgres.sh,
#             which creates only what is missing (venv, database user, project) and starts it.
#             stop ends a running Django workload first (gracefully, django/workload.sh), then the app.
#  sybasejava Spring Boot Customer Orders on 127.0.0.1:8082 + a port-forward 127.0.0.1:15000 to the
#             SAP ASE relay (deployment/runshore-app-ase-relay -> svc/platform-sybase:5000, under the
#             keeper). Logs in as runshore_app (SELECT only); password from Secret runshore-app-credentials.
#             A fresh start opens http://127.0.0.1:8082/ in the browser once the app is ready
#             (not again when it is already running; RUNSHORE_NO_BROWSER=1 turns this off).
#             stop ends a running Customer Orders workload first (gracefully), then the app.
#
# Everything starts detached (its own session): closing the Terminal cannot stop it.
# stop stops only this app's own processes (PHP on 8088, the keeper and kubectl port-forward on 13307);
# it never touches httpd (80, 8000) or anything else. Prints no password. Output is copied to the clipboard.
set -uo pipefail
ACTION="${1:-status}"; APP="${2:-all}"
REPO="${REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
DEMOS="${DEMOS:-$HOME/runshore-demos}"   # old location, still searched
APPS="$(cd "$(dirname "$0")" && pwd)"     # apps: where the apps live (moved here 5 Nov)
CTX="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || echo minikube)}"
ST="$HOME/.runshore-apps"; mkdir -p "$ST"
RPT="$APPS/runtime/reports"; mkdir -p "$RPT"   # reports stay in the repo (git-ignored), not ~/Downloads
OUT="$RPT/runshore_apps_${ACTION}_$(date +%Y%m%d_%H%M%S).txt"
ask() {
  printf '  %s (Type y and Enter. Do not paste other commands while this waits.) ' "$1"
  if [ "${RUNSHORE_APPS_REPAIRING:-}" = 1 ]; then echo "y   (automatic: Start is restoring what the app needs)"; return 0; fi
  if [ -n "${RUNSHORE_TEST_ANSWER:-}" ]; then ans="$RUNSHORE_TEST_ANSWER"; echo "$ans"; else read -r ans < /dev/tty || ans=""; fi
  [ "$ans" = "y" ]
}
# dbplat-start-ensure: Start checks what each app needs in its database and, when something is
# missing (e.g. after the database was destroyed and deployed again), runs that app's own setup,
# which creates only what is missing. The setups call Start themselves; RUNSHORE_APPS_REPAIRING=1
# marks that inner Start so it never starts a second repair.
repair() {   # $1 app, $2 what is missing, then the setup command
  local what="$1" why="$2"; shift 2
  if [ "${RUNSHORE_APPS_REPAIRING:-}" = 1 ]; then echo "  [STOP] $what: $why (already restoring -- not trying again)"; return 1; fi
  echo "  [REPAIR] $what: $why -- restoring it now (its setup creates only what is missing)"
  echo "+ $*"
  export RUNSHORE_APPS_REPAIRING=1
  "$@"; local rc=$?
  unset RUNSHORE_APPS_REPAIRING
  [ $rc -eq 0 ] && echo "  [OK] $what restored" || echo "  [FAIL] $what could not be restored (exit $rc)"
  return $rc
}
# runshore-demo-ports-v1: DEMO WordPress reaches RunShore's MySQL on 127.0.0.1:13307 (was 3307). 3307 is a common
# port for a real MySQL on the same machine (the laptop's customer stand-in uses it), and a DEMO app must never
# talk to a customer database. The old 3307 port-forward is still stopped by stop (migration).
WP_PORT=8088; WP_DB_PORT=13307; WP_DB_PORT_OLD=3307
KEEPER="$REPO/platform/lib/keep_forwarding.sh"
# runshore-db-relay-v1: db_relay.sh takes kubectl port-forward arguments; on a k3s node it relays with
# socat to the cluster IP (kubectl 1.37 port-forward drops after a bad connection), else runs kubectl.
RELAY="$REPO/platform/lib/db_relay.sh"
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"

x() { echo "+ $*"; "$@"; }
listener() { lsof -nP -iTCP:"$1" -sTCP:LISTEN -t 2>/dev/null | head -1; }
# port_open: something answers on 127.0.0.1:<port>, even a process lsof cannot see (another user's, e.g. mysqld).
port_open() { if command -v nc >/dev/null 2>&1; then nc -z -w 2 127.0.0.1 "$1" >/dev/null 2>&1; else (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; fi; }
cmdof() { ps -o command= -p "$1" 2>/dev/null; }
detach() {   # log command... : own session, no link to this Terminal
  local log="$1"; shift
  python3 -c 'import subprocess,sys; p=subprocess.Popen(sys.argv[2:], stdin=subprocess.DEVNULL, stdout=open(sys.argv[1],"ab"), stderr=subprocess.STDOUT, close_fds=True, start_new_session=True); print(p.pid)' "$log" "$@"
}
http_code() { curl -s -o /dev/null -m 5 -w '%{http_code}' "$1" 2>/dev/null || echo 000; }
# dbplat-fail-reason: why a start failed -- the error lines first (a stack trace hides them),
# then the last lines of the log; passwords in connection strings are masked.
fail_reason() {
  local log="$1" n="${2:-8}" e
  e="$(grep -E 'Error:|codeName|errmsg|ECONNREFUSED|EADDRINUSE|Exception' "$log" 2>/dev/null | awk '!seen[$0]++' | tail -3)"
  [ -n "$e" ] && { echo "    reason:"; printf '%s\n' "$e" | sed -E 's#(mongodb(\+srv)?://[^:/@]+:)[^@]+@#\1****@#g; s/^[[:space:]]*/      /'; }
  echo "    last lines of ${log/#$HOME/~}:"
  tail -"$n" "$log" 2>/dev/null | sed -E 's#(mongodb(\+srv)?://[^:/@]+:)[^@]+@#\1****@#g; s/^/      /'
}

# ---------------------------------------------------------------- WordPress
wp_dir() {
  local d="${WP_DIR:-$APPS/wordpress/application}"
  [ -z "$d" ] && [ -f "$ST/wordpress.dir" ] && [ -f "$(cat "$ST/wordpress.dir")/wp-load.php" ] && d="$(cat "$ST/wordpress.dir")"
  [ -z "$d" ] && [ -f "$APPS/wordpress/wp-load.php" ] && d="$APPS/wordpress"
  if [ -z "$d" ]; then
    local p; p="$(listener $WP_PORT)"
    if [ -n "$p" ] && cmdof "$p" | grep -q 'php'; then
      d="$(cmdof "$p" | sed -nE 's/.* -t[ ]*([^ ]+).*/\1/p')"
      [ -z "$d" ] && d="$(lsof -a -p "$p" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
    fi
  fi
  if [ -n "$d" ] && [ -f "$d/wp-load.php" ]; then echo "$d" > "$ST/wordpress.dir"; echo "$d"; fi
}
wp_db_host() { sed -nE "s/.*define\( *['\"]DB_HOST['\"] *, *['\"]([^'\"]+)['\"].*/\1/p" "$1/wp-config.php" 2>/dev/null | head -1; }
mysql_svc() {   # prints "namespace service" of the MySQL HAProxy service
  kubectl --context "$CTX" get svc -A --no-headers --request-timeout=10s 2>/dev/null |
    awk '$2=="pxc-db-haproxy"{print $1, $2; exit}'
}

# The WordPress workload (wordpress/workload.sh start|stop|status|clean) runs as its own php process;
# its PID is kept in $ST/wordpress-workload.pid. These helpers only ever act on a PID from that file
# whose command line really is wordpress/workload.php; stopping goes through workload.sh (graceful).
WP_WL="$APPS/wordpress/workload.sh"
wp_workload_pid() {
  local w; w="$(cat "$ST/wordpress-workload.pid" 2>/dev/null)"
  [ -n "$w" ] && kill -0 "$w" 2>/dev/null && cmdof "$w" | grep -q 'wordpress/workload.php' && echo "$w"
}
wp_workload_stop() {
  if [ -z "$(wp_workload_pid)" ]; then echo "  workload: not running"; return 0; fi
  echo "+ bash $WP_WL stop"
  bash "$WP_WL" stop 2>&1 | grep -vE '^(Report:|\[OK\] copied to clipboard|== RunShore)'
}

wp_status() {
  echo "== WordPress =="
  local d; d="$(wp_dir)"
  echo "  folder:      ${d:-NOT FOUND (start it once by hand, or run with WP_DIR=/path/to/wordpress)}"
  [ -n "$d" ] && echo "  database:    DB_HOST $(wp_db_host "$d" || true) (from wp-config.php; name and password not shown)"
  local s; s="$(mysql_svc)"
  if [ -n "$s" ]; then echo "  MySQL:       deployed (namespace ${s% *}, service ${s#* })"; else echo "  MySQL:       NOT deployed -- DEPLOY MySQL in the UI first"; fi
  local f; f="$(listener $WP_DB_PORT)"
  if [ -n "$f" ]; then echo "  port-forward 127.0.0.1:$WP_DB_PORT: open (PID $f: $(cmdof "$f" | cut -c1-80))"; else echo "  port-forward 127.0.0.1:$WP_DB_PORT: not open"; fi
  local p; p="$(listener $WP_PORT)"
  if [ -n "$p" ]; then echo "  PHP server   127.0.0.1:$WP_PORT: running (PID $p)"; else echo "  PHP server   127.0.0.1:$WP_PORT: not running"; fi
  [ -n "$p" ] && echo "  http://127.0.0.1:$WP_PORT/ answers HTTP $(http_code "http://127.0.0.1:$WP_PORT/")   (admin: http://127.0.0.1:$WP_PORT/wp-admin/)"
  local w; w="$(wp_workload_pid)"
  if [ -n "$w" ]; then echo "  workload: running (PID $w)"; else echo "  workload: not running"; fi
}

wp_db_ready() {   # dbplat-start-ensure: prints nothing; true when WordPress counts at least one user
  local n; n="$(cd "$1" && php -r 'define("SHORTINIT", true); require "wp-load.php"; global $wpdb; $wpdb->suppress_errors(true); echo "RS_USERS=" . (int) $wpdb->get_var("SELECT COUNT(*) FROM {$wpdb->users}");' 2>/dev/null | grep -o 'RS_USERS=[0-9]*' | tail -1)"
  [ -n "${n#RS_USERS=}" ] && [ "${n#RS_USERS=}" -gt 0 ] 2>/dev/null
}
wp_start() {
  echo "== WordPress: start =="
  local d; d="$(wp_dir)"
  [ -n "$d" ] || { echo "  [STOP] WordPress folder not found. Run again with: WP_DIR=/path/to/wordpress bash $0 start wordpress"; return 1; }
  echo "  folder: $d"
  local h; h="$(wp_db_host "$d")"; echo "  wp-config.php DB_HOST: $h"
  case "$h" in
    *":$WP_DB_PORT") ;;
    "") ;;   # no wp-config.php yet: the database check below runs the setup, which creates it
    *) if [ "${RUNSHORE_APPS_REPAIRING:-}" != 1 ]; then   # runshore-demo-ports-v1: e.g. the old 3307
         repair WordPress "wp-config.php uses $h, not 127.0.0.1:$WP_DB_PORT" bash "$APPS/wordpress/setup/setup-wordpress.sh"; return $?
       fi
       echo "  [WARN] DB_HOST is not 127.0.0.1:$WP_DB_PORT";;
  esac
  local s; s="$(mysql_svc)"
  [ -n "$s" ] || { echo "  [STOP] MySQL is not deployed (no pxc-db-haproxy service). DEPLOY MySQL in the UI, then run this again."; return 1; }
  local f; f="$(listener $WP_DB_PORT)"
  # A DEMO app must only ever use RunShore's own port-forward: anything else on the port is left alone.
  if [ -n "$f" ] && ! cmdof "$f" | grep -qE "(kubectl.*port-forward.*$WP_DB_PORT:3306|socat TCP-LISTEN:$WP_DB_PORT,)|keep_forwarding"; then
    echo "  [STOP] 127.0.0.1:$WP_DB_PORT is held by PID $f ($(cmdof "$f" | cut -c1-60)), not RunShore's port-forward. Free the port, then Start again."; return 1
  elif [ -z "$f" ] && port_open $WP_DB_PORT; then
    echo "  [STOP] 127.0.0.1:$WP_DB_PORT is in use by another program (not RunShore's port-forward). Free the port, then Start again."; return 1
  fi
  if [ -n "$f" ]; then echo "  [OK] port-forward 127.0.0.1:$WP_DB_PORT already open (PID $f)"
  else
    echo "+ keep_forwarding.sh db_relay.sh --context $CTX port-forward -n ${s% *} svc/${s#* } $WP_DB_PORT:3306 --address 127.0.0.1   (detached)"
    detach "$ST/wordpress-db-forward.log" bash "$KEEPER" bash "$RELAY" --context "$CTX" port-forward -n "${s% *}" "svc/${s#* }" "$WP_DB_PORT:3306" --address 127.0.0.1 > "$ST/wordpress-db-forward.pid"
    for _ in $(seq 1 30); do [ -n "$(listener $WP_DB_PORT)" ] && break; sleep 0.5; done
    f="$(listener $WP_DB_PORT)"
    [ -n "$f" ] && echo "  [OK] port-forward open (keeper PID $(cat "$ST/wordpress-db-forward.pid"))" || { echo "  [FAIL] port-forward did not open; last log lines:"; fail_reason "$ST/wordpress-db-forward.log" 5; return 1; }
  fi
  if [ "${RUNSHORE_APPS_REPAIRING:-}" != 1 ]; then   # dbplat-start-ensure
    echo "+ check: WordPress can read its own tables (php, wp-load SHORTINIT)"
    if wp_db_ready "$d"; then echo "  [OK] WordPress database ready"
    else repair WordPress "its database, user or tables are missing" bash "$APPS/wordpress/setup/setup-wordpress.sh"; return $?; fi
  fi
  local p; p="$(listener $WP_PORT)"
  if [ -n "$p" ]; then echo "  [OK] PHP server already running on $WP_PORT (PID $p)"
  else
    echo "+ php -S 127.0.0.1:$WP_PORT -t $d   (detached, log $ST/wordpress-php.log)"
    ( cd "$d" && detach "$ST/wordpress-php.log" php -S "127.0.0.1:$WP_PORT" -t "$d" ) > "$ST/wordpress-php.pid"
    for _ in $(seq 1 20); do [ -n "$(listener $WP_PORT)" ] && break; sleep 0.3; done
  fi
  local c; c="$(http_code "http://127.0.0.1:$WP_PORT/")"
  case "$c" in 2*|3*) echo "  [OK] WordPress answers HTTP $c: http://127.0.0.1:$WP_PORT/";;
    *) echo "  [FAIL] WordPress answers HTTP $c; last PHP log lines:"; fail_reason "$ST/wordpress-php.log" 5; return 1;; esac
}

wp_stop() {
  echo "== WordPress: stop =="
  wp_workload_stop
  local p; p="$(listener $WP_PORT)"
  if [ -n "$p" ] && cmdof "$p" | grep -qE "php .*-S .*:$WP_PORT"; then x kill "$p"
  elif [ -n "$p" ]; then echo "  PHP server on $WP_PORT: PID $p is not the WordPress PHP server -- left alone"
  else echo "  PHP server on $WP_PORT: not running"; fi
  local k; k="$(cat "$ST/wordpress-db-forward.pid" 2>/dev/null)"
  if [ -n "$k" ] && cmdof "$k" | grep -q keep_forwarding; then x kill "$k"; fi   # the keeper also stops its kubectl
  sleep 1
  local f; f="$(listener $WP_DB_PORT)"
  if [ -n "$f" ] && cmdof "$f" | grep -qE "(kubectl.*port-forward.*$WP_DB_PORT:3306|socat TCP-LISTEN:$WP_DB_PORT,)"; then x kill "$f"; elif [ -n "$f" ]; then echo "  port $WP_DB_PORT held by PID $f (not this app's port-forward) -- left alone"; fi
  # runshore-demo-ports-v1 migration: an older RunShore's WordPress port-forward on 3307 (only if it really is one)
  local o; o="$(listener $WP_DB_PORT_OLD)"
  if [ -n "$o" ] && cmdof "$o" | grep -qE "kubectl.*port-forward.*pxc-db-haproxy.*$WP_DB_PORT_OLD:3306"; then x kill "$o"; fi
  rm -f "$ST/wordpress-db-forward.pid" "$ST/wordpress-php.pid"
  sleep 1
  echo "  [OK] stopped: 127.0.0.1:$WP_PORT $( [ -z "$(listener $WP_PORT)" ] && echo free || echo 'still in use')," \
       "127.0.0.1:$WP_DB_PORT $( [ -z "$(listener $WP_DB_PORT)" ] && echo free || echo 'still in use')"
}

# ---------------------------------------------------------------- IDURAR
# Database: the RunShore MongoDB (namespace mongodb), its own database "idurar" and user "idurar"
# (readWrite on idurar only). The Mac reaches it through 127.0.0.1:27018, a port-forward to the
# CURRENT PRIMARY pod: a keeper loop finds the primary, forwards to it, checks every 20 s that it is
# still the primary (after a failover it is not) and moves the forward when it changes.
# The password is made once, kept only in backend/.env (mode 600), and never printed.
MNS="${MONGODB_NAMESPACE:-mongodb}"; MSECRET="${MONGODB_SECRET:-mongodb-psmdb-db-secrets}"
ID_DB_PORT=27018; ID_API=8888; ID_WEB=3000
idurar_dir() { for d in "$APPS/idurar/application" "$APPS/idurar-erp-crm-master" "$DEMOS/idurar-extracted/idurar-erp-crm-master" "$DEMOS/idurar-erp-crm-master"; do [ -f "$d/backend/package.json" ] && { echo "$d"; return; }; done; }
idurar_dbline() { grep -E '^[[:space:]]*DATABASE[[:space:]]*=' "$1/backend/.env" 2>/dev/null | tail -1; }
idurar_missing() {
  local d="$1" m=""
  [ -d "$d/backend/node_modules" ] || m="$m; backend packages not installed"
  [ -d "$d/frontend/node_modules" ] || m="$m; frontend packages not installed"
  idurar_dbline "$d" | grep -q "127.0.0.1:$ID_DB_PORT" || m="$m; backend/.env has no RunShore DATABASE line"
  echo "${m#; }"
}
k() { kubectl --context "$CTX" "$@"; }
mongo_primary() {   # the pod that answers isWritablePrimary (db.hello() needs no login)
  local p
  for p in $(k get pods -n "$MNS" -l app.kubernetes.io/component=mongod -o jsonpath='{.items[*].metadata.name}' 2>/dev/null); do
    [ "$(k exec -n "$MNS" "$p" -c mongod -- mongosh --quiet --eval 'db.hello().isWritablePrimary' 2>/dev/null | tail -1)" = "true" ] && { echo "$p"; return 0; }
  done
  return 1
}
mongo_state() { k get psmdb -n "$MNS" -o jsonpath='{.items[0].status.state}' 2>/dev/null; }

idurar_forward_loop() {   # internal: runs detached (bash runshore_apps.sh _forward idurar)
  trap 'kill $child 2>/dev/null; exit 0' TERM INT
  while :; do
    local p; p="$(mongo_primary)"
    if [ -z "$p" ]; then echo "$(date '+%H:%M:%S') no primary found -- retrying in 5 s"; sleep 5; continue; fi
    echo "$(date '+%H:%M:%S') forwarding 127.0.0.1:$ID_DB_PORT -> $MNS/$p:27017 (primary)"
    bash "$RELAY" --context "$CTX" port-forward -n "$MNS" "pod/$p" "$ID_DB_PORT:27017" --address 127.0.0.1 & child=$!   # the relay (or kubectl); kill stops it
    while sleep 20; do
      kill -0 "$child" 2>/dev/null || break
      [ "$(k exec -n "$MNS" "$p" -c mongod -- mongosh --quiet --eval 'db.hello().isWritablePrimary' 2>/dev/null | tail -1)" = "true" ] && continue
      echo "$(date '+%H:%M:%S') $p is no longer the primary -- moving the forward"; kill "$child" 2>/dev/null; break
    done
    wait "$child" 2>/dev/null; sleep 3
  done
}

idurar_forward_start() {
  local f; f="$(listener $ID_DB_PORT)"
  if [ -n "$f" ]; then echo "  [OK] database port-forward 127.0.0.1:$ID_DB_PORT already open (PID $f)"; return 0; fi
  echo "+ start the database port-forward keeper (127.0.0.1:$ID_DB_PORT -> MongoDB primary), detached, log $ST/idurar-db-forward.log"
  detach "$ST/idurar-db-forward.log" bash "$SELF" _forward idurar > "$ST/idurar-db-forward.pid"
  for _ in $(seq 1 60); do [ -n "$(listener $ID_DB_PORT)" ] && break; sleep 0.5; done
  if [ -n "$(listener $ID_DB_PORT)" ]; then echo "  [OK] database port-forward open ($(tail -1 "$ST/idurar-db-forward.log"))"
  else echo "  [FAIL] the port-forward did not open; last log lines:"; fail_reason "$ST/idurar-db-forward.log" 5; return 1; fi
}

idurar_db_check() {   # connect with IDURAR's own settings and driver; prints the number of admins
  ( cd "$1/backend" && node -e '
    require("dotenv").config({ path: ".env" });
    require("mongoose").connect(process.env.DATABASE, { serverSelectionTimeoutMS: 15000 })
      .then(async (m) => { console.log(await m.connection.db.collection("admins").countDocuments()); process.exit(0); })
      .catch((e) => { console.error("connect failed: " + e.message.replace(/\/\/[^@]*@/, "//****@")); process.exit(1); });' )
}

idurar_setup() {
  echo "== IDURAR: one-time setup =="
  local d; d="$(idurar_dir)"; [ -n "$d" ] || { echo "  [STOP] IDURAR folder not found in $APPS"; return 1; }
  echo "  folder: $d"
  echo; echo "[1/7] RunShore MongoDB ready?"
  local st; st="$(mongo_state)"; echo "+ kubectl get psmdb -n $MNS -> state: ${st:-none}"
  [ "$st" = "ready" ] || { echo "  [STOP] MongoDB is not ready (state '${st:-not deployed}'). DEPLOY MongoDB and wait for 'ready', then run this again."; return 1; }
  local p; p="$(mongo_primary)"; echo "  primary: ${p:-none}"; [ -n "$p" ] || { echo "  [STOP] no primary found"; return 1; }

  echo; echo "[2/7] What will change"
  echo "  - MongoDB: database 'idurar', user 'idurar' (readWrite on idurar only); nothing else in MongoDB is touched"
  echo "  - $d/backend/.env: a DATABASE line to 127.0.0.1:$ID_DB_PORT (backup first; mode 600; the password is never shown)"
  echo "  - npm install in backend/ and frontend/ (packages from the internet, a few minutes)"
  echo "  - IDURAR's own setup (npm run setup: the demo admin, settings, tax, payment mode) -- only if not done before"
  ask "Go ahead?" || { echo "  Not done -- nothing changed."; return 0; }

  echo; echo "[3/7] Database user"
  local pw; pw="$(idurar_dbline "$d" | sed -nE "s#.*mongodb://idurar:([^@]+)@127\.0\.0\.1:$ID_DB_PORT/.*#\1#p")"
  if [ -n "$pw" ]; then echo "  reusing the password already in backend/.env"
  else pw="$(python3 -c 'import secrets,string; print("".join(secrets.choice(string.ascii_letters+string.digits) for _ in range(32)))')"; echo "  new 32-character password made (kept only in backend/.env)"; fi
  echo "+ kubectl exec -i -n $MNS $p -c mongod -- mongosh   (script on stdin; admin login from secret $MSECRET; values not shown)"
  local mongo_log="$ST/idurar-mongo-user-setup.log"
  local mongo_rc
  echo "  Full diagnostic output: $mongo_log"
  echo "+ kubectl exec mongosh (credentials supplied through stdin; not printed)"

  if { U_B64="$(k get secret -n "$MNS" "$MSECRET" -o jsonpath='{.data.MONGODB_USER_ADMIN_USER}')" \
        P_B64="$(k get secret -n "$MNS" "$MSECRET" -o jsonpath='{.data.MONGODB_USER_ADMIN_PASSWORD}')" PW="$pw" \
        python3 -c 'import base64,json,os; d=lambda k: base64.b64decode(os.environ[k]).decode(); u=d("U_B64"); p=d("P_B64"); assert u and p, "MongoDB administrator credentials missing from Kubernetes Secret"; print("const U=%s, P=%s, PW=%s;" % (json.dumps(u), json.dumps(p), json.dumps(os.environ["PW"])))'
      cat <<'JS'
const auth = db.getSiblingDB("admin").auth(U, P);
if (!auth || auth.ok !== 1) { print("ERROR admin authentication failed"); quit(1); }
const d = db.getSiblingDB("idurar");
if (d.getUser("idurar")) {
  d.updateUser("idurar", { pwd: PW, roles: [{ role: "readWrite", db: "idurar" }] });
} else {
  d.createUser({ user: "idurar", pwd: PW, roles: [{ role: "readWrite", db: "idurar" }] });
}
if (!d.getUser("idurar")) { print("ERROR user verification failed"); quit(1); }
print("RESULT user idurar ready");
JS
    } | k exec -i -n "$MNS" "$p" -c mongod -- mongosh --quiet mongodb://localhost:27017/admin > "$mongo_log" 2>&1; then
    mongo_rc=0
  else
    mongo_rc=$?
  fi

  if [ "$mongo_rc" -ne 0 ]; then
    echo "  [STOP] MongoDB command exited with status $mongo_rc."
    sed -E 's#(mongodb://[^:/]+:)[^@]+@#\1****@#g' "$mongo_log"
    echo "  backend/.env has not been changed."
    return 1
  fi

  if ! grep -q 'RESULT user idurar ready' "$mongo_log"; then
    echo "  [STOP] MongoDB did not confirm user creation."
    sed -E 's#(mongodb://[^:/]+:)[^@]+@#\1****@#g' "$mongo_log"
    echo "  backend/.env has not been changed."
    return 1
  fi

  echo "  [OK] MongoDB user created/verified."
  echo; echo "[4/7] backend/.env"
  local bk="$HOME/Downloads/runshore_backups/idurar_env_$(date +%Y%m%d_%H%M%S)"; x mkdir -p "$bk"; if [ -f "$d/backend/.env" ]; then x cp -p "$d/backend/.env" "$bk/backend.env"; else echo "  backend/.env missing (fresh clone): creating it, mode 600   # runshore-idurar-env"; ( umask 077; : > "$d/backend/.env" ); fi
  # Keep the RunShore JWT signing key on reruns; generate one on first setup.
  # JWT_SECRET signs IDURAR login tokens. The key value is never printed.
  local jwt=""
  if grep -q "^JWT_SECRET=" "$d/backend/.env"; then
    jwt="$(sed -nE 's/^JWT_SECRET=["\x27]?([^"\x27]*)["\x27]?$/\1/p' "$d/backend/.env" | head -1)"
  fi
  if [ -z "$jwt" ]; then
    jwt="$(python3 -c 'import secrets; print(secrets.token_urlsafe(48))')"
    echo "  new random JWT signing key generated (value hidden)"
  else
    echo "  existing JWT signing key preserved"
  fi
  local line="DATABASE=\"mongodb://idurar:${pw}@127.0.0.1:${ID_DB_PORT}/idurar?authSource=idurar&directConnection=true\""
  python3 - "$d/backend/.env" "$line" "$jwt" <<'PY2'
import re, sys
p, line, jwt = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(p).read().splitlines()
out, db_done, jwt_done = [], False, False
for item in lines:
    if re.match(r"\s*DATABASE\s*=", item): continue
    if re.match(r"\s*JWT_SECRET\s*=", item):
        if not jwt_done: out.append("JWT_SECRET=" + jwt); jwt_done = True
        continue
    out.append(item)
    if not db_done and re.match(r"\s*#\s*DATABASE\s*=", item): out.append(line); db_done = True
if not db_done: out.insert(0, line)
if not jwt_done: out.append("JWT_SECRET=" + jwt)
open(p, "w").write("\n".join(out) + "\n")
PY2
  # Protect the MongoDB password and JWT signing key in backend/.env.
  chmod 600 "$d/backend/.env"
  echo "  [OK] DATABASE configured; JWT key protected; .env permissions set to 600 (backup: $bk/backend.env)"

  echo; echo "[5/7] Packages (npm install; full log in $ST/)"
  local part
  for part in backend frontend; do
    echo "+ (cd $part && npm install --no-audit --no-fund)   (repairs existing packages as well as installing missing ones)"
    if ( cd "$d/$part" && npm install --no-audit --no-fund > "$ST/idurar-npm-$part.log" 2>&1 ); then
      echo "  [OK] $part npm install completed"
    else
      echo "  [WARN] npm install failed in $part; last lines:"; tail -8 "$ST/idurar-npm-$part.log" | sed 's/^/    /'
      echo "+ (cd $part && npm install --no-audit --no-fund --ignore-scripts)"
      ( cd "$d/$part" && npm install --no-audit --no-fund --ignore-scripts >> "$ST/idurar-npm-$part.log" 2>&1 ) \
        && echo "  [OK] $part installed without install scripts (optional package install scripts were skipped)" \
        || { echo "  [STOP] npm install failed in $part -- see $ST/idurar-npm-$part.log"; return 1; }
    fi
  done
  echo "+ verify backend dependencies: node -e require dotenv and mongoose"
  ( cd "$d/backend" && node -e 'require("dotenv"); require("mongoose");' ) || {
    echo "  [STOP] backend dependencies are still invalid; see $ST/idurar-npm-backend.log"
    return 1
  }
  echo "+ verify frontend dependencies: node -e require vite, react and react-dom"
  ( cd "$d/frontend" && node -e 'require("vite"); require("react"); require("react-dom");' ) || {
    echo "  [STOP] frontend dependencies are still invalid; see $ST/idurar-npm-frontend.log"
    return 1
  }
  echo "  [PASS] backend and frontend dependencies load successfully"

  echo; echo "[6/7] Connect from this Mac, then IDURAR's own setup"
  idurar_forward_start || return 1
  local n
  if ! n="$(idurar_db_check "$d" 2>&1)"; then
    echo "  [STOP] IDURAR database connection check failed:"
    printf '%s\\n' "$n" | tail -8 | sed 's/^/    /'
    return 1
  fi
  echo "  admins in database idurar: $n"
  case "$n" in
    0)
      echo "+ (cd backend && npm run setup)   (log: $ST/idurar-setup.log)"
      if ( cd "$d/backend" && npm run setup > "$ST/idurar-setup.log" 2>&1 ); then
        tail -8 "$ST/idurar-setup.log" | sed 's/^/    /'
      else
        echo "  [STOP] IDURAR's database setup failed; it will not be reported as started."
        echo "  Review: $ST/idurar-setup.log"
        tail -12 "$ST/idurar-setup.log" | sed 's/^/    /'
        return 1
      fi
      ;;
    [1-9]*) echo "  [OK] setup was done before -- not run again";;
    *) echo "  [STOP] database check returned an invalid admin count: $n"; return 1;;
  esac

  echo; echo "[7/7] Start"
  idurar_start
}

# The IDURAR workload (idurar/workload.sh start|stop|status|clean) runs as its own node process;
# its PID is kept in $ST/idurar-workload.pid. These helpers only ever act on a PID from that file
# whose command line really is idurar/workload.js; stopping goes through workload.sh (graceful).
ID_WL="$APPS/idurar/workload.sh"
idurar_workload_pid() {
  local w; w="$(cat "$ST/idurar-workload.pid" 2>/dev/null)"
  [ -n "$w" ] && kill -0 "$w" 2>/dev/null && cmdof "$w" | grep -q 'idurar/workload.js' && echo "$w"
}
idurar_workload_stop() {
  if [ -z "$(idurar_workload_pid)" ]; then echo "  workload: not running"; return 0; fi
  echo "+ bash $ID_WL stop"
  bash "$ID_WL" stop 2>&1 | grep -vE '^(Report:|\[OK\] copied to clipboard|== RunShore)'
}

idurar_status() {
  echo "== IDURAR =="
  local d; d="$(idurar_dir)"; echo "  folder:  ${d:-NOT FOUND in $APPS}"
  [ -n "$d" ] || return 0
  local m; m="$(idurar_missing "$d")"
  if [ -n "$m" ]; then echo "  [NOT SET UP] $m -- run: bash $SELF setup idurar"; fi
  echo "  MongoDB:  state $(mongo_state || true)"
  local f b w; f="$(listener $ID_DB_PORT)"; b="$(listener $ID_API)"; w="$(listener $ID_WEB)"
  if [ -n "$f" ]; then echo "  database port-forward 127.0.0.1:$ID_DB_PORT: open ($(tail -1 "$ST/idurar-db-forward.log" 2>/dev/null))"; else echo "  database port-forward 127.0.0.1:$ID_DB_PORT: not open"; fi
  if [ -n "$b" ]; then echo "  backend  :$ID_API running (PID $b), answers HTTP $(http_code "http://localhost:$ID_API/api/")"; else echo "  backend  :$ID_API not running"; fi
  if [ -n "$w" ]; then echo "  frontend :$ID_WEB running (PID $w), answers HTTP $(http_code "http://localhost:$ID_WEB/")   open http://localhost:$ID_WEB/"; else echo "  frontend :$ID_WEB not running"; fi
  local wl; wl="$(idurar_workload_pid)"
  if [ -n "$wl" ]; then echo "  workload: running (PID $wl)"; else echo "  workload: not running"; fi
}

# dbplat-live-refresh: IDURAR's page reloads by itself when its data changes (no manual refresh).
# Source idurar/setup/runshore-live-refresh.js -> frontend/public/, plus one <script> tag in
# frontend/index.html. Idempotent: copies only when different, adds the tag only when missing.
idurar_live_refresh() {
  local d="$1" src="$APPS/idurar/setup/runshore-live-refresh.js"
  [ -f "$src" ] || { echo "  [WARN] live refresh not installed: $src is missing"; return 0; }
  cmp -s "$src" "$d/frontend/public/runshore-live-refresh.js" || x cp "$src" "$d/frontend/public/runshore-live-refresh.js"
  if ! grep -q 'runshore-live-refresh.js' "$d/frontend/index.html"; then
    echo "+ add <script src=\"/runshore-live-refresh.js\"> to frontend/index.html"
    python3 -c 'import sys; p = sys.argv[1]; s = open(p).read(); i = s.rfind("</body>"); open(p, "w").write(s[:i] + "<script src=\"/runshore-live-refresh.js\"></script> <!-- dbplat-live-refresh -->\n  " + s[i:])' "$d/frontend/index.html"
  fi
  echo "  [OK] live refresh on (the page updates by itself every 5 s)"
}

idurar_start() {
  echo "== IDURAR: start =="
  local d; d="$(idurar_dir)"; local m; m="$(idurar_missing "${d:-/none}")"
  [ -z "$m" ] || { repair IDURAR "not set up (${m})" idurar_setup || return 1; d="$(idurar_dir)"; }   # dbplat-start-ensure
  [ "$(mongo_state)" = "ready" ] || { echo "  [STOP] MongoDB is not ready (state '$(mongo_state)'). DEPLOY it and wait for 'ready'."; return 1; }
  idurar_forward_start || return 1
  if [ "${RUNSHORE_APPS_REPAIRING:-}" != 1 ]; then   # dbplat-start-ensure
    echo "+ check: IDURAR logs in to its database and its admin exists (node, IDURAR's own settings)"
    local na; na="$(idurar_db_check "$d" 2>/dev/null | tail -1)"
    case "$na" in
      [1-9]*) echo "  [OK] IDURAR database ready (admins: $na)";;
      *) repair IDURAR "its database user or data is missing" idurar_setup || return 1;;
    esac
  fi
  if [ -n "$(listener $ID_API)" ]; then echo "  [OK] backend already running on $ID_API"
  else
    echo "+ (cd backend && node src/server.js)   (detached, log $ST/idurar-backend.log)"
    ( cd "$d/backend" && detach "$ST/idurar-backend.log" node src/server.js ) > "$ST/idurar-backend.pid"
    for _ in $(seq 1 40); do [ -n "$(listener $ID_API)" ] && break; sleep 0.5; done
    [ -n "$(listener $ID_API)" ] && echo "  [OK] backend on $ID_API" || { echo "  [FAIL] backend did not start:"; fail_reason "$ST/idurar-backend.log" 8; return 1; }
  fi
  idurar_live_refresh "$d"
  if [ -n "$(listener $ID_WEB)" ]; then echo "  [OK] frontend already running on $ID_WEB"
  else
    echo "+ (cd frontend && npm run dev)   (detached, log $ST/idurar-frontend.log)"
    ( cd "$d/frontend" && detach "$ST/idurar-frontend.log" npm run dev ) > "$ST/idurar-frontend.pid"
    for _ in $(seq 1 60); do [ -n "$(listener $ID_WEB)" ] && break; sleep 0.5; done
    [ -n "$(listener $ID_WEB)" ] && echo "  [OK] frontend on $ID_WEB" || { echo "  [FAIL] frontend did not start:"; fail_reason "$ST/idurar-frontend.log" 8; return 1; }
  fi
  echo "  [OK] IDURAR: open http://localhost:$ID_WEB/"
  echo "       first login (IDURAR's own demo account from its setup): admin@demo.com / admin123 -- change it in Settings"
}

idurar_stop() {
  echo "== IDURAR: stop =="
  idurar_workload_stop
  local d; d="$(idurar_dir)"
  local b w; b="$(listener $ID_API)"; w="$(listener $ID_WEB)"
  if [ -n "$b" ] && cmdof "$b" | grep -q 'src/server.js'; then x kill "$b"; elif [ -n "$b" ]; then echo "  port $ID_API held by PID $b (not IDURAR) -- left alone"; fi
  # the frontend: npm run dev starts node .../vite; stop the whole group started for it
  local fp; fp="$(cat "$ST/idurar-frontend.pid" 2>/dev/null)"
  if [ -n "$fp" ] && ps -p "$fp" >/dev/null 2>&1; then x kill -TERM -- "-$fp" 2>/dev/null || x kill "$fp"; fi
  w="$(listener $ID_WEB)"; if [ -n "$w" ] && cmdof "$w" | grep -q 'vite'; then x kill "$w"; elif [ -n "$w" ]; then echo "  port $ID_WEB held by PID $w (not IDURAR) -- left alone"; fi
  local kp; kp="$(cat "$ST/idurar-db-forward.pid" 2>/dev/null)"
  if [ -n "$kp" ] && cmdof "$kp" | grep -q '_forward idurar'; then x kill "$kp"; fi
  sleep 1
  local f; f="$(listener $ID_DB_PORT)"
  if [ -n "$f" ] && cmdof "$f" | grep -qE "(kubectl.*port-forward.*$ID_DB_PORT:27017|socat TCP-LISTEN:$ID_DB_PORT,)"; then x kill "$f"; fi
  rm -f "$ST"/idurar-*.pid; sleep 1
  echo "  [OK] stopped: :$ID_API $( [ -z "$(listener $ID_API)" ] && echo free || echo 'in use'), :$ID_WEB $( [ -z "$(listener $ID_WEB)" ] && echo free || echo 'in use'), :$ID_DB_PORT $( [ -z "$(listener $ID_DB_PORT)" ] && echo free || echo 'in use')"
}

# ---------------------------------------------------------------- Django (PostgreSQL)
# django/setup/setup-django-postgres.sh (or the .py twin) does the work; start runs it. It only creates what is missing.
DJ_PORT=8001; DJ_DB_PORT=5433
# The Django workload (django/workload.sh start|stop|status|clean) runs as its own python process;
# its PID is kept in $ST/django-workload.pid. These helpers only ever act on a PID from that file
# whose command line really is "manage.py runshore_workload run"; stopping goes through workload.sh (graceful).
DJ_WL="$APPS/django/workload.sh"
django_workload_pid() {
  local w; w="$(cat "$ST/django-workload.pid" 2>/dev/null)"
  [ -n "$w" ] && kill -0 "$w" 2>/dev/null && cmdof "$w" | grep -q 'runshore_workload run' && echo "$w"
}
django_workload_stop() {
  if [ -z "$(django_workload_pid)" ]; then echo "  workload: not running"; return 0; fi
  echo "+ bash $DJ_WL stop"
  bash "$DJ_WL" stop 2>&1 | grep -vE '^(Report:|\[OK\] copied to clipboard|== RunShore)'
}
django_status() {
  echo "== Django =="
  echo "  folder:  $APPS/django/application"
  [ -f "$APPS/django/application/manage.py" ] || echo "  [NOT SET UP] run: bash $SELF start django"
  local f p; f="$(listener $DJ_DB_PORT)"; p="$(listener $DJ_PORT)"
  if [ -n "$f" ]; then echo "  database port-forward 127.0.0.1:$DJ_DB_PORT: open (PID $f)"; else echo "  database port-forward 127.0.0.1:$DJ_DB_PORT: not open"; fi
  if [ -n "$p" ]; then echo "  app :$DJ_PORT running (PID $p), answers HTTP $(http_code "http://127.0.0.1:$DJ_PORT/admin/login/")   open http://127.0.0.1:$DJ_PORT/admin/"; else echo "  app :$DJ_PORT not running"; fi
  local wl; wl="$(django_workload_pid)"
  if [ -n "$wl" ]; then echo "  workload: running (PID $wl)"; else echo "  workload: not running"; fi
}
django_start() { echo "== Django: start =="; echo "+ bash $APPS/django/setup/setup-django-postgres.sh"; bash "$APPS/django/setup/setup-django-postgres.sh"; }
django_stop() {
  echo "== Django: stop =="
  django_workload_stop
  local p; p="$(listener $DJ_PORT)"
  if [ -n "$p" ] && cmdof "$p" | grep -q 'manage.py runserver'; then x kill "$p"; elif [ -n "$p" ]; then echo "  port $DJ_PORT held by PID $p (not Django) -- left alone"; fi
  local k; k="$(cat "$ST/django-db-forward.pid" 2>/dev/null)"
  if [ -n "$k" ] && cmdof "$k" | grep -q keep_forwarding; then x kill "$k"; fi   # the keeper also stops its kubectl
  sleep 1
  local f; f="$(listener $DJ_DB_PORT)"
  if [ -n "$f" ] && cmdof "$f" | grep -qE "(kubectl.*port-forward.*$DJ_DB_PORT:5432|socat TCP-LISTEN:$DJ_DB_PORT,)"; then x kill "$f"; elif [ -n "$f" ]; then echo "  port $DJ_DB_PORT held by PID $f (not this app's port-forward) -- left alone"; fi
  rm -f "$ST"/django-*.pid; sleep 1
  echo "  [OK] stopped: :$DJ_PORT $( [ -z "$(listener $DJ_PORT)" ] && echo free || echo 'in use'), :$DJ_DB_PORT $( [ -z "$(listener $DJ_DB_PORT)" ] && echo free || echo 'in use')"
}

# ---------------------------------------------------------------- Sybase Java (SAP ASE)
# Spring Boot Customer Orders app (apps/sybase-java) on 127.0.0.1:8082, reading the
# RunShore SAP ASE database runshore_app as the restricted login runshore_app (SELECT only).
# ASE listens only on its pod IP, so a port-forward straight to platform-sybase cannot work:
# 127.0.0.1:15000 is forwarded to the relay deployment/runshore-app-ase-relay (namespace sybase),
# which passes the bytes on to svc/platform-sybase:5000. The forward runs under the keeper.
# Needs once: the relay (runshore_sybasejava_relay.sh), the login and Secret
# runshore-app-credentials (runshore_provision_sybasejava_login.sh) and the built JAR (mvn package).
# The password is read from the Secret into the app's environment only; it is never printed.
SJ_PORT=8082; SJ_DB_PORT=15000; SJ_NS="sybase"; SJ_RELAY="runshore-app-ase-relay"; SJ_SECRET="runshore-app-credentials"
SJ_JAR="$APPS/sybase-java/application/target/sybase-customer-orders-1.0.0.jar"
sj_relay_ready() { [ "$(k get deployment "$SJ_RELAY" -n "$SJ_NS" -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" = "1" ]; }
sj_secret_ok() { k get secret "$SJ_SECRET" -n "$SJ_NS" >/dev/null 2>&1; }
sj_is_app() { cmdof "$1" | grep -q 'sybase-customer-orders'; }
# The Customer Orders workload (added later) runs as its own process from the same JAR with the
# "workload" profile; its PID is kept in $ST/sybasejava-workload.pid. These helpers only ever act on
# a PID from that file whose command line really is that workload.
SJ_WL_PID="$ST/sybasejava-workload.pid"
sj_workload_pid() {
  local w; w="$(cat "$SJ_WL_PID" 2>/dev/null)"
  [ -n "$w" ] && kill -0 "$w" 2>/dev/null && cmdof "$w" | grep -q 'sybase-customer-orders' && cmdof "$w" | grep -q 'workload' && echo "$w"
}
sj_workload_stop() {   # graceful: TERM lets the current transaction finish; -9 only after 30 s
  local w; w="$(sj_workload_pid)"
  if [ -z "$w" ]; then
    [ -f "$SJ_WL_PID" ] && { rm -f "$SJ_WL_PID"; echo "  workload: not running (stale PID file removed)"; } || echo "  workload: not running"
    return 0
  fi
  x kill "$w"
  for _ in $(seq 1 60); do kill -0 "$w" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$w" 2>/dev/null; then echo "  workload did not stop within 30 s"; x kill -9 "$w"; fi
  rm -f "$SJ_WL_PID"; echo "  [OK] workload stopped"
}

sybasejava_status() {
  echo "== Sybase Java (Customer Orders) =="
  if [ -f "$SJ_JAR" ]; then echo "  JAR:     $(ls -lh "$SJ_JAR" | awk '{print $5}') ${SJ_JAR#$APPS/}"; else echo "  JAR:     NOT BUILT (cd $APPS/sybase-java/application && mvn -q -DskipTests package)"; fi
  if sj_relay_ready; then echo "  relay:   $SJ_RELAY ready"; else echo "  relay:   NOT READY -- run runshore_sybasejava_relay.sh"; fi
  if sj_secret_ok; then echo "  login:   runshore_app (password in Secret $SJ_SECRET, not shown)"; else echo "  login:   Secret $SJ_SECRET MISSING -- run runshore_provision_sybasejava_login.sh"; fi
  local f p; f="$(listener $SJ_DB_PORT)"; p="$(listener $SJ_PORT)"
  if [ -n "$f" ]; then echo "  database port-forward 127.0.0.1:$SJ_DB_PORT: open (PID $f: $(cmdof "$f" | cut -c1-80))"; else echo "  database port-forward 127.0.0.1:$SJ_DB_PORT: not open"; fi
  if [ -n "$p" ]; then
    echo "  app :$SJ_PORT running (PID $p)"
    echo "    /api/health answers HTTP $(http_code "http://127.0.0.1:$SJ_PORT/api/health"): $(curl -s -m 5 "http://127.0.0.1:$SJ_PORT/api/health" 2>/dev/null | cut -c1-120)"
    echo "    /api/orders answers HTTP $(http_code "http://127.0.0.1:$SJ_PORT/api/orders"), $(curl -s -m 5 "http://127.0.0.1:$SJ_PORT/api/orders" 2>/dev/null | python3 -c 'import json,sys; print(len(json.load(sys.stdin)), "orders")' 2>/dev/null || echo 'not JSON')"
    echo "    open http://127.0.0.1:$SJ_PORT/"
  else echo "  app :$SJ_PORT not running"; fi
  local w; w="$(sj_workload_pid)"
  if [ -n "$w" ]; then echo "  workload: running (PID $w)"; else echo "  workload: not running"; fi
}

sybasejava_start() {
  echo "== Sybase Java: start =="
  # runshore-java25-v1: the app is built for Java 25 (pom java.version); stop early on an older Java.
  local jv; jv="$(java -version 2>&1 | sed -nE 's/.*version "([0-9]+)[^"]*".*/\1/p' | head -n 1)"
  if ! [[ "$jv" =~ ^[0-9]+$ ]] || [ "$jv" -lt 25 ]; then
    echo "  [STOP] Customer Orders needs Java 25 or newer; found: $(java -version 2>&1 | grep -m1 -i version || echo none)"
    echo "         Linux: sudo apt-get install -y openjdk-25-jdk-headless   then Start again"
    return 1
  fi
  echo "  [OK] Java $jv"
  local miss=""   # dbplat-start-ensure
  [ -f "$SJ_JAR" ] || miss="$miss, JAR not built"
  sj_relay_ready || miss="$miss, relay $SJ_RELAY not ready"
  sj_secret_ok || miss="$miss, login Secret $SJ_SECRET missing"
  if [ -n "$miss" ]; then repair "Customer Orders" "${miss#, }" bash "$APPS/sybase-java/deploy.sh"; return $?; fi
  echo "  [OK] JAR, relay and login Secret present"
  local f; f="$(listener $SJ_DB_PORT)"
  if [ -n "$f" ] && cmdof "$f" | grep -qE 'kubectl.*port-forward|socat TCP-LISTEN:'; then echo "  [OK] database port-forward 127.0.0.1:$SJ_DB_PORT already open (PID $f)"
  elif [ -n "$f" ]; then echo "  [STOP] port $SJ_DB_PORT is held by PID $f (not a kubectl port-forward) -- left alone"; return 1
  else
    echo "+ keep_forwarding.sh db_relay.sh --context $CTX port-forward -n $SJ_NS deployment/$SJ_RELAY $SJ_DB_PORT:5000 --address 127.0.0.1   (detached)"
    detach "$ST/sybasejava-db-forward.log" bash "$KEEPER" bash "$RELAY" --context "$CTX" port-forward -n "$SJ_NS" "deployment/$SJ_RELAY" "$SJ_DB_PORT:5000" --address 127.0.0.1 > "$ST/sybasejava-db-forward.pid"
    for _ in $(seq 1 30); do [ -n "$(listener $SJ_DB_PORT)" ] && break; sleep 0.5; done
    [ -n "$(listener $SJ_DB_PORT)" ] && echo "  [OK] port-forward open (keeper PID $(cat "$ST/sybasejava-db-forward.pid"))" || { echo "  [FAIL] port-forward did not open; last log lines:"; fail_reason "$ST/sybasejava-db-forward.log" 5; return 1; }
  fi
  local p fresh=0; p="$(listener $SJ_PORT)"
  if [ -n "$p" ] && sj_is_app "$p"; then echo "  [OK] app already running on $SJ_PORT (PID $p)"
  elif [ -n "$p" ]; then echo "  [STOP] port $SJ_PORT is held by PID $p (not the Customer Orders app) -- left alone"; return 1
  else
    echo "+ SYBASE_DB_USER=runshore_app SYBASE_DB_PASSWORD=<from Secret, not shown> java -jar ${SJ_JAR#$APPS/} --server.port=$SJ_PORT   (detached, log $ST/sybasejava-app.log)"
    ( export SYBASE_DB_USER=runshore_app
      SYBASE_DB_PASSWORD="$(k get secret "$SJ_SECRET" -n "$SJ_NS" -o jsonpath='{.data.password}' | base64 --decode)"; export SYBASE_DB_PASSWORD
      [ -n "$SYBASE_DB_PASSWORD" ] || { echo "  [FAIL] could not read the password from the Secret" >&2; exit 1; }
      cd "$APPS/sybase-java/application" && detach "$ST/sybasejava-app.log" java -jar "$SJ_JAR" --server.port="$SJ_PORT" \
        --spring.datasource.hikari.data-source-properties.APPLICATIONNAME=runshore-sybase-java ) > "$ST/sybasejava-app.pid" || return 1
    fresh=1
    for _ in $(seq 1 120); do [ "$(http_code "http://127.0.0.1:$SJ_PORT/api/health")" = 200 ] && break; sleep 0.5; done
  fi
  local c; c="$(http_code "http://127.0.0.1:$SJ_PORT/api/health")"
  if [ "$c" = 200 ]; then echo "  [OK] /api/health HTTP 200: $(curl -s -m 5 "http://127.0.0.1:$SJ_PORT/api/health" | cut -c1-120)"
    local hb; hb="$(curl -s -m 5 "http://127.0.0.1:$SJ_PORT/api/health")"
    printf '%s' "$hb" | grep -q '"database" *: *"connected"' || { echo "  [FAIL] /api/health does not report the database as connected"; return 1; }
    local hc; hc="$(http_code "http://127.0.0.1:$SJ_PORT/")"
    [ "$hc" = 200 ] && echo "  [OK] homepage http://127.0.0.1:$SJ_PORT/ answers HTTP 200" || { echo "  [FAIL] homepage answers HTTP $hc"; return 1; }
    if [ "$fresh" = 1 ] && [ "${RUNSHORE_NO_BROWSER:-0}" != 1 ] && command -v open >/dev/null; then
      x open "http://127.0.0.1:$SJ_PORT/"; echo "  [OK] STARTED: homepage opened in the browser"
    elif [ "$fresh" = 1 ]; then echo "  [OK] STARTED: open http://127.0.0.1:$SJ_PORT/ (browser not opened automatically)"
    else echo "  [OK] ALREADY RUNNING: browser not opened again -- http://127.0.0.1:$SJ_PORT/"; fi
  elif [ "$c" = 503 ]; then   # dbplat-start-ensure: the app runs but cannot query its database
    echo "  [INFO] /api/health answers HTTP 503 (database unavailable)"
    repair "Customer Orders" "its database or login is missing" bash "$APPS/sybase-java/deploy.sh"; return $?
  else echo "  [FAIL] /api/health answers HTTP $c; last app log lines:"; fail_reason "$ST/sybasejava-app.log" 8; return 1; fi
}

sybasejava_stop() {
  echo "== Sybase Java: stop =="
  sj_workload_stop
  local p; p="$(listener $SJ_PORT)"
  if [ -n "$p" ] && sj_is_app "$p"; then
    x kill "$p"
    for _ in $(seq 1 40); do kill -0 "$p" 2>/dev/null || break; sleep 0.5; done   # Spring closes the pool cleanly
    if kill -0 "$p" 2>/dev/null; then echo "  app did not stop within 20 s"; x kill -9 "$p"; fi
  elif [ -n "$p" ]; then echo "  port $SJ_PORT held by PID $p (not the Customer Orders app) -- left alone"
  else echo "  app on $SJ_PORT: not running"; fi
  local k2; k2="$(cat "$ST/sybasejava-db-forward.pid" 2>/dev/null)"
  if [ -n "$k2" ] && cmdof "$k2" | grep -q keep_forwarding; then x kill "$k2"; fi   # the keeper also stops its kubectl
  sleep 1
  local f; f="$(listener $SJ_DB_PORT)"
  if [ -n "$f" ] && cmdof "$f" | grep -qE "(kubectl.*port-forward.*$SJ_DB_PORT:5000|socat TCP-LISTEN:$SJ_DB_PORT,)"; then x kill "$f"; elif [ -n "$f" ]; then echo "  port $SJ_DB_PORT held by PID $f (not this app's port-forward) -- left alone"; fi
  rm -f "$ST"/sybasejava-*.pid; sleep 1
  echo "  [OK] stopped: :$SJ_PORT $( [ -z "$(listener $SJ_PORT)" ] && echo free || echo 'in use'), :$SJ_DB_PORT $( [ -z "$(listener $SJ_DB_PORT)" ] && echo free || echo 'in use')"
}

# dbplat-clean-start: a started app opens on a clean state -- its workload's own data from the
# previous run is removed (<app>/workload.sh clean; it refuses while that workload is running).
app_clean() {
  local d="$1"; [ "$d" = sybasejava ] && d=sybase-java
  echo; echo "== $1: clean the previous run's data (fresh start) =="
  echo "+ bash $d/workload.sh clean"
  bash "$APPS/$d/workload.sh" clean 2>&1 | grep -vE '^Report: |copied to clipboard' | sed 's/^/  /'
}

main() {
echo "== RunShore client apps: $ACTION $APP == $(date '+%Y-%m-%d %H:%M:%S %Z')"
case "$ACTION" in start|stop|status) ;; setup) [ "$APP" = idurar ] || { echo "setup is for idurar only: bash $SELF setup idurar"; return 2; };;
  *) echo "usage: bash $SELF start|stop|status [wordpress|idurar|django|sybasejava|all]   |   bash $SELF setup idurar"; return 2;; esac
case "$APP" in all) set -- wordpress idurar django sybasejava;; wordpress|idurar|django|sybasejava) set -- "$APP";; *) echo "unknown app: $APP"; return 2;; esac
rc=0
for a in "$@"; do
  case "$a" in wordpress) f=wp;; *) f="$a";; esac
  [ "$ACTION" = setup ] && [ "$a" != idurar ] && continue
  echo
  if "${f}_${ACTION}"; then
    [ "$ACTION" = start ] && app_clean "$a"   # dbplat-clean-start
  else
    rc=1
  fi
done
echo; echo "Report: $OUT (also on the clipboard)"
return $rc
}
if [ "$ACTION" = _forward ]; then idurar_forward_loop; exit 0; fi
main 2>&1 | tee "$OUT"; RC=${PIPESTATUS[0]}
pbcopy < "$OUT" 2>/dev/null && echo "[OK] copied to clipboard"
# dbplat-real-exit: start/stop/setup end with their real result (the Apps tab shows FAILED when a
# start is refused); status always ends 0 -- it only reports.
[ "$ACTION" = status ] && RC=0
exit "$RC"
