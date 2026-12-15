#!/usr/bin/env bash
# runshore-v2-cdb-actions-dots-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-cdb-actions-dots-v1*.sh | head -1)"
#
# WHY : 12 Dec 06:07: in Inhouse databases the Actions menu overlapped the Observability S button (the menu
#       grew to its longest option, "Change password..."). 05:31: a pasted log was cut silently to 200 characters
#       and stored as wilco-mysql's password.
# WHAT: ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx only (Customer and Inhouse share it):
#   1. Both Actions menus fit their column (width 100%, at most 116 px).
#   2. Change password refuses more than 200 characters or line breaks, with a hint, instead of cutting;
#      under the field it shows the number of characters typed (48 for the customer site), never the value.
#   3. 06:11 redesign: the row menu reads "⋯" (the column is already headed Actions), no down arrow; while an
#      action runs it widens to name it ("Testing..."). Both row menus (customer records, Inhouse copies).
#   Checks in the VM: exact-text edits, npm run build. Any failure restores the file. No backend change:
#   no rebuild or restart; reload the page.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="${HOME}/runshore-v2-containerd"
PAYLOAD="${MAC_REPO}/tools/ui/payload/cdb-ui-fixes-v1"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/cdb-actions-dots-v1-${TS}.log"; exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
R="$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')/runshore-v2-containerd"
echo "+ limactl shell ${VM} -- git -C ${R} log -1 --oneline"; limactl shell ${VM} -- git -C "${R}" log -1 --oneline

step "1. Copy the payload into the VM"
VMP="/tmp/rs-cuf1-${TS}"
echo "+ tar (payload) | limactl shell ${VM} -- tar xzf - -C ${VMP}"
COPYFILE_DISABLE=1 tar czf - -C "${PAYLOAD}" . 2>/dev/null | limactl shell ${VM} -- bash -c "mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null"

step "2. Apply and check in the VM (restores the file on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"; cd "$R" || { echo "RESULT=FAIL repo"; exit 1; }
F=ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx
B="logs/cdb-actions-dots-v1/${TS}"; mkdir -p "$B/$(dirname "$F")"; cp -p "$F" "$B/$F"; echo "  Backup: ${R}/${B}"
restore() { echo "  [RESTORE] $1"; cp -p "$B/$F" "$F"; echo "RESULT=FAIL"; exit 1; }
echo "  + python3 edits.py ${R}   (1-2)"; python3 "$P/edits.py" "$R" || restore "edit failed"
echo "  + python3 edits2.py ${R}  (3: the ⋯ menu)"; python3 "$P/edits2.py" "$R" || restore "edit failed"
echo "  + npm run build"; ( cd ui/frontend && npm run build 2>&1 | tail -6 | sed 's/^/      /'; exit "${PIPESTATUS[0]}" ) || restore "npm run build failed"
git --no-pager diff --stat -- "$F" | sed 's/^/    /'
rm -rf "$P"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo "[FAIL] VM step failed. The file was restored."; finish 1; }

step "RESULT"
echo "  PASS. Reload RunShore (Cmd+R): each row has a ⋯ menu under Actions; Change password shows the length typed."
echo "  Not committed. Backup: VM ${R}/logs/cdb-actions-dots-v1/${TS}/"
finish 0
