#!/usr/bin/env bash
# runshore-wsl-memory.sh
# HOW : bash ~/platform-db-macos-rel_v1/tools/environments/runshore-wsl-memory.sh
# DOCS: docs/windows-wsl/Windows-WSL2-Runbook.md, docs/troubleshooting.md (slow kubectl on WSL)
#
# WHERE TO RUN: on the Mac, in Terminal. It reaches the Windows laptop and its WSL
# distro by itself (ssh runshore-laptop). The Mac and the Linux VM are not changed.
#
# WHAT IT DOES
#   1. Reads (no changes): Windows RAM and free RAM, %USERPROFILE%\.wslconfig,
#      WSL memory (free -m), memory stalls (/proc/pressure/memory).
#   2. Works out a limit: Windows RAM minus 4 GB for Windows itself, at most 12 GB.
#   3. Only if that is MORE than WSL has now, and only after you type y:
#      sets [wsl2] memory=<N>GB in .wslconfig (backup .wslconfig.bak-<time>;
#      every other line is kept), runs wsl --shutdown (RunShore on Windows stops for
#      about 1-2 minutes), boots the distro, waits for the UI, checks the new size.
# Idempotent: re-running when the limit is already set changes nothing.
# Log: logs/environments/runshore-wsl-memory-<time>.log, also copied to the clipboard.

set -u
TS=$(date +%Y%m%d-%H%M%S)
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOG_DIR="$REPO/logs/environments"; mkdir -p "$LOG_DIR"; LOG="$LOG_DIR/runshore-wsl-memory-$TS.log"
WIN_HOST="${RS_WIN_HOST:-runshore-laptop}"; DISTRO="RunShore-Ubuntu-24.04"
KEEP_GB=4; MAX_GB=12
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 "$WIN_HOST")

exec > >(tee "$LOG") 2>&1
step()  { printf '\n==== %s ====\n' "$*"; }
clean() { tr -d '\000\r' | grep -av -E '^(\*\* (WARNING|This session|The server)|#< CLIXML|<Objs )'; }
win_raw() { echo "+ [Windows] $1" >&2; "${SSH[@]}" "$1" 2>&1 | clean; }
win_ps() {  # $1 = label, $2 = PowerShell code (shown, then sent base64-encoded)
  echo "+ [Windows PowerShell] $1" >&2; printf '%s\n' "$2" | sed 's/^/    | /' >&2
  local enc; enc=$(printf '%s' "$2" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
  "${SSH[@]}" "powershell -NoProfile -NonInteractive -EncodedCommand $enc" 2>&1 | clean
}
win_code() { "${SSH[@]}" 'curl.exe -s -o NUL --connect-timeout 5 -w "%{http_code}" http://127.0.0.1:5173/' 2>/dev/null | tr -d '\000\r' | tail -c 3; }
val() { printf '%s\n' "$1" | awk -F= -v k="$2" '$1==k{print $2; exit}'; }
finish() { echo; echo "Log: $LOG"; pbcopy < "$LOG" 2>/dev/null && echo "Log copied to the clipboard."; exit "${1:-0}"; }

PS_FACTS=$(cat <<'PS_EOF'
$ProgressPreference = 'SilentlyContinue'
$cs = Get-CimInstance Win32_ComputerSystem; $os = Get-CimInstance Win32_OperatingSystem
"RAM_MB=" + [math]::Floor($cs.TotalPhysicalMemory / 1MB)
"WINFREE_MB=" + [math]::Floor($os.FreePhysicalMemory / 1KB)
"CPUS=" + $cs.NumberOfLogicalProcessors
$f = Join-Path $env:USERPROFILE '.wslconfig'
'--- .wslconfig ---'; if (Test-Path $f) { Get-Content $f } else { '(no file)' }
PS_EOF
)

PS_SET=$(cat <<'PS_EOF'
$ProgressPreference = 'SilentlyContinue'
$f = Join-Path $env:USERPROFILE '.wslconfig'
$want = @(@('wsl2','memory','__MEM__GB'))
$lines = [System.Collections.Generic.List[string]]::new()
if (Test-Path $f) { foreach ($l in (Get-Content $f)) { $lines.Add($l) } }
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

step "1. Read the current state (no changes)"
FACTS=$(win_ps "Windows RAM, CPUs and .wslconfig" "$PS_FACTS"); echo "$FACTS" | sed 's/^/    /'
RAM_MB=$(val "$FACTS" RAM_MB); WINFREE_MB=$(val "$FACTS" WINFREE_MB)
case "$RAM_MB" in ''|*[!0-9]*) echo "Could not read the Windows RAM (laptop reachable? ssh $WIN_HOST). Nothing changed."; finish 1;; esac
FREE=$(win_raw "wsl.exe -d $DISTRO --exec free -m"); echo "$FREE" | sed 's/^/    /'
PSI=$(win_raw "wsl.exe -d $DISTRO --exec cat /proc/pressure/memory"); echo "$PSI" | sed 's/^/    /'
WSL_MB=$(printf '%s\n' "$FREE" | awk '/^Mem:/{print $2; exit}')
AVAIL_MB=$(printf '%s\n' "$FREE" | awk '/^Mem:/{print $7; exit}')
case "$WSL_MB" in ''|*[!0-9]*) echo "Could not read WSL memory (distro $DISTRO). Nothing changed."; finish 1;; esac
STALL_S=$(printf '%s\n' "$PSI" | awk '/^full/{for(i=1;i<=NF;i++) if($i~/^total=/){split($i,a,"="); printf "%.0f", a[2]/1000000}}')

RAM_GB=$(( (RAM_MB + 512) / 1024 )); WSL_GB=$(( (WSL_MB + 512) / 1024 ))
TARGET=$(( RAM_GB - KEEP_GB )); [ "$TARGET" -gt "$MAX_GB" ] && TARGET=$MAX_GB
CUR_SET=$(printf '%s\n' "$FACTS" | awk 'BEGIN{IGNORECASE=1} /^\[/{s=tolower($0)} s=="[wsl2]" && /^[ \t]*memory[ \t]*=/{sub(/^[^=]*=[ \t]*/,""); print; exit}')

step "2. Result"
echo "  Windows RAM          : ${RAM_GB} GB  (free now: $(( ${WINFREE_MB:-0} / 1024 )) GB)"
echo "  WSL memory now       : ${WSL_GB} GB  (available now: ${AVAIL_MB:-?} MB; .wslconfig memory=${CUR_SET:-not set})"
echo "  memory stalls        : ${STALL_S:-?} s in total since WSL booted (full)"
echo "  suggested WSL limit  : ${TARGET} GB  (RAM ${RAM_GB} - ${KEEP_GB} for Windows, at most ${MAX_GB})"

if [ "$TARGET" -le "$WSL_GB" ]; then
  if [ "$CUR_SET" = "${TARGET}GB" ] || [ "$TARGET" -eq "$WSL_GB" ]; then
    echo "  -> WSL already has ${WSL_GB} GB. Nothing to change (idempotent)."
  else
    echo "  -> The laptop has no room to give WSL more than ${WSL_GB} GB. Nothing changed."
    echo "     Options: more RAM in the laptop, or run fewer things at once on Windows."
  fi
  finish 0
fi

echo
echo "  This sets [wsl2] memory=${TARGET}GB, then runs wsl --shutdown."
echo "  RunShore on Windows stops for about 1-2 minutes and comes back by itself."
printf 'Set WSL memory to %s GB? (Type y and Enter. Do not paste other commands while this waits.) ' "$TARGET"
if [ -n "${RS_TEST_ANSWER:-}" ]; then ANS=$RS_TEST_ANSWER; else read -r ANS </dev/tty || ANS=""; fi
[ "$ANS" = y ] || { echo "  not changed."; finish 0; }

step "3. Change .wslconfig"
PS=${PS_SET//__MEM__/$TARGET}; PS=${PS//__TS__/$TS}
OUT=$(win_ps "set [wsl2] memory=${TARGET}GB in %USERPROFILE%\\.wslconfig" "$PS"); echo "$OUT" | sed 's/^/    /'
printf '%s\n' "$OUT" | grep -q '^RESULT=' || { echo "  .wslconfig change did not report a result. Stopping before wsl --shutdown."; finish 1; }

step "4. Restart WSL and wait for RunShore"
win_raw "wsl.exe --shutdown" | sed 's/^/    /'
echo "  waiting 10 s (WSL needs ~8 s to apply .wslconfig)"; sleep 10
win_raw "wsl.exe -d $DISTRO --exec /bin/true" | sed 's/^/    /'
echo "  waiting for the UI from Windows (up to 150 s; k3s + Go + Vite start after a cold boot)"
CODE=000
for i in $(seq 1 30); do
  CODE=$(win_code); printf '    %3ss  Windows -> HTTP %s\n' $((i*5)) "${CODE:-000}"
  [ "$CODE" = 200 ] && break; sleep 5
done
NEW=$(win_raw "wsl.exe -d $DISTRO --exec free -m"); echo "$NEW" | sed 's/^/    /'
NEW_MB=$(printf '%s\n' "$NEW" | awk '/^Mem:/{print $2; exit}'); NEW_GB=$(( (${NEW_MB:-0} + 512) / 1024 ))

step "SUMMARY"
echo "  WSL memory : ${WSL_GB} GB -> ${NEW_GB} GB (wanted ${TARGET})"
echo "  UI         : HTTP ${CODE:-000}"
if [ "$NEW_GB" -ge "$TARGET" ] && [ "${CODE:-}" = 200 ]; then echo "PASS"; finish 0
else echo "NOT YET: see the lines above. Undo: copy %USERPROFILE%\\.wslconfig.bak-$TS back, then wsl --shutdown."; finish 1; fi
