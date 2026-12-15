#!/usr/bin/env bash
set -Eeuo pipefail

EXPECTED_REPO="${HOME}/runshore-v2-containerd"
TARGET_BRANCH="work/containerd-runtime"
TARGET_FILE="scripts/install/windows/install_runshore_windows.ps1"

if [[ ! -d "$EXPECTED_REPO/.git" ]]; then
  echo "[FAIL] Expected repository not found: $EXPECTED_REPO" >&2
  exit 1
fi
cd "$EXPECTED_REPO"

ROOT="$(git rev-parse --show-toplevel)"
BRANCH="$(git branch --show-current)"
if [[ "$ROOT" != "$EXPECTED_REPO" ]]; then
  echo "[FAIL] Unexpected repository root: $ROOT" >&2
  exit 1
fi
if [[ "$BRANCH" != "$TARGET_BRANCH" ]]; then
  echo "[FAIL] Expected branch $TARGET_BRANCH; found $BRANCH" >&2
  exit 1
fi
if [[ ! -f "$TARGET_FILE" ]]; then
  echo "[FAIL] Target installer missing: $TARGET_FILE" >&2
  exit 1
fi

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

python3 - "$TARGET_FILE" "$TMP" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
out = Path(sys.argv[2])
start_marker = "# ---- 0. optional rebuild (backup first, explicit approval)"
end_marker = "# ---- 1. Windows host (the repo's own preparation, same release)"
if source.count(start_marker) != 1 or source.count(end_marker) != 1:
    raise SystemExit("[FAIL] Expected rebuild/host section markers were not found exactly once.")
start = source.index(start_marker)
end = source.index(end_marker, start)
old = source[start:end]
for required in (
    "Reuse a complete backup",
    "wsl.exe --unregister $Distro",
    "Type REBUILD to continue",
):
    if required not in old:
        raise SystemExit(f"[FAIL] Existing rebuild section does not match expected baseline: {required}")

replacement = r'''# ---- 0. optional rebuild (fresh export + temporary restore test + explicit approval)
if ($Rebuild -and ($list -contains $Distro)) {
  Step "0. Rebuild: create and restore-test a backup before removing '$Distro'"
  $bdir = Join-Path $env:USERPROFILE 'RunShore\backups'
  New-Item -ItemType Directory -Force -Path $bdir | Out-Null
  $tar = Join-Path $bdir "$Distro-$ts.tar"
  $driveName = $bdir.Substring(0, 1)
  $freeBefore = [double](Get-PSDrive -Name $driveName).Free

  # A restore test imports a second copy. Reserve space for the export, imported copy and headroom.
  $usedText = Wsl @('-d', $Distro, '--', 'df', '-B1', '--output=used', '/')
  $usedLine = (($usedText -split "`r?`n") | Select-Object -Last 1).Trim()
  $used = 0.0
  try { $used = [double]::Parse($usedLine, [System.Globalization.CultureInfo]::InvariantCulture) } catch {}
  if ($used -le 0) {
    Row FAIL 'backup sizing' 'could not determine the existing distro disk usage; nothing removed'
    Finish 1
  }
  $requiredBefore = (2 * $used) + 5GB
  Row INFO 'distro holds' ("{0:N2} GiB" -f ($used / 1GB))
  Row INFO 'free space' ("{0:N2} GiB on {1}:; reserve needed before export is about {2:N2} GiB" -f ($freeBefore / 1GB), $driveName, ($requiredBefore / 1GB))
  if ($freeBefore -lt $requiredBefore) {
    Row FAIL 'backup space' 'insufficient free space for a fresh export and temporary restore test; nothing removed'
    Finish 1
  }
  if ((Test-Path -LiteralPath $tar) -or (Test-Path -LiteralPath "$tar.sha256")) {
    Row FAIL 'backup path' "refusing to overwrite an existing backup or checksum: $tar"
    Finish 1
  }

  $backupUser = Wsl @('-d', $Distro, '--', 'id', '-un')
  if (-not $backupUser -or $backupUser -eq 'root' -or $backupUser -notmatch '^[a-z_][a-z0-9_-]*$') {
    Row FAIL 'Linux user' 'a valid non-root default Linux user is required before rebuild; nothing removed'
    Finish 1
  }
  Row INFO 'Linux user to preserve' $backupUser

  Cmd "wsl.exe --terminate $Distro"
  & wsl.exe --terminate $Distro 2>&1 | Out-Host
  if ($LASTEXITCODE -ne 0) { Row FAIL 'terminate' 'could not stop the target distro; nothing removed'; Finish 1 }

  Cmd "wsl.exe --export $Distro $tar   (progress every 15 s)"
  $outFile = Join-Path $env:TEMP "runshore-export-$ts.out"
  try {
    $p = Start-Process -FilePath 'wsl.exe' -ArgumentList @('--export', $Distro, "`"$tar`"") -NoNewWindow -PassThru -RedirectStandardOutput $outFile -ErrorAction Stop
    $null = $p.Handle   # PowerShell 5.1: keep the handle so ExitCode is available afterwards
  } catch {
    Row FAIL 'backup export' "could not start wsl.exe --export: $($_.Exception.Message)"
    Finish 1
  }
  $t0 = Get-Date
  while (-not $p.WaitForExit(15000)) {
    $done = 0; if (Test-Path -LiteralPath $tar) { $done = (Get-Item -LiteralPath $tar).Length }
    $secs = [math]::Max(1, ((Get-Date) - $t0).TotalSeconds); $rate = $done / $secs
    if ($used -gt 0 -and $done -gt 0) {
      $pct = [math]::Min(99, [math]::Floor(100 * $done / $used)); $left = [math]::Max(0, ($used - $done) / [math]::Max(1, $rate))
      Write-Host ("  export: {0,3}%  {1:N2} of {2:N2} GiB  {3:N1} MB/s  about {4:N0} min left" -f $pct, ($done / 1GB), ($used / 1GB), ($rate / 1MB), ($left / 60))
    } else { Write-Host ("  export: {0:N2} GiB written  {1:N1} MB/s" -f ($done / 1GB), ($rate / 1MB)) }
  }
  $p.WaitForExit(); $exportCode = $p.ExitCode
  Write-Host ("  export finished in {0:N0} min" -f (((Get-Date) - $t0).TotalMinutes))
  if ($exportCode -ne 0 -or -not (Test-Path -LiteralPath $tar) -or (Get-Item -LiteralPath $tar).Length -lt 1MB) {
    Row FAIL 'backup export' "export failed or produced an implausibly small archive; original distro retained; inspect $tar"
    Finish 1
  }
  $tarInfo = Get-Item -LiteralPath $tar
  Row OK 'backup export' ("{0} ({1:N2} GiB)" -f $tar, ($tarInfo.Length / 1GB))
  $freeAfterExport = [double](Get-PSDrive -Name $driveName).Free
  $requiredForRestore = $used + 5GB
  if ($freeAfterExport -lt $requiredForRestore) {
    Row FAIL 'restore-test space' ("backup retained at $tar, but not enough free space remains for a temporary restore test; original distro retained")
    Finish 1
  }

  # Import the archive as a uniquely named temporary distro and boot it. Never reuse a prior probe.
  $probeName = "RunShore-Backup-Verify-$ts"
  $probeDir = Join-Path $bdir $probeName
  $registeredNow = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  if (($registeredNow -contains $probeName) -or (Test-Path -LiteralPath $probeDir)) {
    Row FAIL 'restore-test name' 'temporary verification name/path already exists; original distro retained'
    Finish 1
  }

  function Remove-RunShoreRestoreProbe([string]$Name, [string]$InstallDir) {
    $names = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    if ($names -contains $Name) {
      Cmd "wsl.exe --unregister $Name (temporary restore-test distro only)"
      & wsl.exe --unregister $Name 2>&1 | Out-Host
      if ($LASTEXITCODE -ne 0) { return $false }
    }
    if (Test-Path -LiteralPath $InstallDir) {
      try { Remove-Item -LiteralPath $InstallDir -Recurse -Force -ErrorAction Stop }
      catch { Write-Host "  [FAIL] Could not remove temporary restore-test directory: $InstallDir -- $($_.Exception.Message)"; return $false }
    }
    return (-not (Test-Path -LiteralPath $InstallDir))
  }

  New-Item -ItemType Directory -Path $probeDir -ErrorAction Stop | Out-Null
  Cmd "wsl.exe --import $probeName $probeDir $tar --version 2"
  & wsl.exe --import $probeName $probeDir $tar --version 2 2>&1 | Out-Host
  $importCode = $LASTEXITCODE
  if ($importCode -ne 0) {
    Row FAIL 'restore import' 'temporary import failed; original distro retained'
    if (-not (Remove-RunShoreRestoreProbe $probeName $probeDir)) { Row FAIL 'probe cleanup' 'temporary verification distro/directory needs manual cleanup' }
    Finish 1
  }
  Row OK 'restore import' 'backup imported as a separate temporary WSL 2 distro'

  Cmd "wsl.exe -d $probeName -u root --exec /bin/true"
  & wsl.exe -d $probeName -u root --exec /bin/true 2>&1 | Out-Host
  $bootCode = $LASTEXITCODE
  Cmd "check restored root filesystem and original user '$backupUser'"
  & wsl.exe -d $probeName -u root --exec /bin/sh -lc 'test -d /etc && test -d /home && test -x /bin/bash' 2>&1 | Out-Host
  $rootfsCode = $LASTEXITCODE
  & wsl.exe -d $probeName -u root --exec getent passwd $backupUser 2>&1 | Out-Host
  $userCode = $LASTEXITCODE
  if ($bootCode -ne 0 -or $rootfsCode -ne 0 -or $userCode -ne 0) {
    Row FAIL 'restore validation' 'restored distro did not boot or required filesystem/user checks failed; original distro retained'
    if (-not (Remove-RunShoreRestoreProbe $probeName $probeDir)) { Row FAIL 'probe cleanup' 'temporary verification distro/directory needs manual cleanup' }
    Finish 1
  }
  Row OK 'restore validation' 'temporary distro booted; root filesystem and original Linux user are present'

  if (-not (Remove-RunShoreRestoreProbe $probeName $probeDir)) {
    Row FAIL 'probe cleanup' 'could not remove the temporary verification distro; original distro retained'
    Finish 1
  }
  Row OK 'probe cleanup' 'temporary verification distro removed; original distro is untouched'

  try {
    $backupHash = (Get-FileHash -LiteralPath $tar -Algorithm SHA256 -ErrorAction Stop).Hash
    "$backupHash  $(Split-Path -Leaf $tar)" | Set-Content -LiteralPath "$tar.sha256" -Encoding ASCII -ErrorAction Stop
  } catch {
    Row FAIL 'backup checksum' "could not calculate or save SHA256: $($_.Exception.Message); verified archive retained; original distro retained"
    Finish 1
  }
  Row OK 'backup SHA256' $backupHash
  Write-Host "  Verified backup retained: $tar"
  Write-Host "  SHA256 sidecar retained: $tar.sha256"

  $list = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  if ($list -notcontains $Distro) {
    Row FAIL 'original distro' 'target distro is no longer registered unexpectedly; backup retained'
    Finish 1
  }
  Write-Host ''
  Write-Host "  The backup has been imported and boot-tested. Only now can '$Distro' be unregistered."
  Write-Host "  Other WSL distributions will not be unregistered. The verified backup remains at: $tar"
  $ok = [regex]::Replace((Read-Host 'Type REBUILD to continue'), '[\x00-\x1F\x7F]', '').Trim()
  if ($ok -cne 'REBUILD') { Row STOP 'rebuild' 'not confirmed -- original distro and verified backup retained'; Finish 1 }
  Cmd "wsl.exe --unregister $Distro"
  & wsl.exe --unregister $Distro 2>&1 | Out-Host
  if ($LASTEXITCODE -ne 0) { Row FAIL 'unregister' "failed (verified backup kept: $tar)"; Finish 1 }
  $list = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  if ($list -contains $Distro) { Row FAIL 'unregister' "the target distro is still listed; verified backup kept: $tar"; Finish 1 }
  Row OK 'unregister' "$Distro removed; verified backup kept: $tar"
} elseif ($Rebuild) { Row INFO 'rebuild' "'$Distro' does not exist -- a fresh install follows" }

'''

out.write_text(source[:start] + replacement + source[end:])
print("[OK] Prepared a replacement for the rebuild block.")
PY

# Re-open the generated content and run structural checks before showing it to the user.
python3 - "$TMP" <<'PY'
from pathlib import Path
import sys
s = Path(sys.argv[1]).read_text()
checks = {
    "single rebuild section": s.count("# ---- 0. optional rebuild (fresh export + temporary restore test + explicit approval)") == 1,
    "temporary WSL import": "wsl.exe --import $probeName $probeDir $tar --version 2" in s,
    "restore runtime check": "--exec /bin/true" in s,
    "original user validation": "--exec getent passwd $backupUser" in s,
    "explicit REBUILD gate": "Type REBUILD to continue" in s,
    "original unregister after validation": s.index("Row OK 'restore validation'") < s.index("wsl.exe --unregister $Distro"),
}
for name, ok in checks.items():
    print(("[OK] " if ok else "[FAIL] ") + name)
if not all(checks.values()):
    raise SystemExit(1)
PY

BACKUP_DIR="$HOME/RunShore-Safe-Backups/wsl-rebuild-guard-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$BACKUP_DIR"
cp -p "$TARGET_FILE" "$BACKUP_DIR/install_runshore_windows.ps1.before"

echo
echo "Repository: $ROOT"
echo "Branch: $BRANCH"
echo "Backup: $BACKUP_DIR/install_runshore_windows.ps1.before"
echo
echo "===== PROPOSED WSL REBUILD BACKUP SAFEGUARD ====="
diff -u --label "$TARGET_FILE (before)" --label "$TARGET_FILE (proposed)" "$TARGET_FILE" "$TMP" || true
echo
read -r -p "Apply this rebuild-safeguard change to the Windows installer? Type y to approve: " approval
if [[ "$approval" != "y" ]]; then
  echo "[STOP] No repository file changed. Backup retained at: $BACKUP_DIR/install_runshore_windows.ps1.before"
  exit 0
fi

cp "$TMP" "$TARGET_FILE"

echo
echo "[OK] WSL rebuild safeguard applied. No file was staged, committed or pushed."
echo "[OK] Backup: $BACKUP_DIR/install_runshore_windows.ps1.before"
echo "[NEXT] Review the resulting file and run the static checks before any installer execution."
