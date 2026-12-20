#!/usr/bin/env bash
# runshore-v2-commit-sync-20261210.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop's
#               WSL (ssh runshore-laptop -> wsl.exe) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-commit-sync-20261210.sh
#
# WHAT: commits today's three changes in the Lima VM repo (source of truth), pushes
#       work/containerd-runtime to GitHub, then the Mac and Windows WSL checkouts pull it.
#   Commit 1  Connect: one Open button for PMM, Splunk and New Relic; Lima forwards tool and app ports
#   Commit 2  Capacity warning: neutral cluster wording (no Minikube)
#   Commit 3  DEMO Monitor works for demo databases; readable Activity feed
#   Each commit names its files explicitly (never git add -A): other local work is left alone.
#   Author: RunShore <linick@runshore.co.uk>. Idempotent: a commit with nothing to add is skipped.
#   Asks before pushing. Pulls are fast-forward only: nothing is merged, rebased or reset.
set -u
VM=runshore-linux
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
BRANCH=work/containerd-runtime
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/commit-sync-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }

TOOLS="tools/ui/runshore-v2-connect-web-access-v1.sh tools/ui/payload/connect-web-access-v1
tools/ui/runshore-v2-connect-open-v2.sh tools/ui/payload/connect-open-v2
tools/ui/runshore-v2-local-capacity-wording-v1.sh tools/ui/payload/local-capacity-wording-v1
tools/ui/runshore-v2-demo-monitor-v1.sh tools/ui/payload/demo-monitor-v1
tools/ui/runshore-v2-commit-sync-20261210.sh"
TOOLS=$(echo ${TOOLS})

# Windows WSL: same pattern as tools/repo-sync.sh (the script travels base64-encoded; no quoting surprises)
RS_LOCAL_ENV="${MAC_REPO}/local/machines.env"; [ -f "${RS_LOCAL_ENV}" ] && . "${RS_LOCAL_ENV}"
WUSER="${RS_WIN_USER:-}"
winrun() {
  local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
    "wsl.exe -d ${DISTRO} ${WUSER:+--user ${WUSER}} --exec /bin/bash -lc \"echo ${b} | base64 -d | bash -s\"" 2>/dev/null | tr -d '\r\000'
  return ${PIPESTATUS[0]}
}

step "0. Where each copy stands"
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"')
R="${GH}/runshore-v2-containerd"
echo "--- Lima VM: ${R}"
limactl shell ${VM} -- bash -lc "cd ${R} && git status -sb | head -1 && git log -1 --oneline" | sed 's/^/  /'
echo "--- Mac: ${MAC_REPO}"
(cd "${MAC_REPO}" && git status -sb | head -1 && git log -1 --oneline) | sed 's/^/  /'
echo "--- Windows WSL (${WIN} / ${DISTRO})"
winrun 'cd ~/runshore-v2-containerd 2>/dev/null && git status -sb | head -1 && git log -1 --oneline || echo NOT_A_GIT_CHECKOUT' | sed 's/^/  /'
[ "${PIPESTATUS[0]}" -eq 0 ] || echo "  (laptop not reachable now: it is pulled at the end, or later)"

step "1. Copy the tools/ui scripts into the Lima repo (so they are committed with their change)"
run "cd '${MAC_REPO}' && COPYFILE_DISABLE=1 tar --no-xattrs -czf - ${TOOLS} 2>/dev/null | limactl shell ${VM} -- bash -c 'cd ${R} && tar xzf - && echo copied'"

step "2. Commit in the Lima VM repo (three commits, explicit file lists)"
limactl shell ${VM} -- bash -l -s -- "${R}" <<'VMSCRIPT'
set -u
cd "$1" || { echo "RESULT=FAIL repo"; exit 1; }
AUTH=(-c user.name=RunShore -c user.email=linick@runshore.co.uk)
TRAILER=$'\n\nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>\nClaude-Session: https://claude.ai/code/session_01FHkUdvDhRanZtyoL7vbLLo'
commit() { # $1 message, rest: paths
  local msg="$1"; shift
  local have=(); for p in "$@"; do [ -e "$p" ] && have+=("$p"); done
  git add -- "${have[@]}"
  if git diff --cached --quiet; then echo "  SKIP  (nothing to commit) $msg"; return 0; fi
  echo "  --- $msg"; git --no-pager diff --cached --stat | sed 's/^/      /'
  git "${AUTH[@]}" commit -q -m "${msg}${TRAILER}" && echo "  OK    $(git log -1 --oneline)"
}
git reset -q   # start with nothing staged; files are not touched
commit "Connect: one Open button for PMM, Splunk and New Relic; Lima forwards tool and app ports" \
  ui/backend/routes/register.go ui/backend/routes/connectioninfo.go \
  ui/backend/routes/splunk_web_access.go ui/backend/routes/splunk_web_access_test.go \
  observability/splunk/deploy/kubernetes/web_access.sh \
  ui/frontend/src/components/ConnectionInfoPanel.jsx scripts/install/macos_lima.sh \
  tools/ui/runshore-v2-connect-web-access-v1.sh tools/ui/payload/connect-web-access-v1 \
  tools/ui/runshore-v2-connect-open-v2.sh tools/ui/payload/connect-open-v2 || { echo "RESULT=FAIL"; exit 1; }
commit "Capacity warning: neutral cluster wording (no Minikube)" \
  ui/frontend/src/components/PipelineModal.jsx shared/config/local_capacity.json \
  tools/ui/runshore-v2-local-capacity-wording-v1.sh tools/ui/payload/local-capacity-wording-v1 || { echo "RESULT=FAIL"; exit 1; }
commit "DEMO Monitor works for demo databases; readable Activity feed" \
  ui/backend/routes/observe_customer_databases.go \
  ui/backend/routes/demo_db_monitor.go ui/backend/routes/demo_db_monitor_test.go \
  ui/frontend/src/components/DiagnosticsView.jsx ui/frontend/src/App.jsx \
  tools/ui/runshore-v2-demo-monitor-v1.sh tools/ui/payload/demo-monitor-v1 \
  tools/ui/runshore-v2-commit-sync-20261210.sh || { echo "RESULT=FAIL"; exit 1; }
echo "  --- still uncommitted in Lima (left alone):"
git status --short | grep -v '^?? logs/' | head -20 | sed 's/^/      /'
echo "  --- branch"; git status -sb | head -1 | sed 's/^/      /'
echo "RESULT=PASS"
VMSCRIPT
[ $? -eq 0 ] || { echo "[FAIL] commit step failed. Nothing was pushed."; finish 1; }

step "3. Push work/containerd-runtime from Lima to GitHub"
read -r -p "Push these commits to GitHub (runshore/runshore-v2-containerd)? (Type y and Enter. Do not paste other commands while this waits.) " A
[ "${A}" = "y" ] || { echo "Stopped. The commits are in Lima only; nothing pushed or pulled."; finish 0; }
limactl shell ${VM} -- bash -lc "cd ${R} && git push origin ${BRANCH} 2>&1 | sed 's/^/  /'; exit \${PIPESTATUS[0]}" \
  || { echo "[FAIL] push from Lima failed (see above). The Mac and Windows were not changed."; finish 1; }

step "4. Mac: pull (fast-forward only)"
cd "${MAC_REPO}" || finish 1
AWAY="${MAC_REPO}/logs/commit-sync-${TS}/mac-untracked"
for p in ${TOOLS}; do
  if [ -e "$p" ] && [ -z "$(git ls-files -- "$p")" ]; then
    mkdir -p "${AWAY}/$(dirname "$p")"; mv "$p" "${AWAY}/$p"; echo "  moved aside (untracked copy): $p"
  fi
done
run "git fetch origin" && run "git pull --ff-only origin ${BRANCH}" || { echo "[FAIL] Mac pull failed. Moved-aside copies: ${AWAY}"; finish 1; }
same=1; for p in ${TOOLS}; do [ -e "${AWAY}/$p" ] && { diff -rq "${AWAY}/$p" "$p" >/dev/null || { echo "  DIFFERS: $p"; same=0; }; }; done
[ $same = 1 ] && echo "  committed tools/ui files are identical to the moved-aside copies (copies kept in ${AWAY})"
run "git log -3 --oneline"
echo "  --- Mac local changes still in place (not committed, left alone):"; git status --short | grep -v '^??' | sed 's/^/      /'

step "5. Windows WSL: pull (fast-forward only)"
winrun "cd ~/runshore-v2-containerd || exit 3
git rev-parse --git-dir >/dev/null 2>&1 || { echo NOT_A_GIT_CHECKOUT; exit 4; }
echo '+ git fetch origin'; git fetch origin || exit 5
echo '+ git pull --ff-only origin ${BRANCH}'; git pull --ff-only origin ${BRANCH} || exit 6
git log -3 --oneline
echo '--- Windows local changes still in place (left alone):'; git status --short | grep -v '^??' | head" | sed 's/^/  /'
rc=${PIPESTATUS[0]}
[ $rc -eq 0 ] || echo "  [WARN] Windows pull did not complete (code ${rc}). Lima and the Mac are done; rerun this script later for Windows."

step "RESULT"
echo "  Lima: 3 commits (or skipped if already made), pushed to ${BRANCH}."
echo "  Mac and Windows: fast-forwarded where reachable. Other local changes were left alone."
echo "  Windows/Mac RunShore keep running their current build until rebuilt (backend change in commits 1 and 3)."
finish 0
