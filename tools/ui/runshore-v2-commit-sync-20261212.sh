#!/usr/bin/env bash
# runshore-v2-commit-sync-20261212.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop WSL
#               (ssh runshore-laptop) by itself.
# HOW : bash "$(ls -t ~/Downloads/runshore-v2-commit-sync-20261212*.sh | head -1)"
#
# WHY : today's changes were applied and checked in Lima (where commits are made) but not committed;
#       the Mac, GitHub and Windows are behind. This puts all four on one commit.
# WHAT: 0. Facts: GitHub, Mac and Lima commits; Lima's uncommitted files.
#       1. Lima catches up to the Mac/GitHub commit first if it is behind (by git bundle).
#       2. Commits in Lima as RunShore <linick@runshore.co.uk>, named files only (no git add -A), after you
#          approve the list: (a) Open PMM / Splunk: errors shown, port forward survives a RunShore restart,
#          links use RunShore's host; (b) the tools scripts from 11-12 December (copied from the Mac,
#          including the fixed Windows sync script).
#       3. Mac fast-forwards to Lima (by bundle), asks, then pushes to GitHub.
#       4. Windows WSL fast-forwards by bundle from the Mac (no GitHub sign-in needed on Windows; every
#          remote call has a time limit): tools/ui/runshore-v2-windows-sync-bundle-20261211.sh.
#       5. Asks, then rebuilds Windows' RunShore backend and restarts runshore-stack there (the Application
#          URL change from 11 Dec needs the new binary; old binary kept as .bak-<time>).
#   Fast-forward only: nothing is merged, rebased, reset or force-pushed. The Mac's own uncommitted and
#   staged changes are left alone. Asks before committing and before pushing.
set -u
VM=runshore-linux
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
BRANCH=work/containerd-runtime
AUTHOR_NAME="RunShore"; AUTHOR_EMAIL="linick@runshore.co.uk"
# the repo by name: the script may be run from ~/Downloads
MAC_REPO="${HOME}/runshore-v2-containerd"
SELF="tools/ui/runshore-v2-commit-sync-20261212.sh"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/commit-sync-${TS}.log"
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
TOOLS="tools/ui/runshore-v2-windows-sync-bundle-20261211.sh
tools/ui/runshore-v2-customer-app-commit-20261211.sh tools/ui/runshore-v2-customer-laptop-catchup-20261211.sh
tools/ui/runshore-v2-pmm-register-diagnose-20261212.sh tools/ui/runshore-v2-newrelic-net-diagnose-20261212.sh
tools/ui/runshore-v2-pmm-web-access-fix-20261212.sh
tools/ui/runshore-v2-web-open-v1.sh tools/ui/payload/web-open-v1 ${SELF}"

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

step "2. Commit today's work in Lima (you approve the list first)"
# today's tools scripts live on the Mac (untracked there): copy them into Lima so they are committed once
EXIST=""; for p in ${TOOLS}; do [ -e "${MAC_REPO}/${p}" ] && EXIST="${EXIST} ${p}"; done
run "COPYFILE_DISABLE=1 tar czf - -C '${MAC_REPO}' ${EXIST} 2>/dev/null | limactl shell ${VM} -- bash -c 'cd ${R} && tar xzf - 2>/dev/null'"
PLAN=$(limactl shell ${VM} -- bash -l -s -- "${R}" "$(printf %s "${EXIST}" | base64 | tr -d '\n')" <<'VMPLAN'
set -u; R="$1"; T="$(echo "$2" | base64 -d)"; cd "$R" || exit 1
FE=ui/frontend/src
g() { [ -n "$(git status --porcelain -- $2 2>/dev/null)" ] && printf '%s|%s\n' "$1" "$2"; }
g "Open PMM and Splunk: show the error instead of a dead tab, keep the port forward running through a RunShore restart, links use RunShore's host" "platform/lib/forward_unit.sh observability/pmm/deploy/kubernetes/web_access.sh observability/splunk/lib/web_access.sh $FE/services/hosts.js $FE/components/ConnectionInfoPanel.jsx $FE/components/observe/observeApi.js $FE/components/observe/MonitorPanel.jsx"
g "tools: customer workspace and PMM scripts from 11-12 December" "$T"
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
  for p in ${EXIST}; do
    [ -e "$p" ] || continue
    if [ -z "$(git ls-files -- "$p")" ]; then mkdir -p "${AWAY}/$(dirname "$p")"; mv "$p" "${AWAY}/$p"
    elif ! git diff --quiet -- "$p"; then  # tracked, edited on the Mac: back up, then put HEAD's copy back
      mkdir -p "${AWAY}/$(dirname "$p")"; cp -p "$p" "${AWAY}/$p"; echo "+ git checkout -- $p   (Mac edit backed up; the commit carries it)"; git checkout -q -- "$p"; fi
  done
  echo "  the Mac's copies of the tools scripts moved aside to ${AWAY} (compared after; nothing else on the Mac is touched)"
  run "git fetch -q '${BUNDLE2}' ${BRANCH}" && run "git merge -q --ff-only ${LIMA_NEW}" || { echo "[FAIL] Mac fast-forward failed. Moved-aside copies: ${AWAY}"; finish 1; }
  same=1; for p in ${EXIST}; do [ -e "${AWAY}/$p" ] && { diff -rq "${AWAY}/$p" "$p" >/dev/null || { echo "  DIFFERS: $p"; same=0; }; }; done
  [ $same = 1 ] && echo "  committed tools files are identical to the moved-aside copies"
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

step "5. Windows: rebuild RunShore's backend and restart it"
if [ ${WRC} -ne 0 ]; then echo "  Skipped: Windows did not update."; else
  echo "In WSL ${DISTRO} (${WREPO}/ui/backend): go build, keep the old binary as .bak-${TS}, systemctl restart runshore-stack."
  echo "RunShore on Windows is away for about 30 seconds. The customer distro is not touched."
  read -r -p "Rebuild and restart Windows' RunShore now? (Type y and Enter. Do not paste other commands while this waits.) " A
  if [ "${A}" = y ]; then
    winrun "set -u; export PATH=\"\$PATH:/usr/local/go/bin:\$HOME/go/bin\"; cd '${WREPO}/ui/backend' || exit 1
echo '+ git log -1 --oneline'; git -C '${WREPO}' log -1 --oneline
command -v go >/dev/null || { echo '  [FAIL] go not found: nothing changed'; exit 1; }
rm -f database-assessment-platform.new; echo '+ go build -o database-assessment-platform.new .'; timeout 600 go build -o database-assessment-platform.new . 2>&1 | tail -10 || true
[ -s database-assessment-platform.new ] || { echo '  [FAIL] build failed: running binary unchanged'; exit 1; }
[ -f database-assessment-platform ] && cp -p database-assessment-platform database-assessment-platform.bak-${TS} && echo '+ kept database-assessment-platform.bak-${TS}'
mv database-assessment-platform.new database-assessment-platform
S=; [ \"\$(id -u)\" = 0 ] || S='sudo -n'; echo \"+ \$S systemctl restart runshore-stack\"; \$S systemctl restart runshore-stack 2>&1 || exit 1
for i in \$(seq 1 30); do b=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:8080/); u=\$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1:5173/); [ \"\$u\" = 200 ] && [ \"\$b\" != 000 ] && break; sleep 2; done
echo \"  backend :8080 -> HTTP \$b   UI :5173 -> HTTP \$u\"; [ \"\$u\" = 200 ]"
    [ $? -eq 0 ] && WB=rebuilt || WB="FAILED (see above)"
  else WB=skipped; echo "  Skipped."; fi
fi

step "RESULT"
printf '  %-8s %s\n' GitHub "$(git rev-parse --short origin/${BRANCH})" Mac "$(git rev-parse --short HEAD)" Lima "$(lima 'git rev-parse --short HEAD')"
echo "  Windows: see step 4 ($([ ${WRC} -eq 0 ] && echo updated || echo 'NOT updated')); backend ${WB:-skipped}"
echo "  Not committed (left as they were): the Mac's own staged and untracked files; Lima's other files."
finish 0
