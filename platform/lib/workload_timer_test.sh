#!/usr/bin/env bash
# platform/lib/workload_timer_test.sh  (dbplat-workload-timer)
# Tests workload_timer.sh with stand-in workload scripts and a 3-second limit.
#   bash platform/lib/workload_timer_test.sh <repo>
set -u
SRC="$(cd "${1:-.}" && pwd)/platform/lib/workload_timer.sh"
B="$(mktemp -d "${TMPDIR:-/tmp}/wltimer.XXXXXX")"; trap 'pkill -f "[w]orkload_timer.sh watch" 2>/dev/null; rm -rf "$B"' EXIT
mkdir -p "$B/platform/lib" "$B/runtime/state" && cp "$SRC" "$B/platform/lib/"
mk() {   # db dir
  mkdir -p "$B/$2"
  local hook="$B/platform/lib/workload_timer.sh"
  printf '#!/usr/bin/env bash\nbash %s arm %s %s\ntouch "%s/on-%s"\necho started\n' "$hook" "$1" "$3" "$B" "$1" > "$B/$2/start.sh"
  printf '#!/usr/bin/env bash\nbash %s disarm %s\nrm -f "%s/on-%s"\necho stopped\n' "$hook" "$1" "$B" "$1" > "$B/$2/stop.sh"
  printf '#!/usr/bin/env bash\nbash %s check %s\n[ -f "%s/on-%s" ] && echo "STATUS: RUNNING" || echo "STATUS: IDLE"\n' "$hook" "$1" "$B" "$1" > "$B/$2/status.sh"
}
mk postgres db-platform/postgres/workload/kubernetes kubernetes
mk mysql db-platform/mysql/workload ""
export ROOT_DIR="$B" SCOPE=kubernetes WORKLOAD_TIMER_EVERY=1 WORKLOAD_MAX_MINUTES=60
pass=0; fail=0; out=""
ok() { if eval "$2"; then echo "  [PASS] $1"; pass=$((pass+1)); else echo "  [FAIL] $1"; printf '%s\n' "$out" | sed 's/^/     | /'; fail=$((fail+1)); fi; }
PG="$B/db-platform/postgres/workload/kubernetes"; MY="$B/db-platform/mysql/workload"
echo "1) stops by itself at the limit"
out="$(WORKLOAD_TIMER_SECONDS=3 bash $PG/start.sh)"; ok "START says when it stops" "grep -q 'stops by itself at' <<<\"\$out\""
out="$(bash $PG/status.sh)"; ok "STATUS shows the limit and is still on" "grep -q 'Time limit: stops by itself' <<<\"\$out\" && grep -q 'STATUS: RUNNING' <<<\"\$out\""
sleep 6
out="$(bash $PG/status.sh)"; ok "after the limit: stopped, FINISHED shown" "grep -q 'FINISHED: time limit of 60 min' <<<\"\$out\" && grep -q 'STATUS: IDLE' <<<\"\$out\""
ok "FINISHED text never contains the word the app reads as on" "! grep -v '^STATUS' <<<\"\$out\" | grep -qi running"
echo "2) STOP before the limit"
bash $PG/start.sh >/dev/null; bash $PG/stop.sh >/dev/null; sleep 1
ok "watcher gone, nothing left" "! pgrep -f '[w]orkload_timer.sh watch postgres' >/dev/null && [ ! -f $B/runtime/state/workload/postgres.timer ]"
out="$(bash $PG/status.sh)"; ok "no FINISHED after a manual STOP" "! grep -q FINISHED <<<\"\$out\""
echo "3) repeated START keeps the first deadline"
bash $PG/start.sh >/dev/null; d1="$(sed -n 's/deadline=//p' $B/runtime/state/workload/postgres.timer)"; sleep 1
out="$(bash $PG/start.sh)"; d2="$(sed -n 's/deadline=//p' $B/runtime/state/workload/postgres.timer)"
ok "deadline unchanged, one watcher" "[ '$d1' = \"\$d2\" ] && [ \$(pgrep -f '[w]orkload_timer.sh watch postgres' | wc -l) = 1 ]"
bash $PG/stop.sh >/dev/null
echo "4) watcher killed (Mac restarted) and the deadline passed"
WORKLOAD_TIMER_SECONDS=2 bash $PG/start.sh >/dev/null; pkill -f '[w]orkload_timer.sh watch postgres'; sleep 3
out="$(bash $PG/status.sh)"; ok "STATUS stops it now" "grep -q 'Time limit reached -- stopping' <<<\"\$out\""
sleep 2; out="$(bash $PG/status.sh)"; ok "then stopped and FINISHED" "grep -q FINISHED <<<\"\$out\" && grep -q 'STATUS: IDLE' <<<\"\$out\""
echo "5) watcher killed but deadline still ahead"
bash $PG/start.sh >/dev/null; pkill -f '[w]orkload_timer.sh watch postgres'; out="$(bash $PG/status.sh)"
ok "STATUS restarts the watcher" "pgrep -f '[w]orkload_timer.sh watch postgres' >/dev/null"
bash $PG/stop.sh >/dev/null
echo "6) no limit"
out="$(WORKLOAD_MAX_MINUTES=0 bash $PG/start.sh)"; ok "limit 0: no timer" "grep -q 'none' <<<\"\$out\" && [ ! -f $B/runtime/state/workload/postgres.timer ]"
bash $PG/stop.sh >/dev/null
echo "7) MySQL uses its own scripts (db-platform/mysql/workload)"
WORKLOAD_TIMER_SECONDS=2 bash $MY/start.sh >/dev/null; sleep 5
out="$(bash $MY/status.sh)"; ok "MySQL stopped by its time limit" "grep -q FINISHED <<<\"\$out\" && [ ! -f $B/on-mysql ]"
echo "8) limit from ADMIN (secrets.env)"
mkdir -p "$B/shared/secrets/runtime"; echo 'WORKLOAD_MAX_MINUTES=15' > "$B/shared/secrets/runtime/secrets.env"
out="$(WORKLOAD_MAX_MINUTES= bash $PG/start.sh)"; ok "15 min from ADMIN" "grep -q 'limit: 15 min' <<<\"\$out\""
bash $PG/stop.sh >/dev/null
echo "  == $pass passed, $fail failed =="
[ "$fail" = 0 ]
