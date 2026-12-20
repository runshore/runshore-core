#!/usr/bin/env bash
# runshore-v2-sync-via-mac-20261210.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop's
#               WSL (ssh runshore-laptop -> wsl.exe) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-sync-via-mac-20261210.sh
#
# WHY : the Lima VM cannot push to GitHub (no GitHub SSH host key/key there). As before:
#       commits are made in Lima, the Mac pushes, Windows pulls.
# WHAT: 1. Lima: the commits not yet on GitHub go into one git bundle file.
#       2. Mac: checks the bundle, fast-forwards work/containerd-runtime to it (untracked tools/ui
#          copies of the same files are moved aside first, then compared).
#       3. Asks, then the Mac pushes to GitHub.
#       4. Lima: its record of GitHub is set to the pushed commit (no more "ahead").
#       5. Windows WSL: fast-forward pull.
#   Fast-forward only: nothing is merged, rebased or reset. Other local changes are left alone.
#   Idempotent: when nothing is left to carry, it says so and only does the pulls.
set -u
VM=runshore-linux
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
BRANCH=work/containerd-runtime
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/sync-via-mac-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
RS_LOCAL_ENV="${MAC_REPO}/local/machines.env"; [ -f "${RS_LOCAL_ENV}" ] && . "${RS_LOCAL_ENV}"
WUSER="${RS_WIN_USER:-}"
winrun() {  # same pattern as tools/repo-sync.sh: the script travels base64-encoded
  local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
    "wsl.exe -d ${DISTRO} ${WUSER:+--user ${WUSER}} --exec /bin/bash -lc \"echo ${b} | base64 -d | bash -s\"" 2>/dev/null | tr -d '\r\000'
  return ${PIPESTATUS[0]}
}
TOOLS="tools/ui/runshore-v2-connect-web-access-v1.sh tools/ui/payload/connect-web-access-v1 tools/ui/runshore-v2-connect-open-v2.sh tools/ui/payload/connect-open-v2 tools/ui/runshore-v2-local-capacity-wording-v1.sh tools/ui/payload/local-capacity-wording-v1 tools/ui/runshore-v2-demo-monitor-v1.sh tools/ui/payload/demo-monitor-v1 tools/ui/runshore-v2-commit-sync-20261210.sh"

[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"

step "1. Lima: commits not yet on GitHub"
run "limactl shell ${VM} -- bash -lc 'cd ${R} && git status -sb | head -1 && git log --oneline origin/${BRANCH}..HEAD'"
LIMA_HEAD=$(limactl shell ${VM} -- bash -lc "cd ${R} && git rev-parse HEAD")
AHEAD=$(limactl shell ${VM} -- bash -lc "cd ${R} && git rev-list --count origin/${BRANCH}..HEAD")
echo "  Lima HEAD ${LIMA_HEAD:0:7}, ahead ${AHEAD}"

if [ "${AHEAD}" -gt 0 ]; then
  BUNDLE_VM="/tmp/rs-sync-${TS}.bundle"; BUNDLE_MAC="${MAC_REPO}/logs/ui/rs-sync-${TS}.bundle"
  run "limactl shell ${VM} -- bash -lc 'cd ${R} && git bundle create ${BUNDLE_VM} origin/${BRANCH}..HEAD 2>&1 | tail -2'"
  run "limactl shell ${VM} -- cat ${BUNDLE_VM} > '${BUNDLE_MAC}'"
  run "ls -l '${BUNDLE_MAC}'"

  step "2. Mac: check the bundle and fast-forward"
  cd "${MAC_REPO}" || finish 1
  run "git bundle verify '${BUNDLE_MAC}' 2>&1 | tail -2" || { echo "[FAIL] bundle check failed. Nothing changed."; finish 1; }
  run "git fetch origin" || { echo "[FAIL] Mac cannot reach GitHub. Nothing changed."; finish 1; }
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/${BRANCH})" ] || { echo "[FAIL] the Mac is not at origin/${BRANCH} (it has its own commits or is behind). Nothing changed."; run "git status -sb | head -1"; finish 1; }
  AWAY="${MAC_REPO}/logs/sync-via-mac-${TS}/mac-untracked"
  for p in ${TOOLS}; do
    if [ -e "$p" ] && [ -z "$(git ls-files -- "$p")" ]; then
      mkdir -p "${AWAY}/$(dirname "$p")"; mv "$p" "${AWAY}/$p"; echo "  moved aside (untracked copy): $p"
    fi
  done
  run "git fetch '${BUNDLE_MAC}' HEAD" || { echo "[FAIL] fetch from bundle failed. Moved-aside copies: ${AWAY}"; finish 1; }
  run "git merge --ff-only ${LIMA_HEAD}" || { echo "[FAIL] fast-forward failed. Moved-aside copies: ${AWAY}"; finish 1; }
  same=1; for p in ${TOOLS}; do [ -e "${AWAY}/$p" ] && { diff -rq "${AWAY}/$p" "$p" >/dev/null || { echo "  DIFFERS: $p"; same=0; }; }; done
  [ $same = 1 ] && echo "  committed tools/ui files are identical to the moved-aside copies (kept in ${AWAY})"
  run "git log --oneline -4"

  step "3. Mac: push to GitHub"
  read -r -p "Push these ${AHEAD} commits to GitHub (runshore/runshore-v2-containerd, ${BRANCH})? (Type y and Enter. Do not paste other commands while this waits.) " A
  [ "${A}" = "y" ] || { echo "Stopped. The Mac has the commits locally; nothing pushed."; finish 0; }
  run "git push origin ${BRANCH}" || { echo "[FAIL] push from the Mac failed."; finish 1; }
else
  echo "  Nothing to carry: Lima has no commits that GitHub lacks."
  cd "${MAC_REPO}" || finish 1
  run "git fetch origin" && run "git merge --ff-only origin/${BRANCH}" || echo "  [WARN] Mac could not fast-forward"
fi

step "4. Lima: record that GitHub now has these commits"
PUSHED=$(cd "${MAC_REPO}" && git rev-parse origin/${BRANCH})
if [ "${PUSHED}" = "${LIMA_HEAD}" ]; then
  run "limactl shell ${VM} -- bash -lc 'cd ${R} && git update-ref refs/remotes/origin/${BRANCH} ${LIMA_HEAD} && git status -sb | head -1'"
else
  echo "  GitHub is at ${PUSHED:0:7}, Lima at ${LIMA_HEAD:0:7}: Lima's record left unchanged."
fi

step "5. Windows WSL: fast-forward pull"
winrun "cd ~/runshore-v2-containerd || exit 3
git rev-parse --git-dir >/dev/null 2>&1 || { echo NOT_A_GIT_CHECKOUT; exit 4; }
echo '+ git fetch origin'; git fetch origin || exit 5
echo '+ git merge --ff-only origin/${BRANCH}'; git merge --ff-only origin/${BRANCH} || exit 6
git log -4 --oneline
echo '--- Windows local changes still in place (left alone):'; git status --short | grep -v '^??' | head" | sed 's/^/  /'
rc=${PIPESTATUS[0]}
[ $rc -eq 0 ] || echo "  [WARN] Windows pull did not complete (code ${rc}). Rerun this script later: it only does the pulls."

step "RESULT"
echo "  GitHub ${BRANCH}: $(cd "${MAC_REPO}" && git log -1 --oneline origin/${BRANCH})"
echo "  Lima, Mac and Windows: on that commit where reachable. Other local changes were left alone."
finish 0
