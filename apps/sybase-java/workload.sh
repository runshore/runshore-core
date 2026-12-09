#!/usr/bin/env bash
###############################################################################
# apps/sybase-java/workload.sh  -- RunShore Sybase Java workload (SAP ASE)
#
#   bash workload.sh start [--minutes N] [--pause-ms N]   (defaults: 5 minutes, 1000 ms)
#   bash workload.sh stop
#   bash workload.sh status
#   bash workload.sh clean       remove every order (customers and products kept) -- start from 0
#
# Same pattern as the WordPress, IDURAR and Django workloads:
#   * its own background process; PID in ~/.runshore-apps/sybasejava-workload.pid
#     (the file runshore_apps.sh already reads: "stop sybasejava" ends the workload first)
#   * stops by itself after --minutes (so it never runs on and fills disk)
#   * stop is graceful: TERM lets the cycle in flight commit or roll back; -9 only after 35 s
#   * only ever acts on a PID whose command line really is this workload
# The workload is the app's own (CustomerOrderWorkload.java, Spring profile "workload"), run
# from the same JAR as the deploy's smoke test, as the login runshore_workload (SELECT on 3
# tables, INSERT/UPDATE on customer_orders). Per cycle: reads (customer, newest 20 orders),
# a new order with its identity read back, a 5% discount update verified; every 3rd cycle
# rolled back on purpose and checked absent. 1 worker.
# Watch it: http://127.0.0.1:8082/  (Workload card: Running, then Finished; orders climb)
# Needs the app's port-forward: bash ../runshore_apps.sh start sybasejava
# The password is read from Secret runshore-workload-credentials into the workload's
# environment only; it is never printed or put on a command line.
# The workload login cannot delete (by design), so its orders stay until "clean", which runs
# sql/clean_workload_orders.sql as the administrator through execute_sql.sh (runshore_app only).
###############################################################################
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APPS="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$APPS/.." && pwd)"
APPDIR="$HERE/application"
JAR="$APPDIR/target/sybase-customer-orders-1.0.0.jar"
NS="sybase"; WL_LOGIN="runshore_workload"; WL_SECRET="runshore-workload-credentials"
CTX="${KUBE_CONTEXT:-$(kubectl config current-context 2>/dev/null || echo minikube)}"
DB_PORT=15000
ST="$HOME/.runshore-apps"; mkdir -p "$ST"
PIDF="$ST/sybasejava-workload.pid"
LOG="$ST/sybasejava-workload-run.log"          # the JVM's own output
SF="$ST/sybasejava-workload.status"            # read by GET /api/workload (the page's card)
EVD="$REPO/runtime/assessments/sybasejava"     # evidence, as the deploy's smoke test
WEB="http://127.0.0.1:8082"
RPT="$APPS/runtime/reports"; mkdir -p "$RPT"

x()     { echo "+ $*"; "$@"; }
cmdof() { ps -o command= -p "$1" 2>/dev/null; }
# PID of the running workload, only if it really is the Customer Orders JAR with the workload profile
wl_pid() {
  local p; p="$(cat "$PIDF" 2>/dev/null)"
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null && cmdof "$p" | grep -q 'sybase-customer-orders' \
    && cmdof "$p" | grep -q 'profiles.active=workload' && echo "$p"
}
sv() { sed -n "s/^$1=//p" "$SF" 2>/dev/null | tail -1 | sed 's/\\//g'; }
summary_line() {
  echo "state=$(sv state) commits=$(sv commits) rollbacks=$(sv rollbacks) failures=$(sv failures) tx/s=$(sv tx_per_sec)$( [ -n "$(sv last_error)" ] && echo " last_error=$(sv last_error)")"
}
orders_now() {
  curl -s -m 5 "$WEB/api/summary" 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("order_count"))' 2>/dev/null
}

do_status() {
  local p n
  p="$(wl_pid)"
  if [ -n "$p" ]; then echo "  workload: running (PID $p)"; else echo "  workload: not running"; fi
  [ -f "$SF" ] && echo "  last state: $(summary_line)"
  n="$(orders_now)"
  if [ -n "$n" ]; then echo "  orders now: $n   $WEB/"
  else echo "  orders now: unknown (app not answering on $WEB -- bash $APPS/runshore_apps.sh start sybasejava)"; fi
  echo "  log: $LOG"
}

do_start() {
  local min=5 pause=1000 p pw i ev st
  while [ $# -gt 0 ]; do case "$1" in
    --minutes)  min="${2:-}"; shift 2;;
    --pause-ms) pause="${2:-}"; shift 2;;
    *) echo "  [STOP] unknown option: $1"; return 2;;
  esac; done
  case "$min$pause" in *[!0-9]*|'') echo "  [STOP] --minutes and --pause-ms must be whole numbers"; return 2;; esac
  [ "$min" -ge 1 ] && [ "$min" -le 60 ] || { echo "  [STOP] --minutes must be 1-60"; return 2; }

  p="$(wl_pid)"
  if [ -n "$p" ]; then echo "  [OK] already running (PID $p) -- nothing started"; do_status; return 0; fi

  echo "--- preflight (read-only)"
  command -v java >/dev/null || { echo "  [STOP] java not found"; return 1; }
  [ -f "$JAR" ] || { echo "  [STOP] JAR not built (${JAR#$REPO/}). Run: bash $HERE/deploy.sh"; return 1; }
  echo "  [OK] JAR ${JAR#$REPO/}"
  echo "+ lsof -nP -iTCP:$DB_PORT -sTCP:LISTEN   (the app's port-forward to the ASE relay)"
  lsof -nP -iTCP:"$DB_PORT" -sTCP:LISTEN -t >/dev/null 2>&1 && echo "  [OK] 127.0.0.1:$DB_PORT is open" \
    || { echo "  [STOP] nothing listening on 127.0.0.1:$DB_PORT. Start it with: bash $APPS/runshore_apps.sh start sybasejava"; return 1; }
  echo "+ kubectl --context $CTX get secret $WL_SECRET -n $NS   (workload login; value not shown)"
  pw="$(kubectl --context "$CTX" get secret "$WL_SECRET" -n "$NS" -o jsonpath='{.data.password}' 2>/dev/null | base64 --decode 2>/dev/null)"
  [ -n "$pw" ] || { echo "  [STOP] could not read Secret $WL_SECRET. Run: bash $HERE/deploy.sh"; return 1; }
  echo "  [OK] Secret $WL_SECRET read"

  # dbplat-clean-start: every run starts from a cleaned environment (only this workload's own data)
  echo "--- clean the previous run's data first"
  do_clean || { echo "  [STOP] clean failed -- workload not started"; return 1; }

  echo "--- start (now) -> next: confirm it is running"
  mkdir -p "$EVD"; ev="$EVD/workload-$(date +%Y%m%d_%H%M%S).log"
  [ -f "$LOG" ] && mv -f "$LOG" "$LOG.prev"
  echo "+ SYBASE_DB_USER=$WL_LOGIN SYBASE_DB_PASSWORD=<from Secret, not shown> nohup java -jar ${JAR#$REPO/} --spring.profiles.active=workload"
  echo "    --runshore.workload.max-minutes=$min --runshore.workload.pause-ms=$pause --runshore.workload.rollback-every=3 ...   (detached)"
  ( export SYBASE_DB_USER="$WL_LOGIN" SYBASE_DB_PASSWORD="$pw"
    cd "$APPDIR" && exec nohup java -jar "$JAR" --spring.profiles.active=workload --spring.main.web-application-type=none \
      --spring.datasource.hikari.maximum-pool-size=2 --spring.datasource.hikari.data-source-properties.APPLICATIONNAME=runshore-sybase-workload \
      --runshore.workload.workers=1 --runshore.workload.pause-ms="$pause" --runshore.workload.max-cycles=1000000 \
      --runshore.workload.max-minutes="$min" --runshore.workload.rollback-every=3 \
      --runshore.workload.status-file="$SF" --runshore.workload.evidence-file="$ev" ) >> "$LOG" 2>&1 < /dev/null &
  p=$!; unset pw; echo "$p" > "$PIDF"
  for i in $(seq 1 40); do
    kill -0 "$p" 2>/dev/null || break
    st="$(sv state)"; [ "$(sv pid)" = "$p" ] && [ "$st" = RUNNING ] && break
    sleep 0.5
  done
  if kill -0 "$p" 2>/dev/null && [ "$(sv pid)" = "$p" ]; then
    echo "  [OK] workload running (PID $p) for up to $min minute(s); stops by itself"
    echo "  $(summary_line)"
    echo "  evidence: ${ev#$REPO/}"
    echo "  Watch it: $WEB/   (Workload card: Running; orders climb)"
    echo "  Stop it:  bash $HERE/workload.sh stop"
  else
    echo "  [FAIL] workload did not start. Last log lines:"; tail -8 "$LOG" 2>/dev/null | sed 's/^/  /'
    kill "$p" 2>/dev/null; rm -f "$PIDF"; return 1
  fi
}

do_stop() {
  local p i
  p="$(wl_pid)"
  if [ -z "$p" ]; then
    if [ -f "$PIDF" ]; then rm -f "$PIDF"; echo "  workload: not running (stale PID file removed)"; else echo "  workload: not running"; fi
    [ -f "$SF" ] && echo "  last state: $(summary_line)"; return 0
  fi
  x kill "$p"; echo "  (TERM: the cycle in flight commits or rolls back, then the workload ends)"
  for i in $(seq 1 70); do kill -0 "$p" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$p" 2>/dev/null; then echo "  did not stop within 35 s"; x kill -9 "$p"; fi
  rm -f "$PIDF"
  echo "  [OK] workload stopped"
  echo "  $(summary_line)"
}

do_clean() {
  local out removed
  [ -z "$(wl_pid)" ] || { echo "  [STOP] the workload is running -- stop it first: bash $HERE/workload.sh stop"; return 1; }
  echo "+ bash execute_sql.sh sql/clean_workload_orders.sql   (administrator, runshore_app only; every order removed, customers and products kept)"
  out="$(cd "$REPO" && bash "$HERE/execute_sql.sh" "$HERE/sql/clean_workload_orders.sql" 2>&1)"
  if grep -q 'RUNSHORE_CLEAN ' <<< "$out" && grep -q '\[PASS\] SQL execution completed successfully' <<< "$out" \
     && ! grep -Eq '^Msg [0-9]+, Level (1[1-9]|[2-9][0-9])' <<< "$out"; then
    echo "  [OK] $(grep -o 'RUNSHORE_CLEAN .*' <<< "$out" | head -1 | sed 's/RUNSHORE_CLEAN //')"
    rm -f "$SF"; echo "  [OK] Workload card reset to Not run (status file removed)"   # dbplat-clean-resets-card
  else
    echo "  [FAIL] clean did not complete. Executor output:"; printf '%s\n' "$out" | tail -15 | sed 's/^/  /'; return 1
  fi
}

ACT="${1:-status}"; [ $# -gt 0 ] && shift
case "$ACT" in start|stop|status|clean) ;; *) echo "usage: bash $0 start [--minutes N] [--pause-ms N] | stop | status | clean"; exit 2;; esac
OUT="$RPT/sybasejava_workload_${ACT}_$(date +%Y%m%d_%H%M%S).txt"
{
  echo "== RunShore Sybase Java workload: $ACT == $(date '+%Y-%m-%d %H:%M:%S %Z')"
  "do_$ACT" "$@"
} 2>&1 | tee "$OUT"
RC=${PIPESTATUS[0]}
echo "Report: $OUT"
command -v pbcopy >/dev/null && pbcopy < "$OUT" && echo "[OK] copied to clipboard"
exit $RC
