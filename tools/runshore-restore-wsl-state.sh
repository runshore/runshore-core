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

FILE="scripts/install/windows/install_runshore_windows.ps1"
if [[ ! -f "$FILE" ]]; then
  echo "[FAIL] Missing $FILE"
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "[FAIL] python3 is required to prepare this guarded patch."
  exit 1
fi

TMP="$(mktemp "${TMPDIR:-/tmp}/runshore-wsl-state.XXXXXX")"
cleanup() { rm -f "$TMP"; }
trap cleanup EXIT

python3 - "$FILE" "$TMP" <<'PY'
from pathlib import Path
import os, stat, sys

src = Path(sys.argv[1])
dst = Path(sys.argv[2])
text = src.read_text(encoding="utf-8")

helper_anchor = "function Finish([int]$code) {"
finish_anchor = "function Finish([int]$code) {\n  Write-Host ''"
rebuild_anchor = '''if ($Rebuild -and ($list -contains $Distro)) {
  Step "0. Rebuild: create and restore-test a backup before removing '$Distro'"'''
success_anchor = '''  if ($list -contains $Distro) { Row FAIL 'unregister' "the target distro is still listed; verified backup kept: $tar"; Finish 1 }
  Row OK 'unregister' "$Distro removed; verified backup kept: $tar"
'''

if text.count(helper_anchor) != 1 or text.count(finish_anchor) != 1:
    raise SystemExit("[FAIL] Could not uniquely locate the Finish() function.")
if "function Restore-RunShoreOriginalDistroState" in text or "RunShoreRestoreDistroState" in text:
    raise SystemExit("[FAIL] Distro-state guard markers already exist; refusing to apply twice.")
if text.count(rebuild_anchor) != 1:
    raise SystemExit("[FAIL] Could not uniquely locate the current rebuild section.")
if text.count(success_anchor) != 1:
    raise SystemExit("[FAIL] Could not uniquely locate the post-unregister success check.")

helper = r'''$script:RunShoreRestoreDistroState = $false
$script:RunShoreOriginalDistroRunning = $false

function Restore-RunShoreOriginalDistroState {
  if (-not $script:RunShoreRestoreDistroState) { return }
  # Clear first so a failed recovery attempt is not recursively retried by Finish().
  $script:RunShoreRestoreDistroState = $false
  try {
    $registered = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    if ($registered -notcontains $Distro) {
      Write-Host "  [WARN] Cannot restore the original WSL state: '$Distro' is no longer registered."
      return
    }
    if ($script:RunShoreOriginalDistroRunning) {
      Cmd "wsl.exe -d $Distro --exec /bin/true (restore prior Running state)"
      & wsl.exe -d $Distro --exec /bin/true 2>&1 | Out-Host
    } else {
      Cmd "wsl.exe --terminate $Distro (restore prior Stopped state)"
      & wsl.exe --terminate $Distro 2>&1 | Out-Host
    }
    if ($LASTEXITCODE -ne 0) {
      Write-Host "  [WARN] Could not restore the prior WSL state for '$Distro' (exit $LASTEXITCODE)."
    } else {
      $prior = if ($script:RunShoreOriginalDistroRunning) { 'Running' } else { 'Stopped' }
      Row OK 'original distro state' "restored to $prior"
    }
  } catch {
    Write-Host "  [WARN] Error while restoring the original WSL state: $($_.Exception.Message)"
  }
}

'''
text = text.replace(helper_anchor, helper + helper_anchor, 1)
text = text.replace(
    finish_anchor,
    finish_anchor.replace("  Write-Host ''", "  if ($script:RunShoreRestoreDistroState) { Restore-RunShoreOriginalDistroState }\n  Write-Host ''"),
    1,
)

state_block = r'''  $verboseList = Wsl @('--list', '--verbose')
  $statePattern = "(?im)^\s*\*?\s*$([regex]::Escape($Distro))\s+(Running|Stopped)\s+\d+\s*$"
  $stateMatch = [regex]::Match($verboseList, $statePattern)
  if (-not $stateMatch.Success) {
    Row FAIL 'distro state' "could not determine whether '$Distro' was Running or Stopped; nothing removed"
    Finish 1
  }
  $script:RunShoreOriginalDistroRunning = ($stateMatch.Groups[1].Value -eq 'Running')
  $script:RunShoreRestoreDistroState = $true
  $priorState = if ($script:RunShoreOriginalDistroRunning) { 'Running' } else { 'Stopped' }
  Row INFO 'prior distro state' $priorState

'''
text = text.replace(rebuild_anchor, rebuild_anchor + "\n" + state_block, 1)
text = text.replace(
    success_anchor,
    '''  if ($list -contains $Distro) { Row FAIL 'unregister' "the target distro is still listed; verified backup kept: $tar"; Finish 1 }
  # The original distribution has now been deliberately unregistered and verified absent.
  # Do not attempt to restart it from Finish().
  $script:RunShoreRestoreDistroState = $false
  Row OK 'unregister' "$Distro removed; verified backup kept: $tar"
''',
    1,
)

os.chmod(dst, stat.S_IMODE(src.stat().st_mode))
dst.write_text(text, encoding="utf-8", newline="")
print("[OK] Prepared guarded WSL state-restoration patch.")
print("[OK] captures initial Running/Stopped state before any distro command")
print("[OK] Finish() restores prior state on every non-destructive exit")
print("[OK] cancellation and failed export/restore paths retain original distro")
print("[OK] successful, verified unregister disables restoration")
PY

echo
echo "Repository: $ROOT"
echo "Branch: $ACTUAL_BRANCH"
echo
echo "===== PROPOSED WSL STATE-RESTORATION PATCH ====="
set +e
diff -u "$FILE" "$TMP"
DIFF_RC=$?
set -e
if [[ $DIFF_RC -gt 1 ]]; then
  echo "[FAIL] diff failed with exit code $DIFF_RC."
  exit "$DIFF_RC"
fi
if [[ $DIFF_RC -eq 0 ]]; then
  echo "[FAIL] The proposed patch did not change the file."
  exit 1
fi

echo
read -r -p "Apply this WSL state-restoration correction? Type y to approve: " APPROVE
if [[ "$APPROVE" != "y" ]]; then
  echo "[STOP] No repository file changed."
  exit 0
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$HOME/RunShore-Safe-Backups/wsl-state-guard-$STAMP"
if [[ -e "$BACKUP_DIR" ]]; then
  echo "[FAIL] Backup directory already exists: $BACKUP_DIR"
  exit 1
fi
mkdir -p "$BACKUP_DIR"
cp -p "$FILE" "$BACKUP_DIR/$(basename "$FILE").before"
mv "$TMP" "$FILE"
trap - EXIT

echo
echo "[OK] WSL state-restoration correction applied."
echo "[OK] Backup: $BACKUP_DIR/$(basename "$FILE").before"
echo "[OK] No file was staged, committed or pushed."
echo
echo "Next: inspect the revised rebuild block and run a static syntax check on Windows PowerShell."
git status --short -- "$FILE"
