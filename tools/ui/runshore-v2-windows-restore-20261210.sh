#!/usr/bin/env bash
# runshore-v2-windows-restore-20261210.sh
# WHERE TO RUN: on the Mac, in Terminal. Reaches the laptop WSL (ssh runshore-laptop -> wsl.exe --user root).
#
# WHY : a bare `wsl` on the laptop provisioned a new default user (baptilin). RunShore on Windows was
#       installed as root (/root/runshore-v2-containerd), so commands without a user now land in an
#       empty home, and the Windows pull failed. The UI (5173) and proxy (9999) also stopped.
# WHAT: 1. /etc/wsl.conf: default user back to root, as it was (backup kept). Applies at the next WSL start;
#          nothing running is interrupted. The baptilin account is left in place.
#       2. Mac local/machines.env: RS_WIN_USER=root and RS_WIN_REPO (names/paths only, git-ignored).
#       3. Windows repo: fast-forward pull to GitHub (today's 3 commits).
#       4. Asks, then rebuilds and starts RunShore (manage-stack.sh full), detached so it outlives SSH,
#          and waits for the UI to answer HTTP 200.
# Idempotent: re-running changes only what is still different.
set -u
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04; WREPO=/root/runshore-v2-containerd
BRANCH=work/containerd-runtime
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/windows-restore-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
asroot() {  # run a script in the laptop WSL as root; it travels base64-encoded
  local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
    "wsl.exe -d ${DISTRO} --user root --exec /bin/bash -c \"echo ${b} | base64 -d | bash -s\"" 2>&1 \
    | tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'
  return ${PIPESTATUS[0]}
}

step "1. Laptop WSL: default user back to root in /etc/wsl.conf"
asroot '
F=/etc/wsl.conf
if grep -qx "default=root" $F; then echo "  already default=root (no change)"; exit 0; fi
echo "+ cp -p $F $F.bak-'"${TS}"'"; cp -p $F $F.bak-'"${TS}"'
if grep -q "^default=" $F; then echo "+ sed -i s/^default=.*/default=root/ $F"; sed -i "s/^default=.*/default=root/" $F
else echo "+ append [user] default=root"; printf "\n[user]\ndefault=root\n" >> $F; fi
echo "+ cat $F"; cat $F
echo "  takes effect the next time WSL starts; nothing running is interrupted"'

step "2. Mac: local/machines.env (Windows user and repo path)"
ENVF="${MAC_REPO}/local/machines.env"; mkdir -p "${MAC_REPO}/local"
for kv in "RS_WIN_USER=root" "RS_WIN_REPO=${WREPO}"; do
  k=${kv%%=*}
  if grep -q "^${k}=" "${ENVF}" 2>/dev/null; then echo "  ${k} already set: $(grep "^${k}=" "${ENVF}")"
  else echo "+ echo ${kv} >> local/machines.env"; echo "${kv}" >> "${ENVF}"; fi
done
echo "+ git check-ignore local/machines.env"; (cd "${MAC_REPO}" && git check-ignore -q local/machines.env && echo "  ignored by git (not committed)")

step "3. Laptop WSL: fast-forward ${WREPO} to GitHub"
asroot "cd ${WREPO} || exit 3
echo '+ git fetch origin'; git fetch origin 2>&1 | tail -3
echo '+ git merge --ff-only origin/${BRANCH}'; git merge --ff-only origin/${BRANCH} 2>&1 | tail -3 || exit 6
git log -1 --oneline
echo '--- local changes left alone:'; git status --short | grep -v '^??' | head" || { echo "[FAIL] Windows pull failed. Nothing started."; finish 1; }

step "4. Laptop WSL: rebuild and start RunShore"
read -r -p "Rebuild and start RunShore on Windows now? It stops the old backend on 8080 first. (Type y and Enter. Do not paste other commands while this waits.) " A
[ "${A}" = "y" ] || { echo "Not started. Later, in the laptop WSL session as root: cd ${WREPO} && scripts/runtime/manage-stack.sh full"; finish 0; }
asroot "cd ${WREPO}/scripts/runtime || exit 3
mkdir -p ${WREPO}/logs/ui
echo '+ setsid nohup bash manage-stack.sh full > logs/ui/manage-stack-full-${TS}.log 2>&1 &'
setsid nohup bash manage-stack.sh full > ${WREPO}/logs/ui/manage-stack-full-${TS}.log 2>&1 < /dev/null &
echo '  started in the background (survives SSH closing)'"
echo "  waiting for the UI on the laptop (up to 6 minutes; the build comes first)"
code=000
for i in $(seq 1 36); do
  sleep 10
  code=$(asroot "curl -s -o /dev/null --max-time 5 -w '%{http_code}' http://127.0.0.1:5173/ || true" | tail -1)
  printf '  %3ss  UI HTTP %s\n' $((i*10)) "${code}"
  [ "${code}" = 200 ] && break
done
asroot "ss -ltn | grep -E ':(5173|9999|8080)\b' | sed 's/^/  /'; echo '+ tail manage-stack log'; tail -12 ${WREPO}/logs/ui/manage-stack-full-${TS}.log"
[ "${code}" = 200 ] && echo "RESULT=OK  RunShore answers on the laptop: http://127.0.0.1:5173/" || echo "RESULT=NOT_YET  see the manage-stack log lines above"
finish 0
