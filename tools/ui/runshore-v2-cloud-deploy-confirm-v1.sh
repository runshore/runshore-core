#!/usr/bin/env bash
# runshore-v2-cloud-deploy-confirm-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-cloud-deploy-confirm-v1.sh
#
# WHAT: any Deploy on a cloud scope now asks you to type the cloud's name (AWS, AZURE or GCP, any case)
#       first, to prevent accidental cloud deployments. Wrong word or Cancel: nothing is deployed.
#       Local scopes are not asked. Destroy keeps its existing yes/no confirm.
#   1. New ui/frontend/src/components/shared/cloudDeployConfirm.js: the one shared check.
#   2. App.jsx: the platform Deploy (Platform bar and the deploy-first gate) uses it.
#   3. usePipeline.js: database and observability Deploy (Confirm Action) use it; the window stays open.
#   Frontend only. Checks in the VM: exact-text edits, npm run build. ANY failure -> files restored, new file removed.
#   No restart needed: the running UI reloads the change by itself.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cloud-deploy-confirm-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cloud-deploy-confirm-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline && git status --short ui/frontend/src | head'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-cdc1-${TS}"
run "COPYFILE_DISABLE=1 tar czf - -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/cloud-deploy-confirm-v1/${TS}"
EDITED="ui/frontend/src/App.jsx ui/frontend/src/hooks/usePipeline.js"
NEW="ui/frontend/src/components/shared/cloudDeployConfirm.js"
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
echo "  -- new file"
for f in ${NEW}; do
  if [ -f "${f}" ] && cmp -s "${P}/${f}" "${f}"; then echo "    SKIP  ${f} (identical)"
  else mkdir -p "$(dirname "${f}")"; cp "${P}/${f}" "${f}"; echo "    OK    ${f}"; fi
done
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
echo "  -- checks"
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'
git status --short -- ${NEW} | sed 's/^/    /'
rm -rf "${P}"
echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "RESULT"
echo "  PASS. Reload RunShore (Cmd+R). On AWS, Azure or GCP, Deploy (platform, database or monitoring tool)"
echo "  now asks you to type AWS, AZURE or GCP. Kubernetes (local) deploys are not asked."
echo "  Not committed. Backup: VM ${R}/logs/cloud-deploy-confirm-v1/${TS}/"
finish 0
