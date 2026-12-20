#!/usr/bin/env bash
# runshore-v2-customer-laptop-catchup-20261211.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop (ssh runshore-laptop) by itself;
#               works ONLY in the customer distro RunShore-Customer-Ubuntu-24.04 (never RunShore-Ubuntu-24.04).
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-customer-laptop-catchup-20261211.sh
#
# WHY : the laptop clone ~/runshore-customer-app is on an older commit and holds ~500 untracked copies of files
#       that are now committed (58b55a9). Git will not fast-forward over untracked files, even identical ones.
# WHAT: 1. Facts: the Mac/GitHub commit and the laptop's commit. No GitHub sign-in is needed on the laptop.
#       2. The Mac makes a git bundle of the missing commits; scp sends it to the Windows profile (SHA-256 checked).
#       3. On the laptop, as the clone's owner: git fetch the bundle (no file changes), then compare every file the
#          fast-forward would write with the commit (git hash-object). ANY difference: stop, nothing changed.
#          All identical: the local copies are MOVED to logs/catchup-moved-<time>/ (not deleted), then
#          git merge --ff-only. Running apps are not restarted: their files stay byte-for-byte the same.
#       4. Checks the apps still answer (WordPress, Django, IDURAR).
#   No reset, clean, stash or destructive checkout. Asks before changing anything.
set -u
ALIAS=runshore-laptop; DISTRO=RunShore-Customer-Ubuntu-24.04; U=baptilin
REPO="${HOME}/runshore-customer-app"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${REPO}/logs"
LOG="${REPO}/logs/customer-laptop-catchup-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
ask() { local a; printf '\n%s\n(Type y and Enter. Do not paste other commands while this waits.) ' "$1"; read -r a; [ "$a" = y ]; }
TO() { perl -e '$SIG{ALRM}=sub{kill "TERM",$pid; exit 124}; $pid=fork; if(!$pid){exec @ARGV[1..$#ARGV]} alarm $ARGV[0]; waitpid($pid,0); exit($?>>8)' "$@"; }
clean() { tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'; }
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=10 -o ServerAliveCountMax=6 "${ALIAS}")
D() { local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')   # bash inside the customer distro as $U (time limit $2)
  TO "${2:-60}" "${SSH[@]}" "wsl.exe -d ${DISTRO} -u ${U} -- bash -lc \"echo ${b} | base64 -d | bash\"" 2>&1 | clean; return ${PIPESTATUS[0]}; }

step "1. Facts"
cd "${REPO}" || { echo "[FAIL] ${REPO} not found"; finish 1; }
BR=$(git rev-parse --abbrev-ref HEAD); T=$(git rev-parse HEAD)
echo "+ git log -1 (Mac)"; echo "  Mac    : $(git log -1 --oneline)   GitHub: $(git rev-parse --short origin/${BR} 2>/dev/null)"
[ "${T}" = "$(git rev-parse origin/${BR} 2>/dev/null)" ] || { echo "[FAIL] the Mac's commit is not on GitHub yet. Push it first. Nothing changed."; finish 1; }
echo "+ ssh ${ALIAS} wsl -d ${DISTRO} -u ${U} -- git -C ~/runshore-customer-app rev-parse HEAD"
LH=$(D "git -C ~/runshore-customer-app rev-parse HEAD" 30 | tail -1)
case "${LH}" in [0-9a-f]*) echo "  laptop : ${LH:0:7} $(git log -1 --format=%s "${LH}" 2>/dev/null)";; *) echo "[FAIL] could not read the laptop clone (${LH}). Is the laptop awake?"; finish 1;; esac
[ "${LH}" = "${T}" ] && { echo "  The laptop is already on ${T:0:7}. Nothing to do."; finish 0; }
git merge-base --is-ancestor "${LH}" "${T}" 2>/dev/null || { echo "[FAIL] the laptop's ${LH:0:7} is not behind ${T:0:7}. Nothing changed."; finish 1; }
echo "  commits to bring in: $(git rev-list --count ${LH}..${T})"; git log --oneline "${LH}..${T}" | sed 's/^/    /'
ask "Bring the laptop clone from ${LH:0:7} to ${T:0:7}? (identical local copies are moved aside; any difference stops it)" || { echo "  Nothing changed."; finish 0; }

step "2. Send the commits as a bundle"
B="${REPO}/logs/rs-cust-${TS}.bundle"
echo "+ git bundle create ${B##*/} ${BR} ^${LH:0:7}"; git bundle create -q "${B}" "${BR}" "^${LH}" || finish 1
SUM=$(shasum -a 256 "${B}" | cut -d' ' -f1); echo "  $(wc -c < "${B}" | tr -d ' ') bytes, sha256 ${SUM:0:12}"
echo "+ powershell [Environment]::GetFolderPath('UserProfile')"
WPROF=$(TO 30 "${SSH[@]}" "powershell.exe -NoProfile -Command \"[Environment]::GetFolderPath('UserProfile')\"" 2>&1 | clean | tail -1)
case "${WPROF}" in [A-Za-z]:\\*) echo "  ${WPROF}";; *) echo "[FAIL] Windows profile folder not found (${WPROF}). Nothing changed."; finish 1;; esac
echo "+ scp ${B##*/} ${ALIAS}:rs-cust-${TS}.bundle   (120 s limit)"
TO 120 scp -q -o BatchMode=yes -o ConnectTimeout=15 "${B}" "${ALIAS}:rs-cust-${TS}.bundle" 2>&1 | clean
[ ${PIPESTATUS[0]} -eq 0 ] || { echo "[FAIL] copy to Windows failed. Nothing changed."; finish 1; }

step "3. On the laptop: compare, move identical copies aside, fast-forward"
LAPTOP_SIDE=$(cat <<'LAPTOP'
# runs ON THE LAPTOP inside the customer distro as the clone's owner; placeholders filled by the Mac script
set -u
T=__TARGET__; BR=__BRANCH__; TS=__TS__; SUM=__SUM__
F="$(wslpath -u "$(printf %s __WPROF64__ | base64 -d)")/rs-cust-${TS}.bundle"
cd ~/runshore-customer-app || { echo "FAIL no clone at ~/runshore-customer-app"; exit 3; }
echo "  + sha256sum <bundle>   # the copy that arrived must be the one the Mac made"
[ "$(sha256sum "$F" | cut -d' ' -f1)" = "$SUM" ] || { echo "FAIL bundle damaged in transfer; nothing changed"; exit 7; }
echo "  + git bundle verify; git fetch <bundle> $BR   # brings the commits in; no file is changed"
git bundle verify -q "$F" >/dev/null 2>&1 || { echo "FAIL bundle does not verify; nothing changed"; exit 7; }
git fetch -q "$F" "$BR:refs/remotes/origin/$BR" 2>/dev/null || git fetch -q "$F" "$BR" || { echo "FAIL fetch"; exit 7; }
CUR=$(git rev-parse HEAD)
[ "$CUR" = "$T" ] && { echo "  already on ${T:0:7}"; rm -f "$F"; echo CATCHUP_OK; exit 0; }
git merge-base --is-ancestor "$CUR" "$T" || { echo "FAIL ${CUR:0:7} is not behind ${T:0:7}; nothing changed"; exit 4; }
echo "  + git diff --name-only ${CUR:0:7} ${T:0:7}; git hash-object <each local copy>   # compare before moving anything"
L=$(mktemp); git -c core.quotePath=false diff --name-only -z "$CUR" "$T" > "$L"
MOVE=$(mktemp); BAD=0; SAME=0
while IFS= read -r -d '' p; do
  [ -e "$p" ] || continue
  if git ls-files --error-unmatch -- "$p" >/dev/null 2>&1 && git diff --quiet -- "$p"; then continue; fi   # tracked, unchanged
  want=$(git rev-parse -q --verify "$T:$p" 2>/dev/null || true); have=$(git hash-object -- "$p")
  if [ -n "$want" ] && [ "$want" = "$have" ]; then printf '%s\0' "$p" >> "$MOVE"; SAME=$((SAME+1))
  else echo "  DIFFERENT  $p"; BAD=$((BAD+1)); fi
done < "$L"
echo "  local copies identical to ${T:0:7}: $SAME   different: $BAD"
[ "$BAD" = 0 ] || { echo "STOP: local files differ from the commit; nothing was moved or changed"; rm -f "$L" "$MOVE"; exit 5; }
B="logs/catchup-moved-$TS"
echo "  + mv <the $SAME identical copies> $B/   # moved, not deleted (logs/ is git-ignored)"
while IFS= read -r -d '' p; do
  mkdir -p "$B/$(dirname "$p")"; mv -- "$p" "$B/$p"
  if git cat-file -e "$CUR:$p" 2>/dev/null; then git show "$CUR:$p" > "$p"; chmod --reference="$B/$p" "$p"; fi   # tracked: back to its committed text
done < "$MOVE"
echo "  + git merge --ff-only ${T:0:7}"
git merge -q --ff-only "$T" || { echo "FAIL fast-forward; copies are in $B"; exit 6; }
rm -f "$L" "$MOVE" "$F"
echo "  laptop now: $(git log -1 --oneline)"
echo "  tracked files with local changes: $(git status --porcelain --untracked-files=no | wc -l)"
echo CATCHUP_OK
LAPTOP
)
WP64=$(printf '%s' "${WPROF}" | base64 | tr -d '\n')
S=${LAPTOP_SIDE//__TARGET__/${T}}; S=${S//__BRANCH__/${BR}}; S=${S//__TS__/${TS}}; S=${S//__SUM__/${SUM}}; S=${S//__WPROF64__/${WP64}}
OUT=$(D "${S}" 300); echo "${OUT}"
grep -qx CATCHUP_OK <<< "${OUT}" || { echo "[FAIL] the laptop clone was not changed past the point shown above."; finish 1; }
rm -f "${B}"

step "4. Apps still answer (read-only)"
echo "+ curl -s -o /dev/null -w %{http_code} (8 s limit) on 8188, 8101/admin/, 8988"
D 'for u in http://127.0.0.1:8188/ http://127.0.0.1:8101/admin/ http://127.0.0.1:8988/; do printf "  %-32s HTTP %s\n" "$u" "$(curl -s -L -o /dev/null -m 8 -w %{http_code} "$u")"; done' 60

step "RESULT"
echo "  Mac ${T:0:7}, GitHub $(git rev-parse --short origin/${BR}), laptop: see step 3."
echo "  Next: bash scripts/customer_site.sh check   (expect: laptop on ${T:0:7}, only the old .bak copies left)."
finish 0
