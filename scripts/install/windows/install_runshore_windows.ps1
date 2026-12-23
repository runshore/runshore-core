<#
scripts/install/windows/install_runshore_windows.ps1 -- install RunShore (containerd edition) on Windows (WSL 2)
WHERE TO RUN: on the Windows PC, PowerShell "Run as administrator" (or RunShore-Setup.exe, or over SSH from the Mac):
    powershell -NoProfile -ExecutionPolicy Bypass -File .\install_runshore_windows.ps1            (code from GitHub)
    powershell -NoProfile -ExecutionPolicy Bypass -File .\install_runshore_windows.ps1 -Bundle C:\path\runshore.bundle   (offline)
WHAT IT DOES (safe to run again; each step reports what it did):
  0. (only with -Rebuild) the existing RunShore distro is exported to %USERPROFILE%\RunShore\backups,
     then unregistered after you type REBUILD. Other WSL distros are never touched.
  1. Windows host: runs prepare_windows_host.ps1 from this same release (WSL, Ubuntu, systemd,
     .wslconfig, logon task). Exit 3 there = create your Linux user / restart Windows, then run again.
  2. Code: GitHub (default) -- a read-only deploy key is made inside the distro (you add its public key
     to the repo once), GitHub's host key is checked against its published fingerprint, then the
     branch is cloned or fast-forwarded and proven equal to GitHub. -Bundle FILE: offline instead.
     An existing clone with local changes is never overwritten.
  3. Setup: bash setup/setup.sh inside the distro (K3s, tools, the SAP ASE question, Podman only when
     an SAP installer is staged). -SapInstaller answers the SAP question (Windows path is fine).
  4. Check: the RunShore UI answers on http://localhost:5173 from Windows.
RunShore does not download, bundle or redistribute SAP installation media.
Log: %USERPROFILE%\RunShore\logs\install-windows-<time>.log (also copied to the clipboard)
#>
param(
  [string]$Bundle = '',
  [string]$Repo = 'git@github.com:runshore/runshore-core.git',
  [string]$Branch = 'main',
  [string]$SapInstaller = '',
  [string]$Distro = '',
  [string]$RepoDir = 'runshore-core',
  [switch]$Rebuild
)
$ErrorActionPreference = 'Continue'; $ProgressPreference = 'SilentlyContinue'
$env:WSL_UTF8 = '1'
$here = $PSScriptRoot
$prepare = Join-Path $here 'prepare_windows_host.ps1'
$versionsPath = Join-Path $here '..\versions.env'
$ts = Get-Date -Format 'yyyyMMdd-HHmmss'
$logDir = Join-Path $env:USERPROFILE 'RunShore\logs'; New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir "install-windows-$ts.log"
Start-Transcript -Path $log | Out-Null

function Step($t) { Write-Host ''; Write-Host "==== $t" }
function Row($s, $n, $m) { Write-Host ('  {0,-5} {1,-22} {2}' -f $s, $n, $m) }
function Cmd($t) { Write-Host "+ $t" }
$script:RunShoreRestoreDistroState = $false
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

function Finish([int]$code) {
  if ($script:RunShoreRestoreDistroState) { Restore-RunShoreOriginalDistroState }
  Write-Host ''
  if ($code -eq 0) { Write-Host 'RUNSHORE WINDOWS INSTALL: PASS' } else { Write-Host "RUNSHORE WINDOWS INSTALL: STOPPED (code $code)" }
  Write-Host "Log: $log"; Stop-Transcript | Out-Null
  try { Get-Content $log -Raw | Set-Clipboard; Write-Host 'Log copied to the clipboard.' } catch {}
  exit $code
}
function Ask($q) { $a = Read-Host "$q (Type y and Enter. Do not paste other commands while this waits.)"; return ($a -eq 'y') }
# wsl.exe output (UTF-16 noise removed); $LASTEXITCODE is the real result -- stderr text alone is not failure
function Wsl([string[]]$a) { $o = & wsl.exe @a 2>&1 | Out-String; return ($o -replace "`0", '').Trim() }
# runshore-linux-user: 'id -un' through wsl.exe can carry WSL warnings (for example the systemd
# user-session notice for root); only the last line that looks like a Linux user name counts.
function LinuxUser([string]$d) {
  $names = @((Wsl @('-d', $d, '--', 'id', '-un')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[a-z_][a-z0-9_-]*[$]?$' })
  if ($names.Count -gt 0) { return $names[-1] } else { return '' }
}
# Run a bash script inside the distro without quoting problems: sent as base64.
function InDistro([string]$user, [string]$script) {
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($script -replace "`r", '')))
  $wa = @('-d', $Distro)
  if ($user) { $wa += @('-u', $user) }
  $wa += @('--', 'bash', '-lc', "echo $b64 | base64 -d | bash")
  & wsl.exe @wa | Out-Host   # shown, not returned
  return $LASTEXITCODE
}
# runshore-busy-distro: a distro that is exporting, installing etc. can be left out of 'wsl --list --quiet'.
# Treating it as missing would start a fresh install over it. Returns the busy state, or ''.
function BusyState([string]$verboseList, [string[]]$registered, [string]$name) {
  $m = [regex]::Match($verboseList, "(?im)^\s*\*?\s*$([regex]::Escape($name))\s+(\S+)\s+\d+\s*$")
  if (-not $m.Success) { return '' }
  $state = $m.Groups[1].Value
  if ($state -match '^(Exporting|Installing|Uninstalling|Converting)$' -or $registered -notcontains $name) { return $state }
  return ''
}
function ToWslPath([string]$win) { return (Wsl @('-d', $Distro, '--', 'wslpath', '-u', ($win -replace '\\', '/'))) }

# ---- versions / distro name (the same source as prepare_windows_host.ps1)
if (-not (Test-Path $versionsPath)) { Write-Host "  [FAIL] versions.env missing next to this script: $versionsPath"; Finish 1 }
$v = @{}; foreach ($l in Get-Content $versionsPath) { if ($l -match '^\s*([A-Z][A-Z0-9_]*)=(.*)$') { $v[$Matches[1]] = $Matches[2].Trim() } }
if (-not $Distro) { $Distro = "RunShore-Ubuntu-$($v['UBUNTU_VERSION'])" }
# runshore-github-source: no -Bundle = the code comes from GitHub (the source of truth)
if ($Bundle) {
  $Bundle = (Resolve-Path -LiteralPath $Bundle -ErrorAction SilentlyContinue).Path
  if (-not $Bundle) { Write-Host '  [FAIL] the code bundle was not found (-Bundle)'; Finish 1 }
}
if ($SapInstaller -and -not (Test-Path -LiteralPath $SapInstaller)) {
  Write-Host "  [RS-SAP-001] SAP ASE installer not found: $SapInstaller -- continuing; setup will ask for it (Enter skips Sybase)."
  $SapInstaller = ''
}
Write-Host '==== RunShore: install on this Windows PC (WSL 2, containerd edition)'
Write-Host ("  computer: {0}   user: {1}   distro: {2}   branch: {3}" -f $env:COMPUTERNAME, $env:USERNAME, $Distro, $Branch)
if ($Bundle) { Write-Host ("  code: bundle {0} ({1:N0} MiB)" -f $Bundle, ((Get-Item -LiteralPath $Bundle).Length / 1MB)) }
else { Write-Host "  code: GitHub $Repo (branch $Branch)" }
if ($SapInstaller) { Write-Host "  SAP ASE installer: $SapInstaller" } else { Write-Host '  SAP ASE installer: not given (setup asks; Enter skips Sybase)' }
Cmd 'wsl.exe --list --verbose'; Wsl @('--list', '--verbose') | Write-Host
$list = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }

$busy = BusyState ((Wsl @('--list', '--verbose')) + "`n" + (Wsl @('--list', '--all', '--verbose'))) $list $Distro
if ($busy) { Row STOP 'distro busy' "'$Distro' is $busy -- nothing changed. Wait for that to finish (wsl --list --verbose), then run this again."; Finish 1 }

# ---- 0. optional rebuild (fresh export + temporary restore test + explicit approval)
if ($Rebuild -and ($list -contains $Distro)) {
  Step "0. Rebuild: create and restore-test a backup before removing '$Distro'"
  $verboseList = Wsl @('--list', '--verbose')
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

  $backupUser = LinuxUser $Distro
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
  # The original distribution has now been deliberately unregistered and verified absent.
  # Do not attempt to restart it from Finish().
  $script:RunShoreRestoreDistroState = $false
  Row OK 'unregister' "$Distro removed; verified backup kept: $tar"
} elseif ($Rebuild) { Row INFO 'rebuild' "'$Distro' does not exist -- a fresh install follows" }

# ---- 1. Windows host (the repo's own preparation, same release)
Step '1. Windows host: prepare_windows_host.ps1'
if (-not (Test-Path $prepare)) { Row FAIL 'prepare' "missing: $prepare"; Finish 1 }
Cmd "powershell -NoProfile -ExecutionPolicy Bypass -File $prepare -Distro $Distro"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $prepare -Distro $Distro
$pc = $LASTEXITCODE
if ($pc -eq 3) { Write-Host ''; Write-Host '  Do what it asks above (create the Linux user, or restart Windows), then run this installer again.'; Finish 3 }
if ($pc -ne 0) { Row FAIL 'prepare' "stopped with code $pc (see above)"; Finish 1 }
Row OK 'Windows host' 'ready'
$linuxUser = LinuxUser $Distro
Row PASS 'Linux user' $linuxUser

# ---- 2. Code: from GitHub (default) or from a bundle (-Bundle, offline)
Step "2. Code: ~/$RepoDir (branch $Branch)"
if ($Bundle) {
$bundleWsl = ToWslPath $Bundle
Row INFO 'bundle (Linux path)' $bundleWsl
$code = @"
set -e
command -v git >/dev/null || { sudo apt-get update -y && sudo apt-get install -y git; }
B='$bundleWsl'; R="`$HOME/$RepoDir"; BR='$Branch'
echo "+ git bundle verify (temporary bare repository)"
T=`$(mktemp -d); trap 'rm -rf "`$T"' EXIT; git init -q --bare "`$T"
git --git-dir="`$T" bundle verify -q "`$B" >/dev/null && git --git-dir="`$T" bundle list-heads "`$B" | grep -q " refs/heads/`$BR`$" || { echo "  [FAIL] the bundle does not hold refs/heads/`$BR"; exit 1; }
if [ -d "`$R/.git" ]; then
  cd "`$R"
  [ -z "`$(git status --porcelain --untracked-files=no)" ] || { echo "  [STOP] ~/$RepoDir has local changes -- nothing overwritten. Commit or move them, then run again."; git status --short | head; exit 2; }
  echo "+ git fetch <bundle> `$BR; git merge --ff-only"
  git fetch -q "`$B" "+refs/heads/`$BR:refs/remotes/origin/`$BR"
  git checkout -q "`$BR" 2>/dev/null || git checkout -q -b "`$BR" "origin/`$BR"
  git merge -q --ff-only "origin/`$BR" || { echo "  [STOP] ~/$RepoDir cannot fast-forward to the bundle (it has its own commits)"; exit 2; }
else
  echo "+ git clone -b `$BR <bundle> ~/$RepoDir"
  git clone -q -b "`$BR" "`$B" "`$R"
  cd "`$R"; git remote set-url origin git@github.com:runshore/runshore-core.git
fi
echo "  HEAD: `$(git log -1 --format='%h %s')"
"@
$rc = InDistro '' $code
if ($rc -ne 0) { Row FAIL 'code' "stopped (code $rc, see above)"; Finish 1 }
Row OK 'code' "~/$RepoDir is at the bundle's $Branch"
} else {
Row INFO 'source' "GitHub $Repo"
# a) deploy key + GitHub host key (pinned to GitHub's published Ed25519 fingerprint)
$key = @"
set -e
command -v git >/dev/null && command -v ssh-keygen >/dev/null || { sudo apt-get update -y && sudo apt-get install -y git openssh-client; }
mkdir -p ~/.ssh && chmod 700 ~/.ssh
FP='SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU'
if ! ssh-keygen -F github.com -f ~/.ssh/known_hosts >/dev/null 2>&1; then
  T=`$(mktemp); ssh-keyscan -t ed25519 github.com 2>/dev/null > "`$T"
  [ "`$(ssh-keygen -lf "`$T" | awk '{print `$2}')" = "`$FP" ] || { echo "  [FAIL] github.com host key does not match GitHub's published fingerprint `$FP -- not trusted"; rm -f "`$T"; exit 1; }
  cat "`$T" >> ~/.ssh/known_hosts; rm -f "`$T"; echo "+ github.com host key verified (`$FP)"
fi
# its own key per repo (GitHub refuses one key on two repos); used only for this clone
K=~/.ssh/runshore_core_deploy_ed25519
[ -f "`$K" ] || { ssh-keygen -q -t ed25519 -N '' -C "$RepoDir-deploy `$(hostname)" -f "`$K"; echo "+ new read-only deploy key: `$K"; }
export GIT_SSH_COMMAND="ssh -F /dev/null -i `$K -o IdentitiesOnly=yes -o BatchMode=yes"
if git ls-remote '$Repo' >/dev/null 2>&1; then echo "  GitHub: the key can read the repository"; exit 0; fi
echo; echo "  This key cannot read the repository yet. Add it ONCE as a read-only deploy key:"
echo "    https://github.com/runshore/runshore-core/settings/keys  ->  Add deploy key"
echo "    Title: RunShore `$(hostname)    Allow write access: leave UNTICKED    Key (public, safe to share):"
echo; echo "    `$(cat "`$K.pub")"; echo
exit 10
"@
$rc = InDistro '' $key
while ($rc -eq 10) {
  if (-not (Ask 'Added the deploy key on GitHub? Check again')) { Row STOP 'code' 'GitHub deploy key not added -- run this installer again when it is'; Finish 1 }
  $rc = InDistro '' $key
}
if ($rc -ne 0) { Row FAIL 'GitHub access' "stopped (code $rc, see above)"; Finish 1 }
Row OK 'GitHub access' 'read-only deploy key works'
# b) clone or fast-forward, then prove equal to GitHub
$code = @"
set -e
R="`$HOME/$RepoDir"; BR='$Branch'; REPO='$Repo'
SSH_CMD='ssh -F /dev/null -i ~/.ssh/runshore_core_deploy_ed25519 -o IdentitiesOnly=yes'
export GIT_SSH_COMMAND="`$SSH_CMD"
if [ -d "`$R/.git" ]; then
  cd "`$R"
  [ -z "`$(git status --porcelain --untracked-files=no)" ] || { echo "  [STOP] ~/$RepoDir has local changes -- nothing overwritten. Commit or move them, then run again."; git status --short | head -20; exit 2; }
  echo "+ git remote set-url origin `$REPO; git fetch origin; git merge --ff-only"
  git remote set-url origin "`$REPO"; git fetch -q origin
  git checkout -q "`$BR" 2>/dev/null || git checkout -q -b "`$BR" "origin/`$BR"
  git merge -q --ff-only "origin/`$BR" || { echo "  [STOP] ~/$RepoDir has its own commits and cannot fast-forward to GitHub"; exit 2; }
  git branch -q --set-upstream-to="origin/`$BR"
else
  echo "+ git clone -b `$BR `$REPO ~/$RepoDir"
  git clone -q -b "`$BR" "`$REPO" "`$R"; cd "`$R"
fi
git config core.sshCommand "`$SSH_CMD"   # later fetches in this clone use the same key
LR=`$(git rev-list --left-right --count HEAD...origin/`$BR)
[ "`$LR" = "`$(printf '0\t0')" ] || { echo "  [FAIL] not identical to GitHub (ahead/behind: `$LR)"; exit 1; }
echo "  HEAD: `$(git log -1 --format='%h %s')   = GitHub `$BR"
"@
$rc = InDistro '' $code
if ($rc -ne 0) { Row FAIL 'code' "stopped (code $rc, see above)"; Finish 1 }
Row OK 'code' "~/$RepoDir equals GitHub $Branch"
}

# ---- 3. Setup (interactive: the wizard, the SAP ASE question, the boot service question)
Step '3. Setup: bash setup/setup.sh (inside the distro)'
$sapEnv = ''
if ($SapInstaller) { $sapEnv = "RUNSHORE_SAP_ASE_INSTALLER='$(ToWslPath $SapInstaller)' "; Row INFO 'SAP ASE' "answered by -SapInstaller ($SapInstaller)" }
Cmd "wsl -d $Distro -- bash -lc 'cd ~/$RepoDir && ${sapEnv}bash setup/setup.sh'"
& wsl.exe -d $Distro -- bash -lc "cd ~/$RepoDir && ${sapEnv}bash setup/setup.sh"
$sc = $LASTEXITCODE
if ($sc -ne 0) { Row FAIL 'setup' "setup/setup.sh exited $sc (see above; its tool log is ~/dbplat-install.log in Ubuntu)"; Finish 1 }
Row OK 'setup' 'finished'

# ---- 4. Check from Windows
Step '4. Check: RunShore from Windows'
$ok = $false
foreach ($i in 1..24) {
  try { $r = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 -Uri 'http://localhost:5173/'; if ($r.StatusCode -eq 200) { $ok = $true; break } } catch {}
  Start-Sleep -Seconds 5
}
if ($ok) { Row PASS 'UI' 'http://localhost:5173/ answers' } else { Row WARN 'UI' 'http://localhost:5173/ not answering yet (if you did not add the boot service, start RunShore in Ubuntu)' }
$null = InDistro '' "cd ~/$RepoDir 2>/dev/null && bash scripts/install/sap_status.sh 2>/dev/null | grep -E 'ASE installer|build engine' ; kubectl get nodes 2>/dev/null | sed 's/^/  /'"
Write-Host ''
Write-Host "  RunShore: http://localhost:5173/   Ubuntu: wsl -d $Distro   Code: ~/$RepoDir"
Finish 0
