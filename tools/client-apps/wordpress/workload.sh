#!/usr/bin/env bash
###############################################################################
# tools/client-apps/wordpress/workload.sh  -- RunShore WordPress workload
#
#   bash workload.sh start [--minutes N] [--pause-ms N]   (defaults: 5 minutes, 1000 ms)
#   bash workload.sh stop
#   bash workload.sh status
#   bash workload.sh clean       remove the workload's posts and comments (not while running)
#
# Same pattern as the Sybase Java Customer Orders workload:
#   * its own background process; PID in ~/.runshore-apps/wordpress-workload.pid
#   * stops by itself after --minutes (so it never runs on and fills disk)
#   * stop is graceful: a stop file ends the current cycle; TERM after 30 s; -9 only after 40 s
#   * only ever acts on a PID whose command line really is this workload
# Work done per cycle (see workload.php): reads through the running site
# (home, search, REST, one post) and writes through WordPress itself (new
# "order" post, comment, edit, delete beyond the newest 30), all in the
# "RunShore Workload" category, so you can watch posts appear on the home page.
# Needs WordPress running: bash ../runshore_apps.sh start wordpress
# No password is read or printed (WordPress uses its own wp-config.php).
###############################################################################
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APPS="$(cd "$HERE/.." && pwd)"
ST="$HOME/.runshore-apps"; mkdir -p "$ST"
PIDF="$ST/wordpress-workload.pid"
LOG="$ST/wordpress-workload.log"
STOPF="$ST/wordpress-workload.stop"
PHPW="$HERE/workload.php"
WP_URL="${WP_URL:-http://127.0.0.1:8088}"
RPT="$APPS/runtime/reports"; mkdir -p "$RPT"

x()     { echo "+ $*"; "$@"; }
cmdof() { ps -o command= -p "$1" 2>/dev/null; }
# WordPress folder: WP_DIR=..., else the one the launcher saved, else the repo's application/
wp_dir() {
  local d="${WP_DIR:-}"
  [ -z "$d" ] && [ -f "$ST/wordpress.dir" ] && d="$(cat "$ST/wordpress.dir")"
  [ -f "$d/wp-load.php" ] || d="$HERE/application"
  [ -f "$d/wp-load.php" ] && echo "$d"
}
# PID of the running workload, only if that PID really is workload.php
wl_pid() {
  local p; p="$(cat "$PIDF" 2>/dev/null)"
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null && cmdof "$p" | grep -q 'wordpress/workload.php' && echo "$p"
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
  d="$(wp_dir)"
  if [ -n "$d" ]; then
    echo "+ php workload.php count   (workload posts in WordPress)"
    n="$(php "$PHPW" count "$d" "$WP_URL" 2>/dev/null | tail -1)"
    echo "  workload posts now: ${n:-unknown}"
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
  command -v php >/dev/null || { echo "  [STOP] php not found"; return 1; }
  d="$(wp_dir)"; [ -n "$d" ] || { echo "  [STOP] WordPress folder not found (set WP_DIR=...)"; return 1; }
  echo "  WordPress folder: $d"
  echo "+ curl -s -o /dev/null -w '%{http_code}' $WP_URL/"
  c="$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$WP_URL/" 2>/dev/null)"
  case "$c" in 2*|3*) echo "  [OK] site answers HTTP $c";;
    *) echo "  [STOP] site at $WP_URL answers HTTP ${c:-000}. Start it first: bash $APPS/runshore_apps.sh start wordpress"; return 1;; esac
  echo "+ curl -s -o /dev/null -w '%{redirect_url}' $WP_URL/   (not installed = redirect to install.php)"
  if curl -s -o /dev/null -m 10 -w '%{redirect_url}' "$WP_URL/" 2>/dev/null | grep -q 'install.php'; then
    echo "  [STOP] WordPress is not installed yet (it redirects to install.php). Finish the install, then start again."; return 1
  fi
  dbp="$(sed -nE "s/.*define\( *'DB_HOST', *'127\.0\.0\.1:([0-9]+)'.*/\1/p" "$d/wp-config.php" 2>/dev/null | head -1)"
  if [ -n "$dbp" ]; then
    echo "+ lsof -nP -iTCP:$dbp -sTCP:LISTEN   (MySQL port-forward from wp-config.php)"
    lsof -nP -iTCP:"$dbp" -sTCP:LISTEN -t >/dev/null 2>&1 && echo "  [OK] MySQL port-forward on $dbp is open" \
      || { echo "  [STOP] nothing listening on 127.0.0.1:$dbp. Start it with: bash $APPS/runshore_apps.sh start wordpress"; return 1; }
  fi

  # dbplat-clean-start: every run starts from a cleaned environment (only this workload's own data)
  echo "--- clean the previous run's data first"
  do_clean || { echo "  [STOP] clean failed -- workload not started"; return 1; }

  echo "--- start (now) -> next: confirm it is running"
  rm -f "$STOPF"
  [ -f "$LOG" ] && mv -f "$LOG" "$LOG.prev"
  echo "+ nohup php $PHPW run $d $WP_URL $min $pause $STOPF   (detached, log $LOG)"
  nohup php "$PHPW" run "$d" "$WP_URL" "$min" "$pause" "$STOPF" >> "$LOG" 2>&1 < /dev/null &
  p=$!; echo "$p" > "$PIDF"
  sleep 3
  if kill -0 "$p" 2>/dev/null && grep -q ' START ' "$LOG" 2>/dev/null; then
    echo "  [OK] workload running (PID $p) for up to $min minute(s); stops by itself"
    grep -E ' (START|PROGRESS|ERROR) ' "$LOG" | tail -3 | sed 's/^/  /'
    echo "  Watch it: $WP_URL/   (new orders appear on the home page; refresh to see them)"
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
  d="$(wp_dir)"; [ -n "$d" ] || { echo "  [STOP] WordPress folder not found"; return 1; }
  echo "+ php workload.php clean   (only posts tagged by the workload, and their comments)"
  php "$PHPW" clean "$d" "$WP_URL" 2>&1 | sed 's/^/  /'
}

ACT="${1:-status}"; [ $# -gt 0 ] && shift
case "$ACT" in start|stop|status|clean) ;; *) echo "usage: bash $0 start [--minutes N] [--pause-ms N] | stop | status | clean"; exit 2;; esac
OUT="$RPT/wordpress_workload_${ACT}_$(date +%Y%m%d_%H%M%S).txt"
{
  echo "== RunShore WordPress workload: $ACT == $(date '+%Y-%m-%d %H:%M:%S %Z')"
  "do_$ACT" "$@"
} 2>&1 | tee "$OUT"
RC=${PIPESTATUS[0]}
echo "Report: $OUT"
command -v pbcopy >/dev/null && pbcopy < "$OUT" && echo "[OK] copied to clipboard"
exit $RC
