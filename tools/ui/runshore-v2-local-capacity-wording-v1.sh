#!/usr/bin/env bash
# runshore-v2-local-capacity-wording-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-local-capacity-wording-v1.sh
#
# WHAT: the deploy capacity warning ("Local cluster: one at a time recommended") said
#       "Minikube size" and "given Minikube more CPUs" on the K3s/containerd edition.
#       Neutral wording, right on every edition:
#         - ui/frontend/src/components/PipelineModal.jsx: "Cluster size", "given the cluster more CPUs"
#         - shared/config/local_capacity.json: tested_baseline without Minikube or the Mac
#       In the VM repo (source of truth). Checks: exact-text edits, JSON valid, npm run build.
#       ANY failure -> both files restored. Then asks before restarting runshore-stack.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/local-capacity-wording-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/local-capacity-wording-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
echo "VM repo: ${R}"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-lcw-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' edits.py | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; ls ${VMP}'"

step "2. Apply and check in the VM (restores both files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/local-capacity-wording-v1/${TS}"
FILES="ui/frontend/src/components/PipelineModal.jsx shared/config/local_capacity.json"
run() { echo "  + $*"; "$@" 2>&1 | tail -15 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() { echo "  [RESTORE] $1"; for f in ${FILES}; do cp -p "${B}/${f}" "${R}/${f}"; echo "    restored ${f}"; done; echo "RESULT=FAIL"; exit 1; }
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
for f in ${FILES}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
echo "  Backup: ${B}"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
run python3 -c "import json; json.load(open('shared/config/local_capacity.json')); print('JSON valid')" || restore "JSON invalid"
if grep -qi minikube ui/frontend/src/components/PipelineModal.jsx; then restore "Minikube still in PipelineModal.jsx"; fi
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff -- ${FILES} | sed 's/^/    /'
rm -rf "${P}"
echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "3. Restart RunShore in the VM so the new wording shows"
echo "runshore-stack.service restarts; RunShore is unavailable for about 30 seconds. No backend rebuild is needed."
read -r -p "Restart now? (Type y and Enter. Do not paste other commands while this waits.) " A
if [ "${A}" = "y" ]; then
  limactl shell ${VM} -- bash -l -c '
    echo "  + sudo -n systemctl restart runshore-stack.service"; sudo -n systemctl restart runshore-stack.service || exit 1
    for i in $(seq 1 30); do u=$(curl -s -o /dev/null -w "%{http_code}" --max-time 2 http://127.0.0.1:5173/); [ "$u" = 200 ] && break; sleep 2; done
    echo "  UI :5173 -> HTTP $u"'
else
  echo "  Skipped. The new wording shows after the next RunShore restart."
fi

step "RESULT"
echo "  PASS. Deploy PMM, New Relic or Splunk with something already running: the warning now says 'Cluster size'."
echo "  Not committed. Backup: VM ${R}/logs/local-capacity-wording-v1/${TS}/"
finish 0
