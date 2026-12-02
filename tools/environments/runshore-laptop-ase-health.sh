#!/usr/bin/env bash
# RunShore - laptop ASE health check (read-only). Run on: Mac.
# Reaches runshore-laptop over ssh; changes nothing.
set -u
REPO="$HOME/runshore-v2"
LOG="$REPO/logs/environments/laptop-ase-health-$(date +%Y%m%d-%H%M%S).log"
mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1

echo "== Step 1: Windows side (portproxy, WSL state, laptop memory)"
echo "+ ssh runshore-laptop netsh interface portproxy show v4tov4"
ssh -o ConnectTimeout=10 runshore-laptop "netsh interface portproxy show v4tov4" 2>&1 | grep -v -iE 'post-quantum|store now|openssh.com/pq'
echo "+ ssh runshore-laptop wsl.exe -l -v"
ssh -o ConnectTimeout=10 runshore-laptop "wsl.exe -l -v" 2>&1 | tr -d '\000' | grep -v -iE 'post-quantum|store now|openssh.com/pq'
echo "+ ssh runshore-laptop systeminfo (memory lines)"
ssh -o ConnectTimeout=10 runshore-laptop "systeminfo" 2>&1 | grep -iE 'Total Physical|Available Physical'

echo
echo "== Step 2: inside WSL (memory, ASE, port 5000, out-of-memory kills)"
echo "+ ssh runshore-laptop wsl.exe -d RunShore-Ubuntu-24.04 --user baptilin --exec /bin/bash -s  (script sent on stdin)"
ssh -o ConnectTimeout=10 runshore-laptop "wsl.exe -d RunShore-Ubuntu-24.04 --user baptilin --exec /bin/bash -s" <<'INNER' 2>&1 | grep -v -iE 'post-quantum|store now|openssh.com/pq'
run() { echo "+ $*"; bash -c "$*" 2>&1; echo; }
run "free -h"
run "cat /proc/meminfo | grep -E 'MemTotal|MemAvailable|SwapFree'"
run "ps -eo pid,rss,comm --sort=-rss | head -8"
run "systemctl status runshore-ase --no-pager 2>&1 | head -12"
run "pgrep -a dataserver || echo 'no dataserver process'"
run "ss -ltnp 2>/dev/null | grep -E ':(5000|3307|5432|27017) ' || echo 'none of the db ports listening'"
run "sudo -n dmesg 2>/dev/null | grep -iE 'out of memory|oom-kill|killed process' | tail -5 || journalctl -k --no-pager 2>/dev/null | grep -iE 'out of memory|oom-kill|killed process' | tail -5 || echo 'no kernel log access'"
run "journalctl -u runshore-ase --no-pager -n 15 2>&1 | tail -15"
run "ls -t /opt/sap/ASE-*/install/*.log 2>/dev/null | head -1 | xargs -r tail -25"
INNER

echo
echo "Log: $LOG"
command -v pbcopy >/dev/null && pbcopy < "$LOG" && echo "(output copied to clipboard)"
