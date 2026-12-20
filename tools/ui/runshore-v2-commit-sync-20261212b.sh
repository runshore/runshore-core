#!/usr/bin/env bash
# runshore-v2-commit-sync-20261212b.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop WSL by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-commit-sync-20261212b.sh
#
# WHY : two changes were applied and tested in Lima (where commits are made) but not committed:
#       (a) UI font Helvetica Neue, weights 600 -> 500 (11 Dec); (b) MongoDB profiler only after FCV exists
#       on every member, the fix for fassert 40652 (12 Dec). Same pattern as runshore-v2-commit-sync-20261212.sh.
# WHAT: 0. Facts: GitHub, Mac and Lima commits; Lima's uncommitted files.
#       1. Lima catches up to the Mac/GitHub commit first if it is behind (by git bundle).
#       2. Commits in Lima as RunShore <linick@runshore.co.uk>, named files only (no git add -A), after you
#          approve the list (each file with its +/- line counts): font; MongoDB FCV fix; tools scripts.
#       3. Mac fast-forwards to Lima (by bundle). Mac files carrying the same edits are compared first:
#          identical -> backed up and handed to the commit; different -> STOP, nothing changed. Asks, then pushes.
#       4. Windows WSL fast-forwards by bundle: tools/ui/runshore-v2-windows-sync-bundle-20261211.sh.
#          (No backend rebuild: these commits change the UI source, MongoDB deploy scripts and tools only.)
#   Fast-forward only: nothing is merged, rebased, reset or force-pushed. Asks before committing and pushing.
set -u
VM=runshore-linux
BRANCH=work/containerd-runtime
AUTHOR_NAME="RunShore"; AUTHOR_EMAIL="linick@runshore.co.uk"
MAC_REPO="${HOME}/runshore-v2-containerd"
SELF="tools/ui/runshore-v2-commit-sync-20261212b.sh"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/commit-sync-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
lima() { limactl shell ${VM} -- bash -lc "cd '${R}' && $1"; }

FONT="ui/frontend/src/App.css ui/frontend/src/index.css ui/frontend/src/App.jsx ui/frontend/src/styles/tokens.css ui/frontend/src/styles/layout.css ui/frontend/src/components/ObservabilityOperationsPanel.jsx ui/frontend/src/components/ClientAppsTab.jsx ui/frontend/src/components/PlatformStatusPanel.jsx ui/frontend/src/components/DiagnosticsView.jsx ui/frontend/src/components/LearnTab.jsx ui/frontend/src/components/DiagnosticsFindModal.jsx ui/frontend/src/components/DatabaseOperationsPanel.jsx ui/frontend/src/components/DiscoveryPanel.jsx ui/frontend/src/components/ScoreboardTimings.jsx ui/frontend/src/components/OperationsConsoleModal.jsx ui/frontend/src/components/InsightsView.jsx ui/frontend/src/components/platform/PlatformStatus.css ui/frontend/src/components/shared/PlatformGate.jsx ui/frontend/src/components/shared/ObsRegistration.jsx ui/frontend/src/components/shared/FormControl.css ui/frontend/src/components/shared/Panel.css ui/frontend/src/components/observe/CustomerDatabasesPanel.jsx ui/frontend/src/components/observe/ObserveWorkspace.jsx ui/frontend/src/components/observe/AssessPanel.jsx ui/frontend/src/components/observe/ContextBadge.jsx ui/frontend/src/components/observe/DemoExperience.jsx ui/frontend/src/components/inhouse/InhouseImportPanel.jsx ui/frontend/src/components/inhouse/InhouseServersPanel.jsx ui/frontend/src/components/console/OperatorConsole.css "
MONGO="db-platform/mongodb/manifests/values.yaml db-platform/mongodb/manifests/values-profiling.yaml db-platform/mongodb/deploy/kubernetes/deploy_cluster.sh knowledge/troubleshooting/MONGODB.md"
MYTOOLS="tools/runshore-ui-font-helvetica.sh tools/runshore-ui-font-transform.py tools/runshore-mongodb-fcv-evidence.sh tools/runshore-mongodb-fcv-fix.sh tools/runshore-mongodb-fcv-safe-transform.py"
TOOLS="${MYTOOLS} ${SELF}"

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

step "2. Commit in Lima (you approve the list first)"
# the tools scripts were written on the Mac (~/runshore-v2/tools): copy them here, then into Lima, so they are committed once
for p in ${MYTOOLS}; do [ -e "${MAC_REPO}/${p}" ] || { [ -e "${HOME}/runshore-v2/${p}" ] && run "cp -p '${HOME}/runshore-v2/${p}' '${MAC_REPO}/${p}'"; }; done
EXIST=""; for p in ${TOOLS}; do [ -e "${MAC_REPO}/${p}" ] && EXIST="${EXIST} ${p}"; done
run "COPYFILE_DISABLE=1 tar czf - -C '${MAC_REPO}' ${EXIST} 2>/dev/null | limactl shell ${VM} -- bash -c 'cd ${R} && tar xzf - 2>/dev/null'"
PLAN=$(limactl shell ${VM} -- bash -l -s -- "${R}" "$(printf '%s\n' "${FONT}" "${MONGO}" "${EXIST}" | base64 | tr -d '\n')" <<'VMPLAN'
set -u; R="$1"; cd "$R" || exit 1
{ read -r F; read -r M; read -r T; } < <(echo "$2" | base64 -d)
g() { local keep=""; for x in $2; do [ -n "$(git status --porcelain -- "$x" 2>/dev/null)" ] && keep="$keep $x"; done; [ -n "$keep" ] && printf '%s|%s\n' "$1" "${keep# }"; }
g "UI font: Helvetica Neue (Arial on Windows and Linux), heading and button weights 600 -> 500, sizes unchanged" "$F"
g "MongoDB: apply the profiler only after every member has its FCV document (fixes fassert 40652 at restart)" "$M"
g "tools: UI font, MongoDB FCV evidence and fix scripts, commit-sync 12 Dec (b)" "$T"
VMPLAN
)
if [ -z "${PLAN}" ]; then echo "  Nothing to commit in Lima."; else
  echo "${PLAN}" | while IFS='|' read -r m f; do echo "  * ${m}"
    for x in $f; do printf '      %-70s %s\n' "$x" "$(lima "git diff --numstat -- '$x' | awk '{print \"+\"\$1\" -\"\$2}'; git ls-files --error-unmatch -- '$x' >/dev/null 2>&1 || echo new")"; done; done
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
  run "git fetch -q '${BUNDLE2}' ${BRANCH}" || { echo "[FAIL] fetch from bundle failed. Mac unchanged."; finish 1; }
  # Mac files the commits touch: the same edits were applied on the Mac too. Identical -> back up and let the commit
  # carry them; different -> STOP before anything changes.
  AWAY="${MAC_REPO}/logs/lima-catchup-${TS}/mac-copies"; BAD=0; MOVE=""; RESET=""
  for f in $(git diff --name-only "${TARGET}" "${LIMA_NEW}"); do
    [ -e "$f" ] || continue
    if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
      git diff --quiet HEAD -- "$f" && continue
      if git show "${LIMA_NEW}:$f" | cmp -s - "$f"; then RESET="$RESET $f"; else echo "  [STOP] $f is edited on the Mac and differs from Lima's commit:"; git --no-pager diff "${LIMA_NEW}" -- "$f" | head -30 | sed 's/^/      /'; BAD=1; fi
    else
      if git show "${LIMA_NEW}:$f" | cmp -s - "$f"; then MOVE="$MOVE $f"; else echo "  [STOP] untracked $f on the Mac differs from Lima's commit"; BAD=1; fi
    fi
  done
  [ $BAD = 0 ] || { echo "[FAIL] Mac not changed. Lima has the commits; resolve the files above, then rerun (finished steps are skipped)."; finish 1; }
  for f in $RESET $MOVE; do mkdir -p "${AWAY}/$(dirname "$f")"; cp -p "$f" "${AWAY}/$f"; done
  [ -n "$RESET" ] && { echo "+ git checkout -- <$(echo $RESET | wc -w | tr -d ' ') Mac files identical to the commit>"; git checkout -q -- $RESET; }
  [ -n "$MOVE" ] && { echo "+ rm <$(echo $MOVE | wc -w | tr -d ' ') untracked Mac files identical to the commit>"; rm -f $MOVE; }
  echo "  copies kept in ${AWAY}"
  run "git merge -q --ff-only ${LIMA_NEW}" || { echo "[FAIL] Mac fast-forward failed. Copies: ${AWAY}"; finish 1; }
  run "git log --oneline -6"
  read -r -p "Push these commits to GitHub (runshore/runshore-v2-containerd, ${BRANCH})? (Type y and Enter. Do not paste other commands while this waits.) " A
  [ "${A}" = y ] || { echo "Stopped. Lima and the Mac have the commits; nothing pushed."; finish 0; }
  run "git push -q origin ${BRANCH}" || { echo "[FAIL] push failed."; finish 1; }
  lima "git update-ref refs/remotes/origin/${BRANCH} ${LIMA_NEW} && rm -f /tmp/rs-c2-${TS}.bundle"
fi

step "4. Windows WSL fast-forwards by bundle (no GitHub needed there)"
echo "+ bash tools/ui/runshore-v2-windows-sync-bundle-20261211.sh"
bash "${MAC_REPO}/tools/ui/runshore-v2-windows-sync-bundle-20261211.sh"; WRC=$?
[ ${WRC} -eq 0 ] || echo "  [WARN] Windows did not update (code ${WRC}): its repo is unchanged. Rerun this script later: finished steps are skipped."

step "RESULT"
printf '  %-8s %s\n' GitHub "$(git rev-parse --short origin/${BRANCH})" Mac "$(git rev-parse --short HEAD)" Lima "$(lima 'git rev-parse --short HEAD')"
echo "  Windows: $([ ${WRC} -eq 0 ] && echo updated || echo 'NOT updated') (step 4)"
echo "  Not committed (left as they were): the Mac's own staged and untracked files; Lima's other files."
finish 0
