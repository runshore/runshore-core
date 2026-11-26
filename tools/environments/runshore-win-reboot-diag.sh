#!/usr/bin/env bash
# runshore-win-reboot-diag.sh
# WHERE TO RUN: on the Mac, in Terminal. Reaches the Windows laptop + WSL by itself
# (ssh runshore-laptop). READ-ONLY: changes nothing, starts nothing.
# WHY: after a laptop reboot the RunShore UI did not come up. This shows whether
# the logon task "RunShore WSL autostart" ran, and what runshore-stack.service did.
set -u
TS=$(date +%Y%m%d-%H%M%S)
REPO="$HOME/platform-db-macos-rel_v1"; mkdir -p "$REPO/logs/environments"
LOG="$REPO/logs/environments/runshore-win-reboot-diag-$TS.log"
DISTRO="RunShore-Ubuntu-24.04"; TASK="RunShore WSL autostart"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 runshore-laptop)
exec > >(tee "$LOG") 2>&1
step()  { printf '\n==== %s ====\n' "$*"; }
clean() { tr -d '\000\r' | grep -av -E '^(\*\* (WARNING|This session|The server)|#< CLIXML|<Objs )'; }
win_raw() { echo "+ [Windows] $1"; "${SSH[@]}" "$1" 2>&1 | clean | sed 's/^/    /'; }
win_ps() { echo "+ [Windows PowerShell] $1"; printf '%s\n' "$2" | sed 's/^/    | /'
  local enc; enc=$(printf '%s' "$2" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
  "${SSH[@]}" "powershell -NoProfile -NonInteractive -EncodedCommand $enc" 2>&1 | clean | sed 's/^/    /'; }

PS=$(cat <<'PS_EOF'
$ProgressPreference = 'SilentlyContinue'
$os = Get-CimInstance Win32_OperatingSystem
"Windows booted   : " + $os.LastBootUpTime
"now              : " + (Get-Date)
"logged-on user   : " + (Get-CimInstance Win32_ComputerSystem).UserName
$t = Get-ScheduledTask -TaskName '__TASK__' -ErrorAction SilentlyContinue
if (-not $t) { "task             : NOT FOUND" } else {
  $i = $t | Get-ScheduledTaskInfo
  "task state       : " + $t.State
  "task runs as     : " + $t.Principal.UserId + "  (logon type " + $t.Principal.LogonType + ")"
  "task trigger     : " + (($t.Triggers | ForEach-Object { $_.CimClass.CimClassName + ' user=' + $_.UserId }) -join '; ')
  "task action      : " + $t.Actions[0].Execute + " " + $t.Actions[0].Arguments
  "task last run    : " + $i.LastRunTime
  "task last result : " + $i.LastTaskResult + "  (0 = OK, 267009 = still running, 267011 = never ran)"
}
PS_EOF
)
step "1. Windows: boot time, who is logged on, the logon task"
win_ps "boot, user, task '$TASK'" "${PS//__TASK__/$TASK}"

step "2. WSL state"
win_raw "wsl.exe -l -v"
win_raw "wsl.exe -d $DISTRO --exec cat /proc/uptime"

step "3. runshore-stack.service since this boot"
win_raw "wsl.exe -d $DISTRO --user root --exec systemctl is-enabled runshore-stack.service"
win_raw "wsl.exe -d $DISTRO --user root --exec systemctl is-active runshore-stack.service"
win_raw "wsl.exe -d $DISTRO --user root --exec systemctl --no-pager -n 0 status runshore-stack.service"
win_raw "wsl.exe -d $DISTRO --user root --exec journalctl --no-pager -b -u runshore-stack.service -n 40"
win_raw "wsl.exe -d $DISTRO --user root --exec systemctl --no-pager --failed"
win_raw "wsl.exe -d $DISTRO --user root --exec systemctl is-active k3s"

step "4. UI now"
echo "+ [Windows] curl.exe http://127.0.0.1:5173/"
echo "    HTTP $("${SSH[@]}" 'curl.exe -s -o NUL --connect-timeout 5 -w "%{http_code}" http://127.0.0.1:5173/' 2>/dev/null | tr -d '\000\r' | tail -c 3)"
echo; echo "Log: $LOG"; pbcopy < "$LOG" && echo "Log copied to the clipboard."
