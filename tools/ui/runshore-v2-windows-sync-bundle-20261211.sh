#!/usr/bin/env bash
# runshore-v2-windows-sync-bundle-20261211.sh
#
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop WSL (ssh runshore-laptop) by itself.
# HOW : bash ~/runshore-v2-containerd/tools/ui/runshore-v2-windows-sync-bundle-20261211.sh
#
# WHY : every 'git fetch' run on Windows over SSH hung (10 Dec: windows-restore step 3, both catch-up
#       syncs at step 4), most likely waiting for GitHub credentials that never come.
# WHAT: 1. Reaches the laptop (15 s limit).
#       2. READ-ONLY: Windows repo facts and why GitHub access hangs (20 s limit, no prompts).
#       3. Brings Windows to the Mac's commit WITHOUT GitHub: the Mac sends the missing commits as a
#          git bundle (checked by SHA-256), Windows fast-forwards. Nothing is merged, reset or forced;
#          local Windows changes are left alone (a fast-forward that would touch them stops instead).
#   Every remote call has a time limit, so nothing can hang.
set -u
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; BRANCH=work/containerd-runtime
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/windows-sync-bundle-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
[ -f "${MAC_REPO}/local/machines.env" ] && . "${MAC_REPO}/local/machines.env"
WUSER="${RS_WIN_USER:-root}"; WREPO="${RS_WIN_REPO:-/root/runshore-v2-containerd}"
TO() { perl -e '$SIG{ALRM}=sub{kill "TERM",$pid; exit 124}; $pid=fork; if(!$pid){exec @ARGV[1..$#ARGV]} alarm $ARGV[0]; waitpid($pid,0); exit($?>>8)' "$@"; }   # time limit (macOS has no timeout command)
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=10 -o ServerAliveCountMax=3 "${WIN}")
WSL="wsl.exe -d ${DISTRO} --user ${WUSER} --exec /bin/bash"
clean() { tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'; }
winrun() { local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  TO "${2:-60}" "${SSH[@]}" "${WSL} -c \"echo ${b} | base64 -d | bash -s\"" 2>&1 | clean; return ${PIPESTATUS[0]}; }

step "1. Reach the laptop"
echo "+ ssh ${WIN} hostname"
H=$(TO 20 "${SSH[@]}" hostname 2>&1 | clean) || { echo "[FAIL] laptop not reachable (asleep, off or offline). Wake it and rerun."; finish 1; }
echo "  ${H}"

step "2. Windows repo, and why GitHub access hangs (read-only)"
winrun "cd ${WREPO} || { echo 'NO REPO at ${WREPO}'; exit 3; }
echo \"  HEAD     : \$(git log -1 --oneline)\"
echo \"  branch   : \$(git rev-parse --abbrev-ref HEAD)\"
echo \"  origin   : \$(git remote get-url origin)\"
echo \"  helper   : \$(git config --get credential.helper || echo none)\"
echo \"  ssh keys : \$(ls ~/.ssh 2>/dev/null | grep -E '^id_' | tr '\n' ' ' || true)\"
echo '  local changes (tracked):'; git status --short | grep -v '^??' | sed 's/^/    /'
echo '  + git ls-remote origin (20 s limit, no password prompts)'
GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -o BatchMode=yes -o ConnectTimeout=10' timeout 20 git ls-remote origin refs/heads/${BRANCH} >/tmp/rs-lsr.txt 2>&1; rc=\$?
case \$rc in 0) echo \"    reachable: \$(cut -c1-7 /tmp/rs-lsr.txt)\";; 124) echo '    TIMED OUT: GitHub did not answer in 20 s';; *) echo \"    FAILED (code \$rc):\"; tail -3 /tmp/rs-lsr.txt | sed 's/^/      /';; esac; rm -f /tmp/rs-lsr.txt" 90
[ ${PIPESTATUS[0]} -eq 0 ] || { echo "[FAIL] could not read the Windows repo."; finish 1; }

step "3. Bring Windows to the Mac's commit by bundle"
cd "${MAC_REPO}" || finish 1
TARGET=$(git rev-parse HEAD)
echo "  Mac/GitHub: $(git log -1 --oneline)  (GitHub: $(git rev-parse --short origin/${BRANCH} 2>/dev/null))"
WHEAD=$(winrun "cd ${WREPO} && git rev-parse HEAD" 30 | tail -1)
case "${WHEAD}" in [0-9a-f]*) ;; *) echo "[FAIL] could not read the Windows commit (${WHEAD})."; finish 1;; esac
echo "  Windows   : ${WHEAD:0:7}"
if [ "${WHEAD}" = "${TARGET}" ]; then echo "  Windows is already on ${TARGET:0:7}."; else
  git cat-file -e "${WHEAD}^{commit}" 2>/dev/null && git merge-base --is-ancestor "${WHEAD}" "${TARGET}" \
    || { echo "[FAIL] Windows ${WHEAD:0:7} is not behind the Mac's commit (it has commits the Mac lacks). Nothing changed."; finish 1; }
  B="${MAC_REPO}/logs/ui/rs-win-${TS}.bundle"
  echo "+ git bundle create ${B##*/} ${BRANCH} ^${WHEAD:0:7}"; git bundle create -q "${B}" "${BRANCH}" "^${WHEAD}" || finish 1
  SUM=$(shasum -a 256 "${B}" | cut -d' ' -f1); echo "  bundle $(wc -c < "${B}" | tr -d ' ') bytes, sha256 ${SUM:0:12}"
  # Same route as scripts/customer_site.sh: scp into the Windows profile, then WSL reads it there (wslpath).
  # (A pipe into 'wsl.exe -c ...' does not work: cmd.exe does not treat single quotes as quotes.)
  echo "+ powershell [Environment]::GetFolderPath('UserProfile')   (the Windows profile folder)"
  WPROF=$(TO 30 "${SSH[@]}" "powershell.exe -NoProfile -Command \"[Environment]::GetFolderPath('UserProfile')\"" 2>&1 | clean | tail -1)
  case "${WPROF}" in [A-Za-z]:\\*) echo "  ${WPROF}";; *) echo "[FAIL] could not read the Windows profile folder (${WPROF}). Windows unchanged."; finish 1;; esac
  WP64=$(printf '%s' "${WPROF}" | base64 | tr -d '\n')
  echo "+ scp ${B##*/} ${WIN}:rs-win-${TS}.bundle   (into the Windows profile folder, 120 s limit)"
  TO 120 scp -q -o BatchMode=yes -o ConnectTimeout=15 "${B}" "${WIN}:rs-win-${TS}.bundle" 2>&1 | clean
  [ ${PIPESTATUS[0]} -eq 0 ] || { echo "[FAIL] copy to Windows failed. Windows unchanged."; finish 1; }
  winrun "set -e; cd ${WREPO}; F=\"\$(wslpath -u \"\$(printf %s ${WP64} | base64 -d)\")/rs-win-${TS}.bundle\"
echo \"  + reading \$F\"
[ \"\$(sha256sum \"\$F\" | cut -d' ' -f1)\" = '${SUM}' ] || { echo '  [FAIL] bundle damaged in transfer'; exit 7; }
echo '  PASS bundle sha256 matches'
echo '  + git bundle verify'; git bundle verify -q \"\$F\" 2>&1 | sed 's/^/      /'
echo '  + git fetch <bundle>'; git fetch -q \"\$F\" ${BRANCH}
echo '  + git merge --ff-only ${TARGET:0:7}'; git merge -q --ff-only ${TARGET}
git update-ref refs/remotes/origin/${BRANCH} ${TARGET}; rm -f \"\$F\"
echo \"  Windows now: \$(git log -1 --oneline)\"" 120
  rc=${PIPESTATUS[0]}; [ $rc -eq 0 ] || { echo "[FAIL] Windows did not fast-forward (code ${rc}); its repo is unchanged."; finish 1; }
fi

step "RESULT"
printf '  %-8s %s\n' GitHub "$(git rev-parse --short origin/${BRANCH})" Mac "$(git rev-parse --short HEAD)" Windows "$(winrun "cd ${WREPO} && git rev-parse --short HEAD" 30 | tail -1)"
echo "  (Lima is checked by the other sync script.)"
finish 0
