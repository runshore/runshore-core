#!/usr/bin/env bash
# runshore-v2-windows-users-check-20261210.sh
# WHERE TO RUN: on the Mac, in Terminal. Reaches the laptop WSL (ssh runshore-laptop -> wsl.exe, as root).
# WHAT: READ-ONLY. Finds which WSL user owns RunShore after the bare `wsl` run created user baptilin:
#       users, where the repo is, default user in /etc/wsl.conf, who runs the backend on 8080.
set -u
WIN=runshore-laptop; DISTRO=RunShore-Ubuntu-24.04
MAC_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TS=$(date +%Y%m%d-%H%M%S); mkdir -p "${MAC_REPO}/logs/ui"
LOG="${MAC_REPO}/logs/ui/windows-users-check-${TS}.log"
exec > >(tee "${LOG}") 2>&1
echo "==== Mac: RS_WIN_USER / RS_WIN_REPO in local/machines.env (names and paths only) ===="
if [ -f "${MAC_REPO}/local/machines.env" ]; then grep -E '^(export )?RS_WIN_(USER|REPO)=' "${MAC_REPO}/local/machines.env" || echo "  not set there"
else echo "  ${MAC_REPO}/local/machines.env does not exist"; fi
REMOTE='
echo "+ users (root and uid>=1000)"; getent passwd | awk -F: '"'"'$3==0||$3>=1000&&$3<60000{print "  "$1" uid="$3" home="$6}'"'"'
echo "+ /etc/wsl.conf"; cat /etc/wsl.conf 2>/dev/null || echo "  (none)"
echo "+ repo copies"; ls -ld /root/runshore-v2-containerd /home/*/runshore-v2-containerd 2>/dev/null || echo "  none found"
for d in /root/runshore-v2-containerd /home/*/runshore-v2-containerd; do [ -d "$d/.git" ] && echo "  $d: $(git -C "$d" log -1 --oneline 2>&1)"; done
echo "+ who runs port 8080"; ss -ltnp 2>/dev/null | grep -E ":(5173|9999|8080)\b" || echo "  nothing on 5173/9999/8080"
for p in $(ss -ltnp 2>/dev/null | grep ":8080" | grep -o "pid=[0-9]*" | cut -d= -f2 | sort -u); do ps -o user=,pid=,cmd= -p "$p"; done
echo "+ systemd: k3s"; systemctl is-active k3s 2>&1
echo "+ disk"; df -h / | tail -1
'
B=$(printf '%s\n' "${REMOTE}" | base64 | tr -d '\n')
echo; echo "==== Laptop WSL (as root) ===="
echo "+ ssh ${WIN} wsl.exe -d ${DISTRO} --user root --exec bash -c '<read-only checks above>'"
ssh -o BatchMode=yes -o ConnectTimeout=15 "${WIN}" "wsl.exe -d ${DISTRO} --user root --exec /bin/bash -c \"echo ${B} | base64 -d | bash -s\"" 2>&1 | tr -d '\r\000' | grep -v -e 'post-quantum' -e 'store now, decrypt' -e 'may need to be upgraded'
echo; echo "Log: ${LOG}"; pbcopy < "${LOG}"; echo "Output copied to the clipboard. Paste it back."
