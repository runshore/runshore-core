#!/usr/bin/env bash
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
# runshore-win-stack-check.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-win-stack-check.sh
# DOCS: docs/windows-wsl/Windows-WSL2-Runbook.md
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop (ssh runshore-laptop)
# and WSL (RunShore-Ubuntu-24.04) by itself. Read-only: starts and stops nothing.
# Shows: is the RunShore stack alive inside WSL, and can Windows reach it?
set -u
HOST="runshore-laptop"; DISTRO="RunShore-Ubuntu-24.04"; WSLUSER="${RS_WIN_USER:?set in local/machines.env}"
LOG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/logs/environments"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/runshore-win-stack-check-$(date +%Y%m%d-%H%M%S).log"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST")
exec > >(tee "$LOG") 2>&1
clean() { tr -d '\000\r' | grep -av -E '^\*\* (WARNING|This session|The server)'; }

WSL_CHECK='
echo "distro up for: $(ps -o etime= -p 1 | tr -d " ")"
echo "--- RunShore processes"
ps -eo pid,etime,args | grep -E "proxy.js|database-assessment-platform|node_modules/.bin/vite" | grep -v grep || echo "none"
echo "--- listeners 5173 / 9999 / 8080"
ss -ltnp 2>/dev/null | awk "/:(5173|9999|8080) /{print \$4, \$6}" | grep . || echo "none"
printf "%s" "--- HTTP inside WSL 127.0.0.1:5173 -> "; curl -s -o /dev/null --max-time 5 -w "%{http_code}\n" http://127.0.0.1:5173/
'
ENC=$(printf '%s' "$WSL_CHECK" | base64 | tr -d '\n')

echo "==== 1. Inside WSL ($DISTRO)"
echo "+ [WSL] ps / ss / curl http://127.0.0.1:5173/"
"${SSH[@]}" "wsl.exe -d $DISTRO --user $WSLUSER --exec /bin/bash -c \"echo $ENC | base64 -d | bash\"" 2>&1 | clean

echo
echo "==== 2. From Windows (what Edge uses)"
echo "+ [Windows] curl.exe http://127.0.0.1:5173/"
CODE=$("${SSH[@]}" 'curl.exe -s -o NUL --connect-timeout 5 -w "%{http_code}" http://127.0.0.1:5173/' 2>/dev/null | tr -d '\000\r' | tail -c 3)
echo "  Windows -> HTTP ${CODE:-none}"

echo
echo "==== VERDICT"
if [ "$CODE" = 200 ]; then
  echo "  UI is up. Open http://127.0.0.1:5173/ in Edge on the laptop."
else
  echo "  UI is NOT reachable from Windows. If section 1 shows 'none', the stack died"
  echo "  when the SSH session that started it closed -> needs the auto-start service."
fi
echo "Log: $LOG"
pbcopy < "$LOG" && echo "Full log copied to the clipboard."
