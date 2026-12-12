#!/usr/bin/env bash
# runshore-v2-web-open-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-web-open-v1*.sh | head -1)"
#
# WHY : 12 Dec 04:07 PMM's Open gave "127.0.0.1 refused to connect". RunShore's PMM port forward had been
#       stopped by a backend restart (systemd stops every process the service started), and the Open button
#       opened the tab even though starting the forward failed. Links were also always 127.0.0.1, which only
#       works when the browser runs on the RunShore machine.
# WHAT (PMM and Splunk alike; New Relic is a cloud site and needs none of this):
#   A. Open shows the backend's error instead of a dead tab (Connect already did; Monitor's Open PMM and
#      Open Splunk now do too).
#   B. Started by the RunShore service, the port forward runs as its own systemd unit
#      (runshore-pmm-web-access / runshore-splunk-web-access), so a RunShore restart no longer stops it.
#      Started from a terminal it runs exactly as before. New: platform/lib/forward_unit.sh
#   C. Links use the host RunShore was opened on (127.0.0.1 or localhost: unchanged). For RunShore on its
#      own server, setting RUNSHORE_WEB_ACCESS_ADDRESS=0.0.0.0 lets other machines reach the forward;
#      unset (default) = this machine only, as before.
#   Checks in the VM: exact-text edits, bash -n, PMM web-access test (fake kubectl, spare port),
#   node --check, npm run build. ANY failure -> every file restored. No Go change: no backend rebuild.
#   Step 3 (asks first) proves B: RunShore starts the PMM forward, RunShore restarts, PMM still answers.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="${HOME}/runshore-v2-containerd"
PAYLOAD="${MAC_REPO}/tools/ui/payload/web-open-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/web-open-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
mac_code() { curl -k -s -o /dev/null -w '%{http_code}' --max-time 8 "$1" 2>/dev/null; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] && [ -f "${PAYLOAD}/platform/lib/forward_unit.sh" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-wo1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/web-open-v1/${TS}"
EDITED="observability/pmm/deploy/kubernetes/web_access.sh observability/splunk/lib/web_access.sh ui/frontend/src/services/hosts.js ui/frontend/src/components/ConnectionInfoPanel.jsx ui/frontend/src/components/observe/observeApi.js ui/frontend/src/components/observe/MonitorPanel.jsx"
NEW="platform/lib/forward_unit.sh"
run() { echo "  + $*"; "$@" 2>&1 | tail -25 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED}; do cp -p "${B}/${f}" "${R}/${f}" && echo "    restored ${f}"; done
  [ -f "${B}/.new" ] && rm -f "${R}/${NEW}" && echo "    removed new ${NEW}"
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"
for f in ${EDITED}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
[ -f "${NEW}" ] || : > "${B}/.new"
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" "${P}" || restore "edits failed"
chmod 755 "${NEW}"
echo "  -- checks"
for f in ${NEW} observability/pmm/deploy/kubernetes/web_access.sh observability/splunk/lib/web_access.sh; do
  bash -n "$f" || restore "bash -n ${f}"; echo "  + bash -n ${f}: OK"
done
# a spare port: the real PMM forward on 18443 is never touched
run env TEST_PORT=28443 bash observability/pmm/deploy/kubernetes/web_access_test.sh "${R}" || restore "PMM web-access test failed"
for f in ui/frontend/src/services/hosts.js ui/frontend/src/components/observe/observeApi.js; do
  cp "$f" "/tmp/rs-wo1-check.mjs"; node --check /tmp/rs-wo1-check.mjs || restore "node --check ${f}"; echo "  + node --check ${f}: OK"
done; rm -f /tmp/rs-wo1-check.mjs
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'; git status --short -- ${NEW} | sed 's/^/    /'
rm -rf "${P}"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "3. Prove it: a RunShore restart no longer stops PMM's forward"
echo "This does, in the VM:"
echo "  a. bash observability/pmm/deploy/kubernetes/web_access.sh stop    (PMM's page is down a few seconds)"
echo "  b. curl -X POST http://127.0.0.1:8080/api/v1/pmm/web-access       (RunShore starts it, as Open does)"
echo "  c. systemctl status runshore-pmm-web-access                        (now its own unit)"
echo "  d. sudo systemctl restart runshore-stack.service                   (RunShore away about 30 seconds)"
echo "  e. from the Mac: curl https://127.0.0.1:18443/graph/login          (must still answer)"
read -r -p "Run the proof now? (Type y and Enter. Do not paste other commands while this waits.) " A
if [ "${A}" = "y" ]; then
  limactl shell ${VM} -- bash -l -s -- "${R}" <<'VMPROOF'
set -u
cd "$1" || exit 1
run() { echo "  + $*"; "$@" 2>&1 | tail -12 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
run bash observability/pmm/deploy/kubernetes/web_access.sh stop
echo "  + curl -X POST http://127.0.0.1:8080/api/v1/pmm/web-access"
curl -s --max-time 60 -X POST http://127.0.0.1:8080/api/v1/pmm/web-access | sed 's/^/      /'; echo
run systemctl --no-pager status runshore-pmm-web-access
run sudo -n systemctl restart runshore-stack.service
for i in $(seq 1 30); do
  b=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:8080/ 2>/dev/null)
  u=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:5173/ 2>/dev/null)
  [ "$u" = 200 ] && [ "$b" != 000 ] && break; sleep 2
done
echo "  backend :8080 -> HTTP ${b}   UI :5173 -> HTTP ${u}"
run systemctl is-active runshore-pmm-web-access
VMPROOF
  sleep 3
  C=$(mac_code "https://127.0.0.1:18443/graph/login")
  echo "  + (Mac) curl -k https://127.0.0.1:18443/graph/login -> HTTP ${C:-none}"
  case "${C}" in 200|30*) PROOF=PASS ;; *) PROOF=FAIL ;; esac
else
  PROOF=SKIPPED; echo "  Skipped."
fi

step "RESULT"
echo "  Edits and checks: PASS.  Restart proof: ${PROOF}"
echo "  Reload RunShore (Cmd+R). Open PMM / Open Splunk now show an error if the forward cannot start."
[ "${PROOF}" = FAIL ] && echo "  The proof failed: paste this back. To get PMM's page now: bash observability/pmm/deploy/kubernetes/web_access.sh start (in the VM)."
echo "  Not committed. Backup: VM ${R}/logs/web-open-v1/${TS}/"
finish 0
