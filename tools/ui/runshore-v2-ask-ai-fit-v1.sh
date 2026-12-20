#!/usr/bin/env bash
# runshore-v2-ask-ai-fit-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-ask-ai-fit-v1.sh
#
# WHAT: the Ask AI tab did not fit its panel: the text box and Send button were cut off at the bottom.
#   1. DiscoveryPanel.jsx: for Ask AI the feed area is a column (min 320px) that does not scroll itself.
#   2. AskAiTab.jsx: the tab fills that area; the conversation scrolls on its own; text box 5 -> 3 lines.
#   Frontend only. Checks in the VM: exact-text edits, npm run build. ANY failure -> files restored.
#   No restart needed: the running UI reloads the change by itself.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PAYLOAD="${MAC_REPO}/tools/ui/payload/ask-ai-fit-v1"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/ask-ai-fit-v1-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git rev-parse --abbrev-ref HEAD && git log -1 --oneline'" || { echo "[FAIL] VM repo not found"; finish 1; }

step "1. Copy the payload into the VM"
VMP="/tmp/rs-aaf1-${TS}"
run "tar czf - --no-xattrs -C '${PAYLOAD}' . 2>/dev/null | limactl shell ${VM} -- bash -c 'mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null; find ${VMP} -type f | sort'"

step "2. Apply and check in the VM (restores the files on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"
B="${R}/logs/ask-ai-fit-v1/${TS}"
EDITED="ui/frontend/src/components/AskAiTab.jsx ui/frontend/src/components/DiscoveryPanel.jsx"
run() { echo "  + $*"; "$@" 2>&1 | tail -25 | sed 's/^/      /'; return "${PIPESTATUS[0]}"; }
restore() {
  echo "  [RESTORE] $1"
  for f in ${EDITED}; do cp -p "${B}/${f}" "${R}/${f}" && echo "    restored ${f}"; done
  echo "RESULT=FAIL"; exit 1
}
cd "${R}" || { echo "RESULT=FAIL repo"; exit 1; }
echo "  Backup: ${B}"
for f in ${EDITED}; do mkdir -p "${B}/$(dirname "${f}")"; cp -p "${f}" "${B}/${f}"; done
echo "  -- exact-text edits"
run python3 "${P}/edits.py" "${R}" || restore "edits failed"
echo "  -- checks"
( cd ui/frontend && run npm run build ) || restore "npm run build failed"
echo "  -- changes"
git --no-pager diff --stat -- ${EDITED} | sed 's/^/    /'
rm -rf "${P}"
echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo; echo "[FAIL] VM step failed. Files were restored. Nothing else was done."; finish 1; }

step "RESULT"
echo "  PASS. Reload RunShore (Cmd+R) and open Ask AI: the text box and Send sit at the bottom of the panel,"
echo "  and long answers scroll above them."
echo "  Not committed. Backup: VM ${R}/logs/ask-ai-fit-v1/${TS}/"
finish 0
