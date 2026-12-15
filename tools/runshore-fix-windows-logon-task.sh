#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$ROOT" ]]; then
  echo "[FAIL] Run this from inside the RunShore repository."
  exit 1
fi
cd "$ROOT"
EXPECTED_BRANCH="work/containerd-runtime"
ACTUAL_BRANCH="$(git branch --show-current)"
if [[ "$ACTUAL_BRANCH" != "$EXPECTED_BRANCH" ]]; then
  echo "[FAIL] Expected branch $EXPECTED_BRANCH; found $ACTUAL_BRANCH."
  exit 1
fi
FILE="scripts/install/windows/prepare_windows_host.ps1"
if [[ ! -f "$FILE" ]]; then
  echo "[FAIL] Missing $FILE"
  exit 1
fi
command -v python3 >/dev/null 2>&1 || { echo "[FAIL] python3 is required."; exit 1; }
TMP="$(mktemp "${TMPDIR:-/tmp}/runshore-logon-task.XXXXXX")"
trap 'rm -f "$TMP"' EXIT

python3 - "$FILE" "$TMP" <<'PY'
from pathlib import Path
import sys, stat

src = Path(sys.argv[1])
out = Path(sys.argv[2])
text = src.read_text(encoding="utf-8")
start = "function Code($t) { ($t -split \"`r?`n\" | Where-Object { $_.Trim() -and -not $_.TrimStart().StartsWith('#') }) -join \"`n\" }"
end = "\n# ---- Next\nStep 'READY'"
if text.count(start) != 1 or text.count(end) != 1:
    raise SystemExit("[FAIL] Could not uniquely locate the scheduled-task block; no change prepared.")
left = text.index(start)
right = text.index(end, left)
old = text[left:right]
if "function Get-RunShoreAccountKey" in old or "RunShoreTaskValidationFailed" in old:
    raise SystemExit("[FAIL] Scheduled-task validation patch appears already present; refusing to apply twice.")

new = r'''function Code($t) { ($t -split "`r?`n" | Where-Object { $_.Trim() -and -not $_.TrimStart().StartsWith('#') }) -join "`n" }
function Get-RunShoreAccountKey([string]$name) {
  if (-not $name) { return '' }
  if ($name -match '^S-\d-') { return $name.ToUpperInvariant() }
  try {
    return ([System.Security.Principal.NTAccount]::new($name)).Translate([System.Security.Principal.SecurityIdentifier]).Value
  } catch {
    return $name.ToUpperInvariant()
  }
}
function Get-RunShoreTaskIssues($candidate, [string]$scriptPath, [string]$expectedUser) {
  $issues = New-Object System.Collections.Generic.List[string]
  if (-not $candidate) { $issues.Add('scheduled task is missing'); return $issues }
  if (-not $candidate.Enabled) { $issues.Add('scheduled task is disabled') }

  if (@($candidate.Actions).Count -ne 1) {
    $issues.Add('expected exactly one PowerShell action')
  } else {
    $action = @($candidate.Actions)[0]
    if ([IO.Path]::GetFileName([string]$action.Execute) -ine 'powershell.exe') {
      $issues.Add("unexpected task executable: $($action.Execute)")
    }
    $expectedArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`""
    if ([string]::Compare(([string]$action.Arguments).Trim(), $expectedArgs, $true) -ne 0) {
      $issues.Add('task arguments do not point to the expected RunShore logon script')
    }
  }

  if (@($candidate.Triggers).Count -ne 1) {
    $issues.Add('expected exactly one logon trigger')
  } else {
    $trigger = @($candidate.Triggers)[0]
    $triggerClass = ''
    try { $triggerClass = [string]$trigger.CimClass.CimClassName } catch {}
    if ($triggerClass -notmatch 'LogonTrigger$') { $issues.Add("unexpected trigger type: $triggerClass") }
    if ((Get-RunShoreAccountKey ([string]$trigger.UserId)) -ne (Get-RunShoreAccountKey $expectedUser)) {
      $issues.Add("logon trigger user does not match $expectedUser")
    }
  }

  $principal = $candidate.Principal
  if ((Get-RunShoreAccountKey ([string]$principal.UserId)) -ne (Get-RunShoreAccountKey $expectedUser)) {
    $issues.Add("task principal does not match $expectedUser")
  }
  if ([string]$principal.LogonType -notmatch 'Interactive') { $issues.Add("expected Interactive logon; found $($principal.LogonType)") }
  if ([string]$principal.RunLevel -notmatch 'Limited') { $issues.Add("expected Limited run level; found $($principal.RunLevel)") }
  return $issues
}

$same = (Test-Path -LiteralPath $ps1) -and ((Code (Get-Content -LiteralPath $ps1 -Raw)) -eq (Code $body))
$who2 = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$RunShoreTaskValidationFailed = $false
if ($task -and $same) {
  $taskIssues = @(Get-RunShoreTaskIssues $task $ps1 $who2)
  if ($taskIssues.Count -eq 0) {
    Row PASS 'logon task' "verified for $who2 ($ps1)"
  } else {
    Row FAIL 'logon task' 'existing task configuration does not match the required RunShore settings; left unchanged'
    $taskIssues | ForEach-Object { Write-Host "    - $_" }
    $RunShoreTaskValidationFailed = $true
  }
} elseif ($task) {
  Row FAIL 'logon task' 'existing task or its logon script differs from the required configuration; left unchanged for review'
  $RunShoreTaskValidationFailed = $true
} elseif ($CheckOnly) {
  Row TODO 'logon task' 'missing -- would be added'
} else {
  New-Item -ItemType Directory -Force -Path (Split-Path $ps1) | Out-Null
  Cmd "write $ps1"; Set-Content -Path $ps1 -Value $body -Encoding UTF8
  $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ps1`""
  Cmd "Register-ScheduledTask 'RunShore WSL autostart' (at logon of $who2)"
  try {
    Register-ScheduledTask -TaskName 'RunShore WSL autostart' -Force -ErrorAction Stop `
      -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg) `
      -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $who2) `
      -Principal (New-ScheduledTaskPrincipal -UserId $who2 -LogonType Interactive -RunLevel Limited) `
      -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)) | Out-Null
    $task = Get-ScheduledTask -TaskName 'RunShore WSL autostart' -ErrorAction Stop
    $taskIssues = @(Get-RunShoreTaskIssues $task $ps1 $who2)
    if ($taskIssues.Count -eq 0) {
      Row OK 'logon task' "registered and verified for $who2"
    } else {
      Row FAIL 'logon task' 'registered, but the resulting task does not match the required configuration'
      $taskIssues | ForEach-Object { Write-Host "    - $_" }
      $RunShoreTaskValidationFailed = $true
    }
  } catch {
    Row FAIL 'logon task' $_.Exception.Message
    $RunShoreTaskValidationFailed = $true
  }
}
if ($RunShoreTaskValidationFailed) {
  Row FAIL 'Windows preparation' 'logon startup is not correctly configured; not reporting the PC as ready'
  Finish 1
}
'''
text = text[:left] + new + text[right:]
out.write_text(text, encoding="utf-8", newline="")
print("[OK] Prepared explicit logon-task validation and failure handling.")
print("[OK] verifies task action, script path, logon trigger, account, logon type, run level and enabled state")
print("[OK] derives task identity from the current Windows security principal")
print("[OK] existing mismatched tasks are reported and left untouched")
print("[OK] registration or validation failures exit nonzero")
print("[OK] no task is silently overwritten when an existing configuration differs")
PY

chmod "$(stat -f '%Lp' "$FILE")" "$TMP"
echo
echo "Repository: $ROOT"
echo "Branch: $ACTUAL_BRANCH"
echo
echo "===== PROPOSED WINDOWS LOGON-TASK CORRECTION ====="
set +e
diff -u "$FILE" "$TMP"
rc=$?
set -e
if [[ $rc -ne 1 ]]; then
  if [[ $rc -eq 0 ]]; then echo "[FAIL] Patch produced no differences."; else echo "[FAIL] diff failed with exit code $rc."; fi
  exit 1
fi

echo
read -r -p "Apply scheduled-task validation and failure handling? Type y to approve: " APPROVE
if [[ "$APPROVE" != "y" ]]; then
  echo "[STOP] No repository file changed."
  exit 0
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$HOME/RunShore-Safe-Backups/windows-logon-task-$STAMP"
mkdir -p "$BACKUP_DIR"
cp -p "$FILE" "$BACKUP_DIR/$(basename "$FILE").before"
mv "$TMP" "$FILE"
trap - EXIT

echo
echo "[OK] Windows scheduled-task correction applied."
echo "[OK] Backup: $BACKUP_DIR/$(basename "$FILE").before"
echo "[OK] No file was staged, committed or pushed."
echo
echo "Next: parse both Windows PowerShell scripts with pwsh; Windows runtime checks remain separate."
git status --short -- "$FILE"
