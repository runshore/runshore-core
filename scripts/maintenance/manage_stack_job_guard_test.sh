#!/usr/bin/env bash
# Test: manage-stack.sh names running jobs and asks before it cuts them off.
# Safe on a dev machine: it loads only the guard and restart functions, with stand-ins
# for curl, systemctl, sudo and go. It never stops or starts RunShore.
# Run: bash scripts/maintenance/manage_stack_job_guard_test.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${ROOT}/scripts/runtime/manage-stack.sh"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
FAILED=0
ok()  { echo "[PASS] $1"; }
bad() { echo "[FAIL] $1"; sed 's/^/       /' "${T}/out"; FAILED=1; }

mkdir -p "${T}/ui/backend"
{
  cat <<'STUB'
set -Eeuo pipefail
SCRIPT_DIR="${T}/scripts/runtime"; BACKEND_DIR="${T}/ui/backend"; BACKEND_PORT=8080
backend_running() { [[ "${UP:-1}" == 1 ]]; }
curl() { case "${REPLY_KIND:-job}" in
  job)  printf 'MYSQL DEPLOY (kubernetes), running for 4 min\n\n200' ;;
  none) printf '\n200' ;;
  old)  printf '404 page not found\n404' ;;
  dead) printf '\n000'; return 7 ;; esac; }
systemctl() { case "$1" in
  is-active) [[ "${UNIT:-0}" == 1 ]] ;;
  show) echo "${UNIT_DIR:-${SCRIPT_DIR}}" ;;
  *) echo "CALLED systemctl $*" ;; esac; }
sudo() { "$@"; }
go() { [[ "${BUILD_OK:-1}" == 1 ]] || return 1; echo new > "$3"; }
shutdown_stack() { echo "CALLED shutdown_stack"; }
startup_stack() { echo "CALLED startup_stack $*"; }
status_check() { :; }
STUB
  awk '/^# Running jobs: ask before/ {on=1} /^# Stop application$/ {on=0} on' "${SRC}"
  cat <<'RUN'
[[ "${YES:-0}" == 1 ]] && ASSUME_YES=1
[[ "${BUILD:-0}" == 1 ]] && BUILD_FIRST=1
if [[ "$1" == restart ]]; then restart_stack; else confirm_running_jobs "$1"; echo "WENT AHEAD"; fi
RUN
} > "${T}/guard.sh"
export T
grep -q '^confirm_running_jobs()' "${T}/guard.sh" || { echo "[FAIL] guard functions not found in ${SRC}"; exit 1; }

plain() { env "${@:2}" bash "${T}/guard.sh" "$1" </dev/null >"${T}/out" 2>&1; }
# The same with a real terminal: answer is typed at the prompt.
typed() { env "${@:3}" python3 - "$1" "$2" "${T}/guard.sh" >"${T}/out" 2>&1 <<'PY'
import os, pty, sys
action, answer, script = sys.argv[1:4]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", script, action])
out, sent = b"", False
while True:
    try: chunk = os.read(fd, 4096)
    except OSError: break
    if not chunk: break
    out += chunk
    if b"while this waits.)" in out and not sent:
        os.write(fd, answer.encode() + b"\n"); sent = True
print(out.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
}
has() { grep -qF -- "$1" "${T}/out"; }

for a in start full reset stop; do
  typed "$a" n; [[ $? == 1 ]] && has "MYSQL DEPLOY (kubernetes)" && has "[y/N]" && ! has "WENT AHEAD" && ok "$a: names the job, 'n' changes nothing" || bad "$a answered n"
  typed "$a" y && has "WENT AHEAD" && ok "$a: 'y' goes ahead" || bad "$a answered y"
done
typed reset ""; [[ $? == 1 ]] && ! has "WENT AHEAD" && ok "just Enter means no" || bad "just Enter"
typed reset n REPLY_KIND=none && has "WENT AHEAD" && ! has "[y/N]" && ok "no job: no question" || bad "no job"
typed reset n UP=0 && has "WENT AHEAD" && ! has "[y/N]" && ok "backend not running: no question" || bad "backend not running"
typed reset n REPLY_KIND=old; [[ $? == 1 ]] && has "could not say" && ok "older backend: asks as well" || bad "older backend"
plain reset; [[ $? == 3 ]] && has "MYSQL DEPLOY" && ok "no terminal: refuses (exit 3)" || bad "no terminal"
plain reset YES=1 && has "WENT AHEAD" && ok "no terminal with --yes: goes ahead" || bad "--yes"
plain stop && has "WENT AHEAD" && has "MYSQL DEPLOY" && ok "systemd stop: warns and never blocks a shutdown" || bad "systemd stop"

echo old > "${T}/ui/backend/database-assessment-platform"
bin() { cat "${T}/ui/backend/database-assessment-platform"; }
typed restart n BUILD=1 UNIT=1; [[ $? == 1 ]] && [[ "$(bin)" == old && ! -e "${T}/ui/backend/database-assessment-platform.new" ]] && ! has CALLED && ok "restart --build, 'n': old program kept, nothing restarted" || bad "restart --build n"
typed restart y BUILD=1 BUILD_OK=0 UNIT=1; [[ $? == 1 ]] && [[ "$(bin)" == old ]] && ! has CALLED && ok "restart --build: a failed build changes nothing" || bad "failed build"
typed restart y BUILD=1 UNIT=1 && [[ "$(bin)" == new ]] && has "CALLED systemctl restart runshore-stack.service" && ! has shutdown_stack && ok "restart --build, 'y': new program, through systemd" || bad "restart --build y"
plain restart REPLY_KIND=none && has "CALLED shutdown_stack" && has "CALLED startup_stack false" && ok "restart without the service: stop and start" || bad "restart without service"
plain restart REPLY_KIND=none UNIT=1 UNIT_DIR=/other/copy && has "CALLED shutdown_stack" && ! has "CALLED systemctl" && ok "a service for another copy is left alone" || bad "other copy"

echo; [[ "${FAILED}" == 0 ]] && echo "manage-stack job guard: all passed" || echo "manage-stack job guard: FAILED"
exit "${FAILED}"
