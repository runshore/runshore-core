#!/usr/bin/env bash
# runshore-v2-demo-monitor-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-demo-monitor-v1.sh
#
# WHAT: DEMO > Monitor showed "Not available yet" and 0/0 tools for demo databases, and the
#       Activity feed was squeezed with the diagnostics toolbar drawn over the log.
#   1. Backend: Monitor answers for demo databases from the registration discovery that
#      Platform status already uses (PMM / New Relic / Splunk, each on its own evidence;
#      PMM + SAP ASE shown as not supported). New ui/backend/routes/demo_db_monitor.go (+ tests),
#      4 lines in observe_customer_databases.go. Read-only: nothing is registered or changed.
#   2. DiagnosticsView.jsx: the sticky toolbar gets the feed's solid background (#1C1F27).
#   3. App.jsx: the DEMO feed's minimum height 120px -> 280px.
#   Checks in the VM: exact-text edits, gofmt, go vet, go test ./routes/, go build, npm run build.
#   ANY failure -> every file restored, new files removed, nothing else done.
#   Then asks before rebuilding the backend and restarting runshore-stack.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/demo-monitor-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/demo-monitor-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -d "${PAYLOAD}" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
run "limactl list ${VM} --format '{{.Status}}'" | tee /tmp/rs-dm1-status
grep -q Running /tmp/rs-dm1-status || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
echo "VM repo: ${R}"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-dm1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} && find ${VMP} -type f | sort'"

step "2. Apply and test in the VM (restores everything on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/demo-monitor-v1/${TS}"
EDITED="ui/backend/routes/observe_customer_databases.go ui/frontend/src/components/DiagnosticsView.jsx ui/frontend/src/App.jsx"
NEW="ui/backend/routes/demo_db_monitor.go ui/backend/routes/demo_db_monitor_test.go"
run() { echo "  + $*"; "$@" 2>&1 | tail -25 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED} ${NEW}; do
    if [ -f "${B}/${f}" ]; then cp -p "${B}/${f}" "${R}/${f}"; echo "    restored ${f}"
    elif [ -f "${B}/.new/${f//\//_}" ]; then rm -f "${R}/${f}"; echo "    removed new ${f}"; fi
  done
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"
mkdir -p "${B}/.new"
for f in ${EDITED} ${NEW}; do
  if [ -f "${f}" ]; then mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"
  else : > "${B}/.new/${f//\//_}"; fi
done
echo "  -- new files"
for f in ${NEW}; do
  if [ -f "${f}" ] && cmp -s "${P}/${f}" "${f}"; then echo "    SKIP  ${f} (identical)"
  else mkdir -p "$(dirname "${f}")"; cp "${P}/${f}" "${f}"; echo "    OK    ${f}"; fi
done
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
echo "  -- checks"
run gofmt -w ui/backend/routes/observe_customer_databases.go ui/backend/routes/demo_db_monitor.go ui/backend/routes/demo_db_monitor_test.go || restore "gofmt failed"
( cd ui/backend && run go vet ./routes/ ) || restore "go vet failed"
( cd ui/backend && run go test -count=1 ./routes/ ) || restore "go test failed"
( cd ui/backend && run go build -o /tmp/rs-dm1-build-check . ) || restore "go build failed"
rm -f /tmp/rs-dm1-build-check
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'
git status --short -- ${NEW} | sed 's/^/    /'
rm -rf "${P}"
echo "RESULT=PASS"
VMSCRIPT
RC=$?
[ ${RC} -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "3. Rebuild the backend and restart RunShore in the VM"
echo "The backend binary is rebuilt (old one kept as .bak-${TS}) and runshore-stack.service restarts."
echo "RunShore is unavailable for about 30 seconds."
read -r -p "Rebuild and restart now? (Type y and Enter. Do not paste other commands while this waits.) " A
if [ "${A}" = "y" ]; then
  limactl shell ${VM} -- bash -l -s -- "${R}" "${TS}" <<'VMRESTART'
set -u
R="$1"; TS="$2"; cd "$R/ui/backend" || exit 1
run() { echo "  + $*"; "$@" 2>&1 | tail -10 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
run go build -o database-assessment-platform.new . || { echo "  [FAIL] build failed, running binary unchanged"; exit 1; }
[ -f database-assessment-platform ] && run cp -p database-assessment-platform "database-assessment-platform.bak-${TS}"
run mv database-assessment-platform.new database-assessment-platform
if systemctl list-unit-files runshore-stack.service >/dev/null 2>&1; then
  run sudo -n systemctl restart runshore-stack.service || exit 1
else
  echo "  [WARN] runshore-stack.service not found: restart RunShore in the VM the usual way"; exit 0
fi
for i in $(seq 1 30); do
  b=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:8080/ 2>/dev/null)
  u=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:5173/ 2>/dev/null)
  [ "$u" = 200 ] && [ "$b" != 000 ] && break; sleep 2
done
echo "  backend :8080 -> HTTP ${b}   UI :5173 -> HTTP ${u}"
VMRESTART
else
  echo "  Skipped. The fix shows after the next RunShore restart."
fi

step "RESULT"
echo "  PASS. Reload RunShore: DEMO > Monitor > Check all databases shows each tool as Registered / Not registered / Not supported."
echo "  Not committed. Backup: VM ${R}/logs/demo-monitor-v1/${TS}/"
finish 0
