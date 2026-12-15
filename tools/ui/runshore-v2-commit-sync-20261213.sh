#!/usr/bin/env bash
# runshore-v2-commit-sync-20261213.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Lima VM (limactl) and the Windows laptop WSL by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-commit-sync-20261213.sh
#
# WHY : 12 Dec 17:52, runshore-v2-commit-sync-20261212b.sh made 3 commits in Lima (font, MongoDB FCV fix, tools)
#       but stopped before the Mac: 3 of the font files also held the 12 Dec Change password / ⋯ menu /
#       registration-panel edits, so the font commit uses changeCustomerDatabasePassword from observeApi.js,
#       which was still uncommitted. Nothing was pushed. Decision (13 Dec): commit the password feature only.
# WHAT: 0. Facts. Lima must be ahead of GitHub/Mac (c54c857) with only its own commits; otherwise stop.
#       1. Lima: shows the password-feature files (diff stat), asks, then commits them by name, plus the staged
#          deletion of the stray file 27017. New Relic, PMM, Postgres and platform_facts.go stay uncommitted.
#       2. Lima: proves the COMMITTED tree builds, in a separate git worktree of the new commit (the working
#          tree's other uncommitted files cannot help it): go build ./..., go test ./routes/..., npm run build.
#          The worktree is removed after. Any failure stops here: commits stay local in Lima, nothing pushed.
#       3. Mac fast-forwards by bundle. Mac files the commits touch are backed up first and must be either
#          identical to the commit or exactly the font change of HEAD (tools/runshore-ui-font-transform.py);
#          anything else stops before the Mac changes. Asks, then pushes.
#       4. Windows WSL fast-forwards by bundle: tools/ui/runshore-v2-windows-sync-bundle-20261211.sh.
#   Fast-forward only: nothing is merged, rebased, reset or force-pushed.
set -u
VM=runshore-linux
BRANCH=work/containerd-runtime
AUTHOR_NAME="RunShore"; AUTHOR_EMAIL="linick@runshore.co.uk"
MAC_REPO="${HOME}/runshore-v2-containerd"
SELF="tools/ui/runshore-v2-commit-sync-20261213.sh"
XF_REL="tools/runshore-ui-font-transform.py"
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/commit-sync-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
run()  { echo "+ $*"; eval "$@"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
lima() { limactl shell ${VM} -- bash -lc "cd '${R}' && $1"; }
PWFILES="ui/frontend/src/components/observe/observeApi.js ui/backend/routes/observe_customer_databases.go ui/backend/routes/observe_customer_databases_password.go ui/backend/routes/observe_customer_databases_password_test.go"

step "0. Where everything is"
[ "$(limactl list ${VM} --format '{{.Status}}' 2>/dev/null)" = Running ] || { echo "[FAIL] VM ${VM} is not running"; finish 1; }
GH=$(limactl shell ${VM} -- bash -lc 'printf %s "$HOME"'); R="${GH}/runshore-v2-containerd"
cd "${MAC_REPO}" || finish 1
[ "$(git rev-parse --abbrev-ref HEAD)" = "${BRANCH}" ] || { echo "[FAIL] the Mac is not on ${BRANCH}"; finish 1; }
run "git fetch -q origin" || { echo "[FAIL] the Mac cannot reach GitHub. Nothing changed."; finish 1; }
TARGET=$(git rev-parse HEAD)
[ "${TARGET}" = "$(git rev-parse origin/${BRANCH})" ] || { echo "[FAIL] the Mac (${TARGET:0:7}) is not on GitHub's commit. Nothing changed."; finish 1; }
LIMA_HEAD=$(lima "git rev-parse HEAD") || { echo "[FAIL] Lima repo not found at ${R}"; finish 1; }
echo "  GitHub and Mac : ${TARGET:0:7}  $(git log -1 --format=%s ${TARGET})"
echo "  Lima commits not yet on GitHub:"; lima "git log --oneline ${TARGET}..HEAD" | sed 's/^/    /'
lima "git merge-base --is-ancestor ${TARGET} HEAD" || { echo "[FAIL] Lima does not contain ${TARGET:0:7}. Nothing changed."; finish 1; }
[ "${LIMA_HEAD}" != "${TARGET}" ] || echo "  (Lima has no commits ahead yet)"

step "1. Lima: commit the Change password feature and the 27017 deletion (you approve first)"
lima "for f in ${PWFILES}; do printf '    %-70s %s\n' \$f \"\$( [ -n \"\$(git status --porcelain -- \$f)\" ] && { git ls-files --error-unmatch -- \$f >/dev/null 2>&1 && git diff --numstat -- \$f | awk '{print \"+\"\$1\" -\"\$2}' || echo new; } || echo 'already committed / unchanged')\"; done
echo '  feature check (names only):'; grep -c changeCustomerDatabasePassword ui/frontend/src/components/observe/observeApi.js | sed 's/^/    observeApi.js mentions changeCustomerDatabasePassword: /'
printf '    27017: %s\n' \"\$(git cat-file -e HEAD:27017 2>/dev/null && echo 'in the last commit, deleted here: will be committed' || echo 'already gone from the commits')\""
TODO=$(lima "for f in ${PWFILES}; do [ -n \"\$(git status --porcelain -- \$f)\" ] && printf '%s ' \$f; done; git cat-file -e HEAD:27017 2>/dev/null && [ ! -e 27017 ] && printf 27017")
if [ -z "${TODO}" ]; then echo "  Nothing left to commit for this step."; else
  read -r -p "Commit these in Lima as ${AUTHOR_NAME} <${AUTHOR_EMAIL}> (2 commits: password feature; remove 27017)? (Type y and Enter. Do not paste other commands while this waits.) " A
  [ "${A}" = y ] || { echo "Stopped. Nothing committed now; Lima keeps its 3 local commits, nothing pushed."; finish 0; }
  limactl shell ${VM} -- bash -l -s -- "${R}" "${AUTHOR_EMAIL}" "${TODO}" <<'VMC'
set -u; cd "$1" || exit 1; E="$2"; set -- $3
PW=""; RM=""; for f in "$@"; do [ "$f" = 27017 ] && RM=1 || PW="$PW $f"; done
if [ -n "$PW" ]; then git add -- $PW && git -c user.name=RunShore -c user.email="$E" commit -q -m "Customer databases: Change password (stored in RunShore only; Test runs after it; registered tools re-register). Completes the UI in the font commit" -- $PW || exit 1; echo "  + committed $(git log -1 --format='%h %s')"; fi
if [ -n "$RM" ]; then git rm -q --cached --ignore-unmatch 27017; git -c user.name=RunShore -c user.email="$E" commit -q -m "Remove stray file 27017 (empty file from a mistyped command)" -- 27017 || exit 1; echo "  + committed $(git log -1 --format='%h %s')"; fi
VMC
  [ $? -eq 0 ] || { echo "[FAIL] committing in Lima stopped. See above."; finish 1; }
fi
LIMA_NEW=$(lima "git rev-parse HEAD")

step "2. Lima: prove the committed tree builds (separate worktree of ${LIMA_NEW:0:7})"
limactl shell ${VM} -- bash -l -s -- "${R}" "${LIMA_NEW}" "${TS}" <<'VMV'
set -u; cd "$1" || exit 1; W="/tmp/rs-verify-$3"; rc=0
echo "  + git worktree add --detach $W ${2:0:7}"; git worktree add -q --detach "$W" "$2" || exit 1
( cd "$W/ui/backend" && echo "  + go build ./..." && go build ./... && echo "  + go test ./routes/..." && go test ./routes/... 2>&1 | tail -5 ) || rc=1
if [ $rc = 0 ]; then ( cd "$W/ui/frontend" && ln -s "$1/ui/frontend/node_modules" node_modules && echo "  + npm run build" && npm run build 2>&1 | tail -3 ) || rc=1; fi
echo "  + git worktree remove --force $W"; git worktree remove --force "$W"
[ $rc = 0 ] && echo "  [OK] the committed tree builds and its route tests pass" || { echo "  [FAIL] the committed tree does not build or test"; exit 1; }
VMV
[ $? -eq 0 ] || { echo "[FAIL] Stopped before the Mac and GitHub: the commits stay local in Lima. Paste this back."; finish 1; }

step "3. Mac fast-forwards to Lima, then pushes"
lima "git merge-base --is-ancestor ${TARGET} ${LIMA_NEW}" || { echo "[FAIL] not a fast-forward. Nothing changed."; finish 1; }
BUNDLE2="${MAC_REPO}/logs/ui/rs-catchup-commits-${TS}.bundle"
run "lima 'git bundle create -q /tmp/rs-c3-${TS}.bundle ${BRANCH} ^${TARGET}' && limactl shell ${VM} -- cat /tmp/rs-c3-${TS}.bundle > '${BUNDLE2}'"
run "git bundle verify -q '${BUNDLE2}'" || { echo "[FAIL] bundle check failed. Mac unchanged."; finish 1; }
run "git fetch -q '${BUNDLE2}' ${BRANCH}" || { echo "[FAIL] fetch from bundle failed. Mac unchanged."; finish 1; }
XF="${MAC_REPO}/${XF_REL}"; [ -f "${XF}" ] || XF="${HOME}/runshore-v2/${XF_REL}"
CHK=$(mktemp -d)
font_of_head() {  # $1 = path under ui/frontend/src: HEAD's copy with only the font change applied
  local rel="${1#ui/frontend/}"; mkdir -p "${CHK}/fe/$(dirname "$rel")"; git show "HEAD:$1" > "${CHK}/fe/$rel"
  python3 "${XF}" "${CHK}/fe" >/dev/null; cat "${CHK}/fe/$rel"; }
AWAY="${MAC_REPO}/logs/lima-catchup-${TS}/mac-copies"; BAD=0; RESET=""; MOVE=""
for f in $(git diff --name-only "${TARGET}" "${LIMA_NEW}"); do
  [ -e "$f" ] || continue
  if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
    git diff --quiet HEAD -- "$f" && continue
    if git show "${LIMA_NEW}:$f" | cmp -s - "$f"; then RESET="$RESET $f"
    elif [ "${f#ui/frontend/src/}" != "$f" ] && [ -f "${XF}" ] && font_of_head "$f" | cmp -s - "$f"; then echo "  $f: the Mac's edit is only the font change (the commit carries it plus the 12 Dec UI work)"; RESET="$RESET $f"
    else echo "  [STOP] $f is edited on the Mac and differs from Lima's commit:"; git --no-pager diff "${LIMA_NEW}" -- "$f" | head -30 | sed 's/^/      /'; BAD=1; fi
  else
    if git show "${LIMA_NEW}:$f" | cmp -s - "$f"; then MOVE="$MOVE $f"; else echo "  [STOP] untracked $f on the Mac differs from Lima's commit"; BAD=1; fi
  fi
done
rm -rf "${CHK}"
[ $BAD = 0 ] || { echo "[FAIL] Mac not changed. Lima has the commits; nothing pushed."; finish 1; }
for f in $RESET $MOVE; do mkdir -p "${AWAY}/$(dirname "$f")"; cp -p "$f" "${AWAY}/$f"; done
[ -n "$RESET" ] && { echo "+ git checkout -- <$(echo $RESET | wc -w | tr -d ' ') Mac files, copies kept>"; git checkout -q -- $RESET; }
[ -n "$MOVE" ] && { echo "+ rm <$(echo $MOVE | wc -w | tr -d ' ') untracked Mac files identical to the commit, copies kept>"; rm -f $MOVE; }
echo "  copies kept in ${AWAY}"
if ! run "git merge -q --ff-only ${LIMA_NEW}"; then
  echo "[FAIL] Mac fast-forward failed; putting the Mac's copies back"; ( cd "${AWAY}" && find . -type f | while read -r f; do cp -p "$f" "${MAC_REPO}/${f#./}"; done ); finish 1
fi
run "git log --oneline -7"
git status --short | grep -v '^??' | sed 's/^/  still uncommitted on the Mac (yours): /'
read -r -p "Push these commits to GitHub (runshore/runshore-v2-containerd, ${BRANCH})? (Type y and Enter. Do not paste other commands while this waits.) " A
[ "${A}" = y ] || { echo "Stopped. Lima and the Mac have the commits; nothing pushed."; finish 0; }
run "git push -q origin ${BRANCH}" || { echo "[FAIL] push failed."; finish 1; }
lima "git update-ref refs/remotes/origin/${BRANCH} ${LIMA_NEW} && rm -f /tmp/rs-c3-${TS}.bundle"

step "4. Windows WSL fast-forwards by bundle (no GitHub needed there)"
echo "+ bash tools/ui/runshore-v2-windows-sync-bundle-20261211.sh"
bash "${MAC_REPO}/tools/ui/runshore-v2-windows-sync-bundle-20261211.sh"; WRC=$?
[ ${WRC} -eq 0 ] || echo "  [WARN] Windows did not update (code ${WRC}): its repo is unchanged. Rerun this script later."

step "RESULT"
printf '  %-8s %s\n' GitHub "$(git rev-parse --short origin/${BRANCH})" Mac "$(git rev-parse --short HEAD)" Lima "$(lima 'git rev-parse --short HEAD')"
echo "  Windows: $([ ${WRC} -eq 0 ] && echo updated || echo 'NOT updated') (step 4)"
echo "  Still uncommitted in Lima (by decision): New Relic net check, PMM customer_db.sh, Postgres barman/CNPG, platform_facts.go."
finish 0
