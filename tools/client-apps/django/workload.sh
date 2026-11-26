#!/usr/bin/env bash
###############################################################################
# tools/client-apps/django/workload.sh  -- RunShore Django workload (PostgreSQL)
#
#   bash workload.sh start [--minutes N] [--pause-ms N]   (defaults: 5 minutes, 1000 ms)
#   bash workload.sh stop
#   bash workload.sh status
#   bash workload.sh clean       remove every order (customers and products kept) -- start from 0
#
# Same pattern as the WordPress, IDURAR and Sybase Java workloads:
#   * its own background process; PID in ~/.runshore-apps/django-workload.pid
#   * stops by itself after --minutes (so it never runs on and fills disk)
#   * stop is graceful: a stop file ends the current cycle; TERM after 30 s; -9 only after 40 s
#   * only ever acts on a PID whose command line really is this workload
# Work done per cycle (application/customer_orders/management/commands/runshore_workload.py),
# one transaction on the Customer Orders tables: reads (newest orders, totals per status, a
# customer's history); a new order, read back and moved pending -> processing; every 3rd cycle
# rolled back on purpose and checked; every 4th an older workload order completed or
# cancelled; the newest 30 workload orders kept (order_number RSWL-DJANGO-...).
# Shares the advisory lock of run_customer_order_workload: the two never run together.
# Watch it: http://127.0.0.1:8001/admin/customer_orders/customerorder/  and PostgreSQL in PMM.
# Needs Django running: bash ../runshore_apps.sh start django
# No password is read or printed (Django's settings read application/.env).
###############################################################################
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APPS="$(cd "$HERE/.." && pwd)"
APPD="$HERE/application"
PY="$APPD/venv/bin/python"
MANAGE="$APPD/manage.py"
ST="$HOME/.runshore-apps"; mkdir -p "$ST"
PIDF="$ST/django-workload.pid"
LOG="$ST/django-workload.log"
STOPF="$ST/django-workload.stop"
WEB="${DJANGO_WEB:-http://127.0.0.1:8001}"
RPT="$APPS/runtime/reports"; mkdir -p "$RPT"

x()     { echo "+ $*"; "$@"; }
cmdof() { ps -o command= -p "$1" 2>/dev/null; }
# PID of the running workload, only if that PID really is "manage.py runshore_workload run"
wl_pid() {
  local p; p="$(cat "$PIDF" 2>/dev/null)"
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null && cmdof "$p" | grep -q 'runshore_workload run' && echo "$p"
}
last_line() { grep -E " $1 " "$LOG" 2>/dev/null | tail -1; }
count_now() { (cd "$APPD" && "$PY" "$MANAGE" runshore_workload count 2>&1) | tail -1; }

do_status() {
  local p
  p="$(wl_pid)"
  if [ -n "$p" ]; then echo "  workload: running (PID $p)"; else echo "  workload: not running"; fi
  [ -f "$LOG" ] && {
    echo "  started:  $(last_line START | cut -c1-19)"
    if [ -n "$p" ]; then echo "  progress: $(last_line PROGRESS | cut -c21-)"
    else echo "  last run: $(last_line DONE | cut -c21-)"; fi
    grep -E ' (ERROR|STOP) ' "$LOG" | tail -3 | sed 's/^/  /'
  }
  if [ -x "$PY" ]; then
    echo "+ python manage.py runshore_workload count   (workload orders in PostgreSQL)"
    echo "  workload orders now: $(count_now)"
  fi
  echo "  log: $LOG"
}

do_start() {
  local min=5 pause=1000 p dbp c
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
  [ -x "$PY" ] && [ -f "$MANAGE" ] || { echo "  [STOP] Django not set up ($APPD). Run: bash $APPS/runshore_apps.sh start django"; return 1; }
  echo "  Django folder: $APPD"
  dbp="$(sed -n 's/^DJANGO_DB_PORT=//p' "$APPD/.env" 2>/dev/null | tail -1)"
  if [ -n "$dbp" ]; then
    echo "+ lsof -nP -iTCP:$dbp -sTCP:LISTEN   (PostgreSQL port-forward from application/.env)"
    lsof -nP -iTCP:"$dbp" -sTCP:LISTEN -t >/dev/null 2>&1 && echo "  [OK] PostgreSQL port-forward on $dbp is open" \
      || { echo "  [STOP] nothing listening on 127.0.0.1:$dbp. Start it with: bash $APPS/runshore_apps.sh start django"; return 1; }
  fi
  echo "+ python manage.py runshore_workload count   (connects with Django's own settings)"
  c="$(count_now)"
  case "$c" in *[!0-9]*|'') echo "  [STOP] $c"; return 1;; esac
  echo "  [OK] PostgreSQL answers; workload orders now: $c"

  # dbplat-clean-start: every run starts from a cleaned environment (only this workload's own data)
  echo "--- clean the previous run's data first"
  do_clean || { echo "  [STOP] clean failed -- workload not started"; return 1; }

  echo "--- start (now) -> next: confirm it is running"
  rm -f "$STOPF"
  [ -f "$LOG" ] && mv -f "$LOG" "$LOG.prev"
  echo "+ nohup python manage.py runshore_workload run --minutes $min --pause-ms $pause --stop-file $STOPF   (detached, log $LOG)"
  ( cd "$APPD" && exec nohup "$PY" "$MANAGE" runshore_workload run --minutes "$min" --pause-ms "$pause" --stop-file "$STOPF" ) >> "$LOG" 2>&1 < /dev/null &
  p=$!; echo "$p" > "$PIDF"
  sleep 4
  if kill -0 "$p" 2>/dev/null && grep -q ' START ' "$LOG" 2>/dev/null; then
    echo "  [OK] workload running (PID $p) for up to $min minute(s); stops by itself"
    grep -E ' (START|PROGRESS|ERROR) ' "$LOG" | tail -3 | sed 's/^/  /'
    echo "  Watch it: $WEB/admin/customer_orders/customerorder/   (refresh to see new orders)"
    echo "  Stop it:  bash $HERE/workload.sh stop"
  else
    echo "  [FAIL] workload did not start. Last log lines:"; tail -5 "$LOG" 2>/dev/null | sed 's/^/  /'
    rm -f "$PIDF"; return 1
  fi
}

do_stop() {
  local p i
  p="$(wl_pid)"
  if [ -z "$p" ]; then
    if [ -f "$PIDF" ]; then rm -f "$PIDF"; echo "  workload: not running (stale PID file removed)"; else echo "  workload: not running"; fi
    rm -f "$STOPF"; [ -f "$LOG" ] && echo "  last run: $(last_line DONE | cut -c21-)"; return 0
  fi
  echo "+ touch $STOPF   (graceful: ends after the current cycle)"
  touch "$STOPF"
  for i in $(seq 1 30); do kill -0 "$p" 2>/dev/null || break; sleep 1; done
  if kill -0 "$p" 2>/dev/null; then echo "  still running after 30 s"; x kill "$p"; sleep 10; fi
  if kill -0 "$p" 2>/dev/null; then echo "  did not stop on TERM"; x kill -9 "$p"; fi
  rm -f "$PIDF" "$STOPF"
  echo "  [OK] workload stopped"
  echo "  $(last_line DONE | cut -c21-)"
}

do_clean() {
  [ -z "$(wl_pid)" ] || { echo "  [STOP] the workload is running -- stop it first: bash $HERE/workload.sh stop"; return 1; }
  [ -x "$PY" ] || { echo "  [STOP] Django not set up ($APPD)"; return 1; }
  echo "+ python manage.py runshore_workload clean   (every order; customers and products kept)"
  (cd "$APPD" && "$PY" "$MANAGE" runshore_workload clean 2>&1) | sed 's/^/  /'
}

ACT="${1:-status}"; [ $# -gt 0 ] && shift
case "$ACT" in start|stop|status|clean) ;; *) echo "usage: bash $0 start [--minutes N] [--pause-ms N] | stop | status | clean"; exit 2;; esac
OUT="$RPT/django_workload_${ACT}_$(date +%Y%m%d_%H%M%S).txt"
{
  echo "== RunShore Django workload: $ACT == $(date '+%Y-%m-%d %H:%M:%S %Z')"
  "do_$ACT" "$@"
} 2>&1 | tee "$OUT"
RC=${PIPESTATUS[0]}
echo "Report: $OUT"
command -v pbcopy >/dev/null && pbcopy < "$OUT" && echo "[OK] copied to clipboard"
exit $RC
