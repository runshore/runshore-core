#!/usr/bin/env bash
# runshore-v2-connect-open-v2.sh   (after runshore-v2-connect-web-access-v1.sh)
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-connect-open-v2.sh
#
# WHAT:
#   1. VM repo (source of truth):
#      - Connect: one "Open" button row for PMM, Splunk and New Relic. PMM/Splunk: Open
#        makes sure the tunnel is up (started again if stopped), then opens the tool.
#        New Relic: opens its web UI (US or EU).
#      - scripts/install/macos_lima.sh: Lima forwards every browser-facing port to the
#        same Mac port: PMM 18443, Splunk 18000, WordPress 8088, IDURAR 3000 + API 8888,
#        Django 8001, Customer Orders 8082.
#      Checks: python edits (exact text), gofmt, go vet, go test ./routes/, go build,
#      npm run build, bash -n. ANY failure -> every file restored, nothing else done.
#   2. Asks, then rebuilds the backend binary and restarts runshore-stack in the VM.
#   3. Mac: adds those ports to ~/.lima/runshore-linux/lima.yaml (backup + validate; a port
#      already used by another Mac program is skipped and reported), and opens tunnels for
#      them now so no VM restart is needed today.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/connect-open-v2"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/connect-open-v2-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -d "${PAYLOAD}" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
run "limactl list ${VM} --format '{{.Status}}'" | tee /tmp/rs-cov2-status
grep -q Running /tmp/rs-cov2-status || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
echo "VM repo: ${R}"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-cov2-${TS}"
run "tar czf - -C '${PAYLOAD}' . | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} && find ${VMP} -type f | sort'"

step "2. Apply and test in the VM (restores everything on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/connect-open-v2/${TS}"
EDITED="ui/backend/routes/connectioninfo.go ui/frontend/src/components/ConnectionInfoPanel.jsx scripts/install/macos_lima.sh"
NEW=""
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
echo "  -- new files: none"
for f in ${NEW}; do
  if [ -f "${f}" ] && cmp -s "${P}/${f}" "${f}"; then echo "    SKIP  ${f} (identical)"
  else mkdir -p "$(dirname "${f}")"; cp "${P}/${f}" "${f}"; echo "    OK    ${f}"; fi
done
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
echo "  -- checks"
run gofmt -w ui/backend/routes/connectioninfo.go || restore "gofmt failed"
run bash -n scripts/install/macos_lima.sh || restore "bash -n macos_lima.sh"
( cd ui/backend && run go vet ./routes/ ) || restore "go vet failed"
( cd ui/backend && run go test -count=1 ./routes/ ) || restore "go test failed"
( cd ui/backend && run go build -o /tmp/rs-cov2-build-check . ) || restore "go build failed"
rm -f /tmp/rs-cov2-build-check
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'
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
  echo "  Skipped. The new Open buttons appear after the next RunShore restart."
fi

step "4. Mac: Lima forwards every browser-facing port"
Y="${HOME}/.lima/${VM}/lima.yaml"
PORTS="18443 18000 8088 3000 8888 8001 8082"
ADD=""; TUNNEL=""; CLASH=""
for p in ${PORTS}; do
  owner=$(lsof -nP -iTCP:${p} -sTCP:LISTEN 2>/dev/null | awk 'NR==2{print $1}')
  if [ -n "${owner}" ] && [ "${owner}" != limactl ] && [ "${owner}" != ssh ]; then
    echo "  ${p}: CLASH - already used on the Mac by '${owner}', skipped (your program is not touched)"; CLASH="${CLASH} ${p}"; continue
  fi
  if grep -qE "^- guestPort: ${p}$" "${Y}"; then echo "  ${p}: already in lima.yaml"
  else
    echo "  ${p}: will be added"; ADD="${ADD} ${p}"
    [ -z "${owner}" ] && TUNNEL="${TUNNEL} ${p}"   # Lima only applies new ports at the next VM restart
  fi
done
if [ -n "${ADD}" ]; then
  run "cp -p '${Y}' '${Y}.bak-${TS}'"
  awk -v ports="${ADD}" '/^- guestPortRange:/ && !d {n=split(ports,a," "); for(i=1;i<=n;i++){print "- guestPort: " a[i]; print "  hostPort: " a[i]}; d=1} {print}' "${Y}.bak-${TS}" > "${Y}"
  run "diff '${Y}.bak-${TS}' '${Y}'"
  if limactl validate "${Y}" >/dev/null 2>&1; then echo "  limactl validate: OK (Lima uses it from the next VM restart)"
  else echo "  [FAIL] validate failed, restoring"; cp -p "${Y}.bak-${TS}" "${Y}"; fi
fi
if [ -n "${TUNNEL}" ]; then
  echo "  Tunnels until the next VM restart (then Lima takes over):"
  for p in ${TUNNEL}; do
    run "ssh -F ~/.lima/${VM}/ssh.config -f -N -o ExitOnForwardFailure=yes -L 127.0.0.1:${p}:127.0.0.1:${p} lima-${VM}" || echo "  [WARN] tunnel ${p} not started"
  done
fi
run "lsof -nP -sTCP:LISTEN $(for p in ${PORTS}; do printf -- '-iTCP:%s ' "$p"; done) | awk 'NR==1||/LISTEN/'"
[ -n "${CLASH}" ] && echo "  [ACTION] Port(s)${CLASH} are used by another Mac program: tell Claude which, to pick another port."

step "RESULT"
echo "  PASS. Connect > PMM / Splunk / New Relic > Open.  Apps panel > Open for WordPress, IDURAR, Django, Customer Orders."
echo "  Not committed. Backups: VM ${R}/logs/connect-open-v2/${TS}/ , Mac ${Y}.bak-${TS}"
finish 0
