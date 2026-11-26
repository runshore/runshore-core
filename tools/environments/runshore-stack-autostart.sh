#!/usr/bin/env bash
RS_LOCAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel 2>/dev/null)/local/machines.env"; [ -f "$RS_LOCAL_ENV" ] && . "$RS_LOCAL_ENV"  # this machine's users, paths, addresses (not committed)
# runshore-stack-autostart.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-stack-autostart.sh
# DOCS: docs/windows-wsl/Windows-WSL2-Runbook.md
#
# WHERE TO RUN: on the Mac, in Terminal. It reaches the Linux Lima VM
# (limactl shell runshore-linux) and the Windows laptop + WSL (ssh runshore-laptop)
# by itself.
#
# WHAT IT DOES (consistency: same service on Linux and Windows-WSL):
#   1. Linux Lima VM : installs + enables systemd unit runshore-stack.service
#                      (runs manage-stack.sh start at boot), then starts it now.
#   2. Windows WSL   : installs + enables the same unit (starts at next distro boot).
#   3. Windows       : .wslconfig gets [general] instanceIdleTimeout=-1 and
#                      [wsl2] vmIdleTimeout=-1 so WSL stops shutting the distro down
#                      when no session is open. Existing memory/swap lines are kept.
#   4. Windows       : scheduled task "RunShore WSL autostart" runs at logon
#                      %LOCALAPPDATA%\RunShore\runshore-logon.ps1: boots the distro, waits
#                      for the UI (up to 5 min), then opens http://127.0.0.1:5173/ in Chrome
#                      (default browser if Chrome is missing). Log: runshore-logon.log there.
#                      If the UI already answers, the task is run once now as a test.
#   5. Windows       : wsl --shutdown once (needed for .wslconfig), boot the distro,
#                      wait for the UI, then wait 45 s with NO session open and check
#                      it is still up (the test that failed this morning).
# Option: RUNSHORE_ONLY=windows skips the Linux step.
# Idempotent: re-running changes only what is missing. Backups: *.bak-<time>.
# The Mac is not changed. Nothing is committed. Log goes to the clipboard.

set -u
TS=$(date +%Y%m%d-%H%M%S)
LOG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/logs/environments"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/runshore-stack-autostart-$(date +%Y%m%d-%H%M%S).log"
LIMA_VM="runshore-linux"; LINUX_USER="${RS_LINUX_USER:?set in local/machines.env}"   # Lima user = Mac user; only the home dir has .linux
LINUX_REPO="${RS_LINUX_REPO:?set in local/machines.env}"
WIN_HOST="runshore-laptop"; DISTRO="RunShore-Ubuntu-24.04"; WIN_USER="${RS_WIN_USER:?set in local/machines.env}"
WIN_REPO="${RS_WIN_REPO:?set in local/machines.env}"
TASK="RunShore WSL autostart"
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST")

exec > >(tee "$LOG") 2>&1
step()  { printf '\n==== %s ====\n' "$*"; }
clean() { tr -d '\000\r' | grep -av -E '^(\*\* (WARNING|This session|The server)|#< CLIXML|<Objs )'; }
win_raw() { echo "+ [Windows] $1"; "${SSH[@]}" "$1" 2>&1 | clean; }
win_ps() {  # $1 = label, $2 = PowerShell code (shown, then sent base64-encoded)
  echo "+ [Windows PowerShell] $1"; printf '%s\n' "$2" | sed 's/^/    | /'
  local enc; enc=$(printf '%s' "$2" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
  "${SSH[@]}" "powershell -NoProfile -NonInteractive -EncodedCommand $enc" 2>&1 | clean
}
win_code() { "${SSH[@]}" 'curl.exe -s -o NUL --connect-timeout 5 -w "%{http_code}" http://127.0.0.1:5173/' 2>/dev/null | tr -d '\000\r' | tail -c 3; }
win_state() { "${SSH[@]}" "wsl.exe -l -v" 2>/dev/null | tr -d '\000\r' | awk -v d="$DISTRO" '{gsub(/\*/,"")} $1==d{print $2}'; }

# ---------------------------------------------------------------------------
# Unit installer, run as root inside Linux/WSL. Args: user repo timestamp start_now
UNIT_SCRIPT=$(cat <<'REMOTE_EOF'
set -u
U="$1"; R="$2"; TS="$3"; NOW="$4"
UNIT=/etc/systemd/system/runshore-stack.service
MS="$R/scripts/runtime/manage-stack.sh"
echo "  machine: $(hostname)   user: $U   repo: $R"
[ -x "$MS" ] || { echo "RESULT=FAIL $MS missing or not executable"; exit 0; }
if ! id "$U" >/dev/null 2>&1; then
  O=$(stat -c %U "$R"); echo "  user '$U' does not exist here -> using the repo owner '$O'"; U="$O"
fi
echo "  + id $U"; id "$U" | sed 's/^/    /'
[ "$(ps -o comm= -p 1)" = systemd ] || { echo "RESULT=FAIL systemd is not running (PID 1 is $(ps -o comm= -p 1))"; exit 0; }
NEW=$(cat <<UNIT_EOF
[Unit]
Description=RunShore application stack (Node proxy :9999, Vite UI :5173, Go backend :8080)
After=network-online.target k3s.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=$U
WorkingDirectory=$R/scripts/runtime
ExecStart=/bin/bash -lc '$MS start'
ExecStop=/bin/bash -lc '$MS stop'
TimeoutStartSec=300

[Install]
WantedBy=multi-user.target
UNIT_EOF
)
if [ -f "$UNIT" ] && [ "$(cat "$UNIT")" = "$NEW" ]; then
  echo "  unit already in place and identical -> no change (idempotent)"
else
  if [ -f "$UNIT" ]; then echo "  + cp -p $UNIT $UNIT.bak-$TS"; cp -p "$UNIT" "$UNIT.bak-$TS"; fi
  echo "  + write $UNIT"; printf '%s\n' "$NEW" > "$UNIT"
fi
echo "  --- $UNIT ---"; sed 's/^/    /' "$UNIT"
echo "  + systemctl daemon-reload"; systemctl daemon-reload
echo "  + systemctl enable runshore-stack.service"; systemctl enable runshore-stack.service 2>&1 | sed 's/^/    /'
if [ "$NOW" = yes ]; then
  if systemctl is-active --quiet runshore-stack.service; then
    echo "  service already active -> not restarted"
  else
    echo "  + systemctl start runshore-stack.service"
    systemctl start runshore-stack.service 2>&1 | sed 's/^/    /'
  fi
  sleep 8
  printf '  + curl http://127.0.0.1:5173/ -> HTTP %s\n' "$(curl -s -o /dev/null --max-time 5 -w '%{http_code}' http://127.0.0.1:5173/)"
fi
echo "  enabled: $(systemctl is-enabled runshore-stack.service)   active: $(systemctl is-active runshore-stack.service)"
if [ "$(systemctl is-enabled runshore-stack.service)" != enabled ]; then echo "RESULT=FAIL not enabled"
elif [ "$NOW" = yes ] && ! systemctl is-active --quiet runshore-stack.service; then
  echo "  --- last journal lines ---"; journalctl -u runshore-stack.service -n 25 --no-pager 2>&1 | sed 's/^/    /'
  echo "RESULT=FAIL enabled but did not start"
else echo "RESULT=OK"; fi
REMOTE_EOF
)
UNIT_B64=$(printf '%s' "$UNIT_SCRIPT" | base64 | tr -d '\n')

PS_WSLCONFIG=$(cat <<'PS_EOF'
$ProgressPreference = 'SilentlyContinue'
$f = Join-Path $env:USERPROFILE '.wslconfig'
$want = @(@('general','instanceIdleTimeout','-1'), @('wsl2','vmIdleTimeout','-1'))
$lines = [System.Collections.Generic.List[string]]::new()
if (Test-Path $f) { foreach ($l in (Get-Content $f)) { $lines.Add($l) } }
'--- .wslconfig before ---'; if ($lines.Count) { $lines } else { '(no file)' }
$changed = $false
foreach ($w in $want) {
  $sec = $w[0]; $key = $w[1]; $val = $w[2]
  $h = -1; for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -ieq "[$sec]") { $h = $i; break } }
  if ($h -lt 0) {
    if ($lines.Count -gt 0 -and $lines[$lines.Count-1].Trim() -ne '') { $lines.Add('') }
    $lines.Add("[$sec]"); $lines.Add("$key=$val"); $changed = $true; continue
  }
  $end = $lines.Count; for ($j = $h+1; $j -lt $lines.Count; $j++) { if ($lines[$j].Trim() -match '^\[') { $end = $j; break } }
  $k = -1; for ($j = $h+1; $j -lt $end; $j++) { if ($lines[$j] -match "^\s*$key\s*=") { $k = $j; break } }
  if ($k -ge 0) { if ($lines[$k].Trim() -ne "$key=$val") { $lines[$k] = "$key=$val"; $changed = $true } }
  else { $lines.Insert($h+1, "$key=$val"); $changed = $true }
}
if ($changed) {
  if (Test-Path $f) { Copy-Item $f "$f.bak-__TS__"; "+ backup: $f.bak-__TS__" }
  [IO.File]::WriteAllLines($f, $lines); 'RESULT=CHANGED'
} else { 'RESULT=UNCHANGED (already set)' }
'--- .wslconfig after ---'; Get-Content $f
PS_EOF
)
PS_WSLCONFIG=${PS_WSLCONFIG//__TS__/$TS}

PS_LOGON=$(cat <<'PS_EOF'
$dir = Join-Path $env:LOCALAPPDATA 'RunShore'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
$f = Join-Path $dir 'runshore-logon.ps1'
$body = @'
# RunShore logon script, written by tools/environments/runshore-stack-autostart.sh
# Boots the WSL distro, waits for the RunShore UI, then opens it in Chrome.
$url = 'http://127.0.0.1:5173/'; $log = Join-Path $env:LOCALAPPDATA 'RunShore\runshore-logon.log'
function Say($m) { "$(Get-Date -Format s) $m" | Out-File $log -Append -Encoding utf8 }
"$(Get-Date -Format s) logon script start" | Out-File $log -Encoding utf8
wsl.exe -d __DISTRO__ --exec /bin/true
$ok = $false
for ($i = 1; $i -le 60; $i++) {
  try { if ((Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 5).StatusCode -eq 200) { $ok = $true; break } } catch {}
  Start-Sleep -Seconds 5
}
if ($ok) { Say "UI ready after $(($i - 1) * 5) s" } else { Say "UI not ready after 5 min: Chrome not opened" }
if ($ok) {
  $c = 'HKCU:', 'HKLM:' | ForEach-Object { (Get-ItemProperty "$_\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe" -ErrorAction SilentlyContinue).'(default)' } | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  if ($c) { Start-Process $c $url; Say "opened $url in Chrome" } else { Start-Process $url; Say "Chrome not found: opened $url in the default browser" }
}
'@
$old = if (Test-Path $f) { Get-Content $f -Raw } else { '' }
if ($old.TrimEnd() -eq $body.TrimEnd()) { "logon script unchanged: $f"; 'RESULT=UNCHANGED' }
else { Set-Content -Path $f -Value $body -Encoding UTF8; "logon script written: $f"; 'RESULT=OK' }
PS_EOF
)
PS_LOGON=${PS_LOGON//__DISTRO__/$DISTRO}

PS_TASK=$(cat <<'PS_EOF'
$ProgressPreference = 'SilentlyContinue'
$name = '__TASK__'
$who  = "$env:COMPUTERNAME\$env:USERNAME"
$f    = Join-Path $env:LOCALAPPDATA 'RunShore\runshore-logon.ps1'
$arg  = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$f`""
$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
$t = New-ScheduledTaskTrigger -AtLogOn -User $who
$p = New-ScheduledTaskPrincipal -UserId $who -LogonType Interactive -RunLevel Limited
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
try {
  Register-ScheduledTask -TaskName $name -Action $a -Trigger $t -Principal $p -Settings $s -Force -ErrorAction Stop | Out-Null
  $x = Get-ScheduledTask -TaskName $name
  "task: $($x.TaskName)   state: $($x.State)   user: $who   runs: powershell.exe $arg"
  'RESULT=OK'
} catch { "RESULT=FAIL $($_.Exception.Message)" }
PS_EOF
)
PS_TASKTEST=$(cat <<'PS_EOF'
$ProgressPreference = 'SilentlyContinue'
$log = Join-Path $env:LOCALAPPDATA 'RunShore\runshore-logon.log'
Start-ScheduledTask -TaskName '__TASK__'
for ($i = 0; $i -lt 24; $i++) { Start-Sleep -Seconds 5; if ((Test-Path $log) -and (Select-String -Path $log -Pattern 'opened|UI ready: False' -Quiet)) { break } }
'--- ' + $log + ' ---'; if (Test-Path $log) { Get-Content $log } else { '(no log yet)' }
$i2 = Get-ScheduledTaskInfo -TaskName '__TASK__'
'task last run: ' + $i2.LastRunTime + '   last result: ' + $i2.LastTaskResult
if ((Test-Path $log) -and (Select-String -Path $log -Pattern 'opened' -Quiet)) { 'RESULT=OK' } else { 'RESULT=FAIL see the log above' }
PS_EOF
)
PS_TASKTEST=${PS_TASKTEST//__TASK__/$TASK}
PS_TASK=${PS_TASK//__TASK__/$TASK}; PS_TASK=${PS_TASK//__DISTRO__/$DISTRO}

SUMMARY=()
res() { printf '%s\n' "$1" | sed -n 's/^RESULT=//p' | tail -1; }

# ---------------------------------------------------------------------------
echo "This will:"
echo "  - add + start runshore-stack.service in the Linux Lima VM"
echo "  - add runshore-stack.service in Windows WSL, set .wslconfig idle timeouts,"
echo "    add a Windows logon task, then run 'wsl --shutdown' ONCE on the laptop"
echo "    (all WSL distros stop for a moment, incl. k3s; they come back on boot)."
echo "Backups are made. The Mac is not changed. Nothing is committed."
read -r -p "Go ahead? (Type y and Enter. Do not paste other commands while this waits.) " GO
[ "$GO" = y ] || { echo "Stopped, nothing changed."; exit 0; }

if [ "${RUNSHORE_ONLY:-}" = windows ]; then
  step "1/5 Linux: skipped (RUNSHORE_ONLY=windows)"; SUMMARY+=("Linux unit           : skipped")
else
step "1/5 Linux Lima VM $LIMA_VM: install, enable and start runshore-stack.service"
echo "+ limactl shell --workdir / $LIMA_VM sudo bash -s -- $LINUX_USER $LINUX_REPO $TS yes"
OUT=$(printf '%s' "$UNIT_SCRIPT" | limactl shell --workdir / "$LIMA_VM" sudo bash -s -- "$LINUX_USER" "$LINUX_REPO" "$TS" yes 2>&1)
echo "$OUT"; SUMMARY+=("Linux unit           : $(res "$OUT")")
printf '+ [Mac] curl http://127.0.0.1:5173/ (Lima forwards the port to the Mac) -> HTTP %s\n' \
  "$(curl -s -o /dev/null --max-time 5 -w '%{http_code}' http://127.0.0.1:5173/)"
fi

step "2/5 Windows WSL $DISTRO: install and enable runshore-stack.service"
echo "+ ssh $WIN_HOST wsl.exe -d $DISTRO --user root --exec /bin/bash -c '<unit installer> $WIN_USER $WIN_REPO $TS no'"
OUT=$("${SSH[@]}" "wsl.exe -d $DISTRO --user root --exec /bin/bash -c \"echo $UNIT_B64 | base64 -d | bash -s -- $WIN_USER $WIN_REPO $TS no\"" 2>&1 | clean)
echo "$OUT"; R2=$(res "$OUT"); SUMMARY+=("WSL unit             : ${R2:-NO_ANSWER}")
if [ "$R2" != OK ]; then
  echo; echo "WSL unit not in place, so .wslconfig, the task and wsl --shutdown are skipped."
  printf '\n==== SUMMARY ====\n'; printf '%s\n' "${SUMMARY[@]}"; pbcopy < "$LOG"; exit 1
fi

step "3/5 Windows .wslconfig: stop idle shutdown"
OUT=$(win_ps "edit %USERPROFILE%\\.wslconfig" "$PS_WSLCONFIG"); echo "$OUT"
R3=$(res "$OUT"); SUMMARY+=(".wslconfig           : $R3")

step "4/5 Windows scheduled task: at logon boot the distro, wait for the UI, open it in Chrome"
OUT=$(win_ps "write %LOCALAPPDATA%\\RunShore\\runshore-logon.ps1" "$PS_LOGON"); echo "$OUT"
SUMMARY+=("logon script         : $(res "$OUT")")
OUT=$(win_ps "register task '$TASK'" "$PS_TASK"); echo "$OUT"
SUMMARY+=("logon task           : $(res "$OUT")")
if [ "$(win_code)" = 200 ]; then
  echo "  UI already answers 200 -> test the task now (Chrome opens on the laptop)"
  OUT=$(win_ps "run task '$TASK' now and read its log" "$PS_TASKTEST"); echo "$OUT"
  SUMMARY+=("logon task test      : $(res "$OUT")")
fi

step "5/5 Windows: apply (wsl --shutdown), boot, verify"
PRE=$(win_code)
if [ "${R3%% *}" = UNCHANGED ] && [ "$PRE" = 200 ]; then
  echo "  .wslconfig already set and the UI already answers 200 from Windows"
  echo "  -> NOT running wsl --shutdown (it would interrupt the working stack). Idempotent skip."
  SUMMARY+=("Windows apply        : skipped (already working, HTTP 200)")
  step "SUMMARY"; printf '%s\n' "${SUMMARY[@]}"
  echo "Log: $LOG"; pbcopy < "$LOG" && echo "Full log copied to the clipboard."; exit 0
fi
win_raw "wsl.exe -l -v"
win_raw "wsl.exe --shutdown"
echo "  waiting 10 s (WSL needs ~8 s to apply .wslconfig)"; sleep 10
win_raw "wsl.exe -d $DISTRO --exec /bin/true"
echo "  waiting for the UI from Windows (up to 150 s; k3s + Go + Vite start after a cold boot)"
CODE=000
for i in $(seq 1 30); do
  CODE=$(win_code); printf '    %3ss  Windows -> HTTP %s\n' $((i*5)) "${CODE:-000}"
  [ "$CODE" = 200 ] && break; sleep 5
done
SUMMARY+=("UI after boot        : HTTP ${CODE:-000}")

echo "  idle test: no WSL session open for 45 s (this is what killed it this morning)"
sleep 45
ST=$(win_state); CODE2=$(win_code)
echo "  after 45 s idle: distro $ST, Windows -> HTTP ${CODE2:-000}"
SUMMARY+=("after 45 s idle      : distro ${ST:-?}, HTTP ${CODE2:-000}")

echo "+ [WSL] systemctl status runshore-stack.service (last lines)"
"${SSH[@]}" "wsl.exe -d $DISTRO --user root --exec systemctl --no-pager -n 8 status runshore-stack.service" 2>&1 | clean | sed 's/^/    /'

step "SUMMARY"
printf '%s\n' "${SUMMARY[@]}"
if [ "${CODE2:-}" = 200 ] && [ "$ST" = Running ]; then
  echo "PASS: the Windows UI stays up with no session open. Open http://127.0.0.1:5173/ in Edge."
else
  echo "NOT YET: see the lines above."
fi
echo "Log: $LOG"
pbcopy < "$LOG" && echo "Full log copied to the clipboard."
