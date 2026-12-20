#!/usr/bin/env bash
# runshore-v2-reg-apps-v1.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (runshore-linux) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-reg-apps-v1*.sh | head -1)"
#
# WHY : 12 Dec 06:20-06:27: the blue > next to P N S goes; Register... goes in the row menu under Test connection;
#       the Registration panel should look like DEMO's Apps panel; the tidy-up applies to every workspace.
# WHAT: ui/frontend/src/components/shared/ObsRegistration.jsx and observe/CustomerDatabasesPanel.jsx:
#   1. P N S is status only in Customer, Inhouse and DEMO (no >, not clickable).
#   2. Every row has the ⋯ menu with Register... under Test connection (DEMO rows: Register... only;
#      deploy and destroy stay in Choose database).
#   3. Registration panel, one database: a card per tool like Apps (one open at a time; closed = summary;
#      open = tool running -> connection tested -> registered, and Tool: Start Stop / Registration: Register
#      Unregister Test). Several databases keep tick + Apply. Results go to the Activity feed.
#   Checks in the VM: exact-text edits, npm run build. Any failure restores both files. No backend change.
# Idempotent. No git commit (you approve that separately).
set -u
VM=runshore-linux
MAC_REPO="${HOME}/runshore-v2-containerd"
PAYLOAD="${MAC_REPO}/tools/ui/payload/reg-apps-v1"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/reg-apps-v1-${TS}.log"; exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

step "0. Checks (Mac)"
[ -f "${PAYLOAD}/edits.py" ] || { echo "[FAIL] payload missing: ${PAYLOAD}"; finish 1; }
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
R="$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')/runshore-v2-containerd"
echo "+ limactl shell ${VM} -- git -C ${R} log -1 --oneline"; limactl shell ${VM} -- git -C "${R}" log -1 --oneline

step "1. Copy the payload into the VM"
VMP="/tmp/rs-rga1-${TS}"
echo "+ tar (payload) | limactl shell ${VM} -- tar xzf - -C ${VMP}"
COPYFILE_DISABLE=1 tar czf - -C "${PAYLOAD}" . 2>/dev/null | limactl shell ${VM} -- bash -c "mkdir -p ${VMP} && tar xzf - -C ${VMP} 2>/dev/null"

step "2. Apply and check in the VM (restores the file on any failure)"
limactl shell ${VM} -- bash -l -s -- "${R}" "${VMP}" "${TS}" <<'VMSCRIPT'
set -u
R="$1"; P="$2"; TS="$3"; cd "$R" || { echo "RESULT=FAIL repo"; exit 1; }
FILES="ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx ui/frontend/src/components/shared/ObsRegistration.jsx"
B="logs/reg-apps-v1/${TS}"; for F in $FILES; do mkdir -p "$B/$(dirname "$F")"; cp -p "$F" "$B/$F"; done; echo "  Backup: ${R}/${B}"
restore() { echo "  [RESTORE] $1"; for F in $FILES; do cp -p "$B/$F" "$F"; done; echo "RESULT=FAIL"; exit 1; }
echo "  + python3 edits.py ${R}"; python3 "$P/edits.py" "$R" || restore "edit failed"
echo "  + npm run build"; ( cd ui/frontend && npm run build 2>&1 | tail -6 | sed 's/^/      /'; exit "${PIPESTATUS[0]}" ) || restore "npm run build failed"
git --no-pager diff --stat -- $FILES | sed 's/^/    /'
rm -rf "$P"; echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo "[FAIL] VM step failed. The file was restored."; finish 1; }

step "RESULT"
echo "  PASS. Hard reload RunShore (Cmd+Shift+R): ⋯ > Register... opens the new Registration panel (every workspace)."
echo "  Not committed. Backup: VM ${R}/logs/reg-apps-v1/${TS}/"
finish 0
