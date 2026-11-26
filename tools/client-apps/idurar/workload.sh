#!/usr/bin/env bash
###############################################################################
# tools/client-apps/idurar/workload.sh  -- RunShore IDURAR workload
#
#   bash workload.sh start [--minutes N] [--pause-ms N]   (defaults: 5 minutes, 1000 ms)
#   bash workload.sh stop
#   bash workload.sh status
#   bash workload.sh clean       remove the workload's customers, quotes, invoices, payments
#
# Same pattern as the WordPress and Sybase Java workloads:
#   * its own background process; PID in ~/.runshore-apps/idurar-workload.pid
#   * stops by itself after --minutes (so it never runs on and fills disk)
#   * stop is graceful: a stop file ends the current cycle; TERM after 30 s; -9 only after 40 s
#   * only ever acts on a PID whose command line really is this workload
# Work done per cycle (see workload.js; reuses the API calls of tools/idurar/idurar_crm_erp_load.js):
# through IDURAR's own API, a customer, a quote and an invoice; a payment on 2 of 3
# invoices (paid / part paid / unpaid); every 3rd cycle a quote accepted or declined;
# the newest 30 bundles are kept, older ones deleted; plus the dashboard's reads.
# Watch the IDURAR dashboard fill: http://localhost:3000/
# Needs IDURAR running: bash ../runshore_apps.sh start idurar
# No password is read or printed (it opens and closes its own IDURAR session).
###############################################################################
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APPS="$(cd "$HERE/.." && pwd)"
ST="$HOME/.runshore-apps"; mkdir -p "$ST"
PIDF="$ST/idurar-workload.pid"
LOG="$ST/idurar-workload.log"
STOPF="$ST/idurar-workload.stop"
NODEW="$HERE/workload.js"
API="${IDURAR_API:-http://localhost:8888/api}"
WEB="${IDURAR_WEB:-http://localhost:3000}"
RPT="$APPS/runtime/reports"; mkdir -p "$RPT"

x()     { echo "+ $*"; "$@"; }
cmdof() { ps -o command= -p "$1" 2>/dev/null; }
# IDURAR folder: IDURAR_DIR=..., else the repo's idurar/application
app_dir() {
  local d="${IDURAR_DIR:-$HERE/application}"
  [ -f "$d/backend/package.json" ] && echo "$d"
}
# PID of the running workload, only if that PID really is idurar/workload.js
wl_pid() {
  local p; p="$(cat "$PIDF" 2>/dev/null)"
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null && cmdof "$p" | grep -q 'idurar/workload.js' && echo "$p"
}
last_line() { grep -E " $1 " "$LOG" 2>/dev/null | tail -1; }

do_status() {
  local p n d
  p="$(wl_pid)"
  if [ -n "$p" ]; then echo "  workload: running (PID $p)"; else echo "  workload: not running"; fi
  [ -f "$LOG" ] && {
    echo "  started:  $(last_line START | cut -c1-19)"
    if [ -n "$p" ]; then echo "  progress: $(last_line PROGRESS | cut -c21-)"
    else echo "  last run: $(last_line DONE | cut -c21-)"; fi
    grep -E ' (ERROR|STOP) ' "$LOG" | tail -3 | sed 's/^/  /'
  }
  d="$(app_dir)"
  if [ -n "$d" ]; then
    echo "+ node workload.js count   (workload customers in IDURAR)"
    n="$(node "$NODEW" count "$d" 2>/dev/null | tail -1)"
    echo "  workload customers now: ${n:-unknown}"
  fi
  echo "  log: $LOG"
}

do_start() {
  local min=5 pause=1000 d c p dbp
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
  command -v node >/dev/null || { echo "  [STOP] node not found"; return 1; }
  d="$(app_dir)"; [ -n "$d" ] || { echo "  [STOP] IDURAR folder not found (set IDURAR_DIR=...)"; return 1; }
  echo "  IDURAR folder: $d"
  echo "+ curl -s -o /dev/null -w '%{http_code}' $API/   (backend; 401 = up and asking for a login)"
  c="$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$API/" 2>/dev/null)"
  case "$c" in 000|'') echo "  [STOP] IDURAR backend at $API is not answering. Start it: bash $APPS/runshore_apps.sh start idurar"; return 1;;
    *) echo "  [OK] backend answers HTTP $c";; esac
  dbp="$(sed -nE 's#^[[:space:]]*DATABASE[[:space:]]*=.*@127\.0\.0\.1:([0-9]+)/.*#\1#p' "$d/backend/.env" 2>/dev/null | tail -1)"
  if [ -n "$dbp" ]; then
    echo "+ lsof -nP -iTCP:$dbp -sTCP:LISTEN   (MongoDB port-forward from backend/.env)"
    lsof -nP -iTCP:"$dbp" -sTCP:LISTEN -t >/dev/null 2>&1 && echo "  [OK] MongoDB port-forward on $dbp is open" \
      || { echo "  [STOP] nothing listening on 127.0.0.1:$dbp. Start it with: bash $APPS/runshore_apps.sh start idurar"; return 1; }
  fi

  # dbplat-clean-start: every run starts from a cleaned environment (only this workload's own data)
  echo "--- clean the previous run's data first"
  do_clean || { echo "  [STOP] clean failed -- workload not started"; return 1; }

  echo "--- start (now) -> next: confirm it is running"
  rm -f "$STOPF"
  [ -f "$LOG" ] && mv -f "$LOG" "$LOG.prev"
  echo "+ nohup node $NODEW run $d $API $min $pause $STOPF   (detached, log $LOG)"
  nohup node "$NODEW" run "$d" "$API" "$min" "$pause" "$STOPF" >> "$LOG" 2>&1 < /dev/null &
  p=$!; echo "$p" > "$PIDF"
  sleep 4
  if kill -0 "$p" 2>/dev/null && grep -q ' START ' "$LOG" 2>/dev/null; then
    echo "  [OK] workload running (PID $p) for up to $min minute(s); stops by itself"
    grep -E ' (START|PROGRESS|ERROR) ' "$LOG" | tail -3 | sed 's/^/  /'
    echo "  Watch it: $WEB/   (dashboard panels fill; refresh to see them)"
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
  local d
  [ -z "$(wl_pid)" ] || { echo "  [STOP] the workload is running -- stop it first: bash $HERE/workload.sh stop"; return 1; }
  d="$(app_dir)"; [ -n "$d" ] || { echo "  [STOP] IDURAR folder not found"; return 1; }
  echo "+ node workload.js clean   (only records tagged by the workload)"
  node "$NODEW" clean "$d" 2>&1 | sed 's/^/  /'
}

ACT="${1:-status}"; [ $# -gt 0 ] && shift
case "$ACT" in start|stop|status|clean) ;; *) echo "usage: bash $0 start [--minutes N] [--pause-ms N] | stop | status | clean"; exit 2;; esac
OUT="$RPT/idurar_workload_${ACT}_$(date +%Y%m%d_%H%M%S).txt"
{
  echo "== RunShore IDURAR workload: $ACT == $(date '+%Y-%m-%d %H:%M:%S %Z')"
  "do_$ACT" "$@"
} 2>&1 | tee "$OUT"
RC=${PIPESTATUS[0]}
echo "Report: $OUT"
command -v pbcopy >/dev/null && pbcopy < "$OUT" && echo "[OK] copied to clipboard"
exit $RC
