#!/usr/bin/env bash
# runshore-v2-windows-check-20261210.sh
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop (ssh runshore-laptop -> wsl.exe).
# WHAT: finds out why RunShore "can't be reached" on Windows. Reads only, except one optional step:
#       if the runshore-stack service exists but is stopped, it asks, then starts it.
set -u
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/windows-check-${TS}.log"
exec > >(tee "${LOG}") 2>&1
step() { printf '\n==== %s ====\n' "$*"; }
finish() { echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."; exit "${1:-0}"; }
[ -f "${MAC_REPO}/local/machines.env" ] && . "${MAC_REPO}/local/machines.env"
WUSER="${RS_WIN_USER:-}"
winrun() {
  local b; b=$(printf '%s\n' "$1" | base64 | tr -d '\n')
  ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" \
    "wsl.exe -d ${DISTRO} ${WUSER:+--user ${WUSER}} --exec /bin/bash -lc \"echo ${b} | base64 -d | bash -s\"" 2>&1 | tr -d '\r\000'
  return ${PIPESTATUS[0]}
}

step "1. Can the Mac reach the laptop?"
echo "+ ssh ${WIN} hostname"
ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" hostname 2>&1 | tr -d '\r' || { echo "[FAIL] laptop not reachable over SSH (asleep, off, or not on the network)."; finish 1; }

step "2. Windows: WSL distros and their state (before this script wakes WSL)"
echo "+ wsl.exe -l -v"
ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -l -v" 2>&1 | tr -d '\r\000'

step "3. WSL: RunShore service, ports and repo"
winrun '
echo "+ uptime"; uptime
echo "+ systemctl is-enabled runshore-stack; systemctl is-active runshore-stack"
systemctl is-enabled runshore-stack 2>&1; systemctl is-active runshore-stack 2>&1
echo "+ ss -ltn (RunShore ports 5173 9999 8080)"; ss -ltn 2>/dev/null | grep -E ":(5173|9999|8080)\b" || echo "  nothing listening on 5173/9999/8080"
echo "+ journalctl -u runshore-stack -n 15"; journalctl -u runshore-stack -n 15 --no-pager 2>&1 | tail -15
echo "+ git -C ~/runshore-v2-containerd log -1 --oneline"; git -C ~/runshore-v2-containerd log -1 --oneline 2>&1
'
STATE=$(winrun 'systemctl is-active runshore-stack 2>/dev/null' | tail -1)

step "4. Start RunShore if it is stopped"
if [ "${STATE}" = "active" ]; then
  echo "  runshore-stack is running. If the browser still fails, the cause is the Windows-to-WSL localhost link (see notes below)."
elif [ "${STATE}" = "inactive" ] || [ "${STATE}" = "failed" ]; then
  read -r -p "runshore-stack is ${STATE} on Windows WSL. Start it now? (Type y and Enter. Do not paste other commands while this waits.) " A
  if [ "${A}" = "y" ]; then
    winrun 'echo "+ sudo -n systemctl start runshore-stack"; sudo -n systemctl start runshore-stack 2>&1 || echo "  [WARN] needs a sudo password: run  sudo systemctl start runshore-stack  in the laptop WSL session"
sleep 20; echo "+ systemctl is-active runshore-stack"; systemctl is-active runshore-stack
ss -ltn 2>/dev/null | grep -E ":(5173|9999|8080)\b" || echo "  still nothing listening"'
  fi
else
  echo "  No runshore-stack service found in WSL (state: ${STATE:-none}). RunShore on Windows is started another way; see step 3 output."
fi

step "NOTES"
echo "  WSL shuts the distro down a little after its last window/command closes, and systemd services"
echo "  do not keep it alive. Keep one ${DISTRO} terminal window open on the laptop while using RunShore."
finish 0
