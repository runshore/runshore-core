#!/usr/bin/env bash
# runshore-v2-connect-web-access-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-connect-web-access-v1.sh
#
# WHAT: Connect gets the same "Open" button for PMM, Splunk and New Relic.
#   1. VM repo (source of truth):
#      - One Open row for all three tools. PMM/Splunk: Open makes sure the tunnel is up
#        (started again if stopped), then opens the tool. New Relic: opens its web UI.
#        New: POST /api/v1/splunk/web-access + observability/splunk/deploy/kubernetes/web_access.sh
#      - scripts/install/macos_lima.sh forwards 18443 (PMM) and 18000 (Splunk) to the Mac
#        for new VMs, and adds them to an existing VM.
#      Checks: python edits (exact text), gofmt, go vet, go test ./routes/, go build,
#      npm run build, bash -n. ANY failure -> every file restored, nothing else done.
#   2. Asks, then rebuilds the backend binary and restarts runshore-stack in the VM.
#   3. Mac: adds 18000 to ~/.lima/runshore-linux/lima.yaml (backup + validate), and opens a
#      tunnel for 18000 now so no VM restart is needed today.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/connect-web-access-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/connect-web-access-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -d "${PAYLOAD}" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
run "limactl list ${VM} --format '{{.Status}}'" | tee /tmp/rs-cwa-status
grep -q Running /tmp/rs-cwa-status || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
echo "VM repo: ${R}"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-cwa-${TS}"
run "tar czf - -C '${PAYLOAD}' . | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} && find ${VMP} -type f | sort'"

step "2. Apply and test in the VM (restores everything on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/connect-web-access/${TS}"
EDITED="ui/backend/routes/register.go ui/backend/routes/connectioninfo.go ui/frontend/src/components/ConnectionInfoPanel.jsx scripts/install/macos_lima.sh"
NEW="observability/splunk/deploy/kubernetes/web_access.sh ui/backend/routes/splunk_web_access.go ui/backend/routes/splunk_web_access_test.go"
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
chmod +x observability/splunk/deploy/kubernetes/web_access.sh
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
echo "  -- checks"
run gofmt -w ui/backend/routes/connectioninfo.go ui/backend/routes/register.go ui/backend/routes/splunk_web_access.go ui/backend/routes/splunk_web_access_test.go || restore "gofmt failed"
run bash -n observability/splunk/deploy/kubernetes/web_access.sh || restore "bash -n web_access.sh"
run bash -n scripts/install/macos_lima.sh || restore "bash -n macos_lima.sh"
( cd ui/backend && run go vet ./routes/ ) || restore "go vet failed"
( cd ui/backend && run go test -count=1 ./routes/ ) || restore "go test failed"
( cd ui/backend && run go build -o /tmp/rs-cwa-build-check . ) || restore "go build failed"
rm -f /tmp/rs-cwa-build-check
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
  echo "  Skipped. The new Splunk button appears after the next RunShore restart."
fi

step "4. Mac: Lima forwards 18000 (Splunk) like 18443 (PMM)"
Y="${HOME}/.lima/${VM}/lima.yaml"
if grep -qE '^- guestPort: 18000$' "${Y}"; then
  echo "  18000 already in ${Y}"
else
  run "cp -p '${Y}' '${Y}.bak-${TS}'"
  awk '/^- guestPortRange:/ && !d {print "- guestPort: 18000"; print "  hostPort: 18000"; d=1} {print}' "${Y}.bak-${TS}" > "${Y}"
  run "diff '${Y}.bak-${TS}' '${Y}'"
  if limactl validate "${Y}" >/dev/null 2>&1; then echo "  limactl validate: OK (applies at the next VM restart)"
  else echo "  [FAIL] validate failed, restoring"; cp -p "${Y}.bak-${TS}" "${Y}"; fi
fi
if lsof -nP -iTCP:18000 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "  Mac port 18000 already listening"
else
  echo "  Opening a tunnel for 18000 until the next VM restart (then Lima takes over):"
  run "ssh -F ~/.lima/${VM}/ssh.config -f -N -o ExitOnForwardFailure=yes -L 127.0.0.1:18000:127.0.0.1:18000 lima-${VM}"
fi
run "lsof -nP -iTCP:18443 -iTCP:18000 -sTCP:LISTEN | awk 'NR==1||/LISTEN/'"

step "RESULT"
echo "  PASS. In RunShore: Connect > PMM / Splunk / New Relic > Open"
echo "  Not committed. Backups: VM ${R}/logs/connect-web-access/${TS}/ , Mac ${Y}.bak-${TS}"
finish 0
