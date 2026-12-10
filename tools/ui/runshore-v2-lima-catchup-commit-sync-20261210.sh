#!/usr/bin/env bash
# runshore-v2-lima-catchup-commit-sync-20261210.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop WSL
#               (ssh runshore-laptop) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-lima-catchup-commit-sync-20261210.sh
#
# WHY : GitHub, Mac and Windows are on the Mac's commits (7cef0e3, 8451410); Lima (where commits are
#       made) is behind them and holds today's uncommitted work. This puts all four on one commit.
# WHAT: 1. Lima catches up to the Mac/GitHub commit (by git bundle: Lima cannot reach GitHub). A Lima file
#          with local edits that the incoming commits also change is accepted only if it is IDENTICAL to
#          the incoming version; otherwise it stops and changes nothing.
#       2. Today's work is committed in Lima as separate commits (RunShore <linick@runshore.co.uk>),
#          named files only (no git add -A): Ask AI fit; cloud Deploy confirmation; PostgreSQL operator pin
#          (with cert-manager + Barman Cloud Plugin if step 2 was applied); today's tools scripts.
#       3. Mac fast-forwards to Lima (by bundle), asks, then pushes to GitHub.
#       4. Windows WSL fast-forwards.
#   Fast-forward only: nothing is merged, rebased, reset or force-pushed. The Mac's own uncommitted
#   changes are left alone. Asks before committing and before pushing.
set -u
VM=runshore-linux
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
BRANCH=work/containerd-runtime
AUTHOR_NAME="RunShore"; AUTHOR_EMAIL="linick@runshore.co.uk"
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SELF="tools/ui/$(basename "${BASH_SOURCE[0]}")"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/lima-catchup-commit-sync-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
[ -f "${MAC_REPO}/local/machines.env" ] && . "${MAC_REPO}/local/machines.env"
WUSER="${RS_WIN_USER:-root}"; WREPO="${RS_WIN_REPO:-/root/runshore-v2-containerd}"
lima() { limactl shell ${VM} -- bash -lc "cd '${R}' && $1"; }
winrun() {  # same pattern as the other sync scripts: the script travels base64-encoded
  local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
    "wsl.exe -d ${DISTRO} --user ${WUSER} --exec /bin/bash -c \"echo ${b} | base64 -d | bash -s\"" 2>&1 \
    | tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'
  return ${PIPESTATUS[0]}
}
TOOLS="tools/ui/runshore-v2-ask-ai-fit-v1.sh tools/ui/payload/ask-ai-fit-v1
tools/ui/runshore-v2-cloud-deploy-confirm-v1.sh tools/ui/payload/cloud-deploy-confirm-v1
tools/ui/runshore-v2-cnpg-backup-check-20261210.sh tools/ui/runshore-v2-cnpg-pin-v1.sh tools/ui/payload/cnpg-pin-v1
tools/ui/runshore-v2-barman-plugin-v1.sh tools/ui/payload/barman-plugin-v1
tools/ui/runshore-v2-sync-via-mac-20261210.sh tools/ui/runshore-v2-windows-check-20261210.sh
tools/ui/runshore-v2-windows-users-check-20261210.sh tools/ui/runshore-v2-windows-restore-20261210.sh
tools/website/runshore-website-publish-architecture-20261210.sh ${SELF}"

step "0. Where everything is"
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"'); R="${GH}/runshore-v2-containerd"
cd "${MAC_REPO}" || finish 1
[ "$(git rev-parse --abbrev-ref HEAD)" = "${BRANCH}" ] || { echo "[FAIL] the Mac is not on ${BRANCH}"; finish 1; }
run "git fetch -q origin" || { echo "[FAIL] the Mac cannot reach GitHub. Nothing changed."; finish 1; }
TARGET=$(git rev-parse HEAD)
[ "${TARGET}" = "$(git rev-parse origin/${BRANCH})" ] || { echo "[FAIL] the Mac (${TARGET:0:7}) is not on GitHub's commit ($(git rev-parse --short origin/${BRANCH})). Nothing changed."; finish 1; }
LIMA_HEAD=$(lima "git rev-parse HEAD") || { echo "[FAIL] Lima repo not found at ${R}"; finish 1; }
echo "  GitHub and Mac : ${TARGET:0:7}  $(git log -1 --format=%s ${TARGET})"
echo "  Lima           : ${LIMA_HEAD:0:7}  $(lima "git log -1 --format=%s")"
echo "  Lima uncommitted (tracked):"; lima "git status --short | grep -v '^??'" | sed 's/^/    /'

step "1. Lima catches up to ${TARGET:0:7}"
if [ "${LIMA_HEAD}" = "${TARGET}" ]; then
  echo "  Lima is already on ${TARGET:0:7}."
else
  git merge-base --is-ancestor "${LIMA_HEAD}" "${TARGET}" 2>/dev/null \
    || { echo "[FAIL] Lima's ${LIMA_HEAD:0:7} is not an ancestor of ${TARGET:0:7} (Lima has commits GitHub lacks). Nothing changed."; finish 1; }
  BUNDLE="${MAC_REPO}/logs/ui/rs-catchup-${TS}.bundle"
  run "git bundle create -q '${BUNDLE}' ${BRANCH} ^${LIMA_HEAD}"
  run "limactl shell ${VM} -- bash -c 'cat > /tmp/rs-catchup-${TS}.bundle' < '${BUNDLE}'"
  limactl shell ${VM} -- bash -l -s -- "${R}" "/tmp/rs-catchup-${TS}.bundle" "${TARGET}" "${BRANCH}" "${TS}" <<'VMCATCH'
set -u; R="$1"; BUN="$2"; T="$3"; BR="$4"; TS="$5"; cd "$R" || exit 1
echo "  + git bundle verify"; git bundle verify -q "$BUN" 2>&1 | sed 's/^/      /' || exit 1
echo "  + git fetch <bundle> ${BR}"; git fetch -q "$BUN" "$BR" || exit 1
INC=$(git diff --name-only HEAD "$T"); LOC=$( { git diff --name-only HEAD; git diff --name-only --cached; } | sort -u)
OVER=$(comm -12 <(echo "$INC" | sort -u) <(echo "$LOC"))
BAD=0
for f in $OVER; do
  if git show "$T:$f" 2>/dev/null | cmp -s - "$f"; then echo "  local edit to $f is identical to the incoming commit: accepted"
  else echo "  [STOP] $f has local edits that differ from the incoming commit:"; git --no-pager diff "$T" -- "$f" | head -40 | sed 's/^/      /'; BAD=1; fi
done
[ $BAD = 0 ] || { echo "  Nothing changed in Lima."; exit 2; }
for f in $INC; do git ls-files --error-unmatch -- "$f" >/dev/null 2>&1 || { [ -e "$f" ] && { echo "  [STOP] untracked $f would be overwritten. Nothing changed."; exit 2; }; }; done
if [ -n "$OVER" ]; then B="logs/lima-catchup/$TS"; mkdir -p "$B"
  for f in $OVER; do mkdir -p "$B/$(dirname "$f")"; cp -p "$f" "$B/$f"; git checkout -q -- "$f"; done
  echo "  (copies of those files kept in $B)"; fi
echo "  + git merge --ff-only ${T:0:7}"; git merge -q --ff-only "$T" || exit 1
git update-ref "refs/remotes/origin/$BR" "$T"
rm -f "$BUN"; echo "  Lima now: $(git log -1 --oneline)"
VMCATCH
  rc=$?; [ $rc -eq 0 ] || { echo "[FAIL] Lima catch-up stopped (code $rc). See above."; finish 1; }
fi

step "2. Commit today's work in Lima"
# today's tools scripts live on the Mac (untracked there): copy them into Lima so they are committed once
EXIST=""; for p in ${TOOLS}; do [ -e "${MAC_REPO}/${p}" ] && EXIST="${EXIST} ${p}"; done
run "COPYFILE_DISABLE=1 tar czf - -C '${MAC_REPO}' ${EXIST} 2>/dev/null | limactl shell ${VM} -- bash -c 'cd ${R} && tar xzf - 2>/dev/null'"
PLAN=$(limactl shell ${VM} -- bash -l -s -- "${R}" "$(printf %s "${EXIST}" | base64 | tr -d '\n')" <<'VMPLAN'
set -u; R="$1"; T="$(echo "$2" | base64 -d)"; cd "$R" || exit 1
K=db-platform/postgres/deploy/kubernetes; S=ui/frontend/src
g() { [ -n "$(git status --porcelain -- $2 2>/dev/null)" ] && printf '%s|%s\n' "$1" "$2"; }
g "Ask AI fits its panel: the conversation scrolls, the text box stays visible" "$S/components/AskAiTab.jsx $S/components/DiscoveryPanel.jsx"
g "Cloud Deploy asks for the cloud's name (AWS, AZURE, GCP) before anything is created" "$S/App.jsx $S/hooks/usePipeline.js $S/components/shared/cloudDeployConfirm.js"
if [ -f "$K/deploy_barman_cloud_plugin.sh" ]; then
  g "PostgreSQL: pin CloudNativePG 1.30.2; install cert-manager and the Barman Cloud Plugin" "$K/deploy_cnpg_operator.sh $K/destroy-all.sh $K/deploy_barman_cloud_plugin.sh"
else
  g "PostgreSQL: pin the CloudNativePG operator chart to 0.29.2 (CloudNativePG 1.30.2)" "$K/deploy_cnpg_operator.sh"
fi
g "tools: change, check and sync scripts from 10 December" "$T"
VMPLAN
)
if [ -z "${PLAN}" ]; then echo "  Nothing to commit in Lima."; else
  echo "${PLAN}" | while IFS='|' read -r m f; do echo "  * ${m}"; for x in $f; do echo "      ${x}"; done; done
  echo "  Left uncommitted in Lima:"; lima "git status --short -uall" | grep -v -F -f <(echo "${PLAN}" | cut -d'|' -f2 | tr ' ' '\n' | grep .) | grep -v ' logs/' | sed 's/^/    /'
  read -r -p "Make these $(echo "${PLAN}" | wc -l | tr -d ' ') commits in Lima as ${AUTHOR_NAME} <${AUTHOR_EMAIL}>? (Type y and Enter. Do not paste other commands while this waits.) " A
  [ "${A}" = y ] || { echo "Stopped. Lima is on ${TARGET:0:7}; nothing committed."; finish 0; }
  limactl shell ${VM} -- bash -l -s -- "${R}" "${AUTHOR_EMAIL}" "$(printf '%s\n' "${PLAN}" | base64 | tr -d '\n')" <<'VMCOMMIT'
set -u; R="$1"; N="RunShore"; E="$2"; cd "$R" || exit 1
while IFS='|' read -r m f; do
  [ -n "$m" ] || continue
  git add -- $f && git -c user.name="$N" -c user.email="$E" commit -q -m "$m" -- $f || { echo "  [FAIL] commit: $m"; exit 1; }
  echo "  + committed $(git log -1 --format='%h %s')"
done < <(echo "$3" | base64 -d)
VMCOMMIT
  [ $? -eq 0 ] || { echo "[FAIL] committing in Lima stopped. See above."; finish 1; }
fi
LIMA_NEW=$(lima "git rev-parse HEAD")

step "3. Mac fast-forwards to Lima, then pushes"
if [ "${LIMA_NEW}" = "${TARGET}" ]; then echo "  Nothing new to push."; else
  BUNDLE2="${MAC_REPO}/logs/ui/rs-catchup-commits-${TS}.bundle"
  run "lima 'git bundle create -q /tmp/rs-c2-${TS}.bundle ${BRANCH} ^${TARGET}' && limactl shell ${VM} -- cat /tmp/rs-c2-${TS}.bundle > '${BUNDLE2}'"
  run "git bundle verify -q '${BUNDLE2}'" || { echo "[FAIL] bundle check failed. Mac unchanged."; finish 1; }
  AWAY="${MAC_REPO}/logs/lima-catchup-${TS}/mac-untracked"
  for p in ${EXIST}; do if [ -e "$p" ] && [ -z "$(git ls-files -- "$p")" ]; then mkdir -p "${AWAY}/$(dirname "$p")"; mv "$p" "${AWAY}/$p"; fi; done
  echo "  untracked copies of the tools scripts moved aside to ${AWAY} (compared after)"
  run "git fetch -q '${BUNDLE2}' ${BRANCH}" && run "git merge -q --ff-only ${LIMA_NEW}" || { echo "[FAIL] Mac fast-forward failed. Moved-aside copies: ${AWAY}"; finish 1; }
  same=1; for p in ${EXIST}; do [ -e "${AWAY}/$p" ] && { diff -rq "${AWAY}/$p" "$p" >/dev/null || { echo "  DIFFERS: $p"; same=0; }; }; done
  [ $same = 1 ] && echo "  committed tools files are identical to the moved-aside copies"
  run "git log --oneline -6"
  read -r -p "Push these commits to GitHub (runshore/runshore-v2-containerd, ${BRANCH})? (Type y and Enter. Do not paste other commands while this waits.) " A
  [ "${A}" = y ] || { echo "Stopped. Lima and the Mac have the commits; nothing pushed."; finish 0; }
  run "git push -q origin ${BRANCH}" || { echo "[FAIL] push failed."; finish 1; }
  lima "git update-ref refs/remotes/origin/${BRANCH} ${LIMA_NEW} && rm -f /tmp/rs-c2-${TS}.bundle"
fi

step "4. Windows WSL fast-forwards"
winrun "cd ${WREPO} || exit 3
git fetch -q origin || exit 5
git merge -q --ff-only origin/${BRANCH} || exit 6
echo \"  Windows now: \$(git log -1 --oneline)\"; git status --short | grep -v '^??' | sed 's/^/  local change left alone: /'"
rc=$?; [ $rc -eq 0 ] || echo "  [WARN] Windows did not update (code ${rc}). Rerun this script later: finished steps are skipped."

step "RESULT"
G=$(git rev-parse --short origin/${BRANCH})
printf '  %-8s %s\n' GitHub "${G}" Mac "$(git rev-parse --short HEAD)" Lima "$(lima 'git rev-parse --short HEAD')" Windows "$(winrun "cd ${WREPO} && git rev-parse --short HEAD" | tail -1)"
finish 0
