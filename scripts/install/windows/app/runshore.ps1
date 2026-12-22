<#
scripts/install/windows/app/runshore.ps1 -- the RunShore launcher behind the Start menu items
installed by RunShore-Setup.exe (scripts/install/windows/app/RunShore.iss).
  open            start the RunShore distro if needed, wait for the UI, open it in Chrome (or the default browser)
  start           start the distro, resume local Kubernetes and paused databases (deploy.sh), then open
  stop            pause the databases, stop k3s and the RunShore stack, then stop the distro (data kept)
  status          distro state, Kubernetes, UI
  repair          run the Windows installer again (administrator; code from GitHub; nothing removed)
  logs            open %USERPROFILE%\RunShore\logs
  remove-distro   back up the RunShore distro (+SHA256), then remove it after you type REMOVE
Only the RunShore distro named in ..\versions.env is ever touched; other WSL distros never are.
#>
param([Parameter(Position = 0)][ValidateSet('open', 'start', 'stop', 'status', 'repair', 'logs', 'remove-distro')][string]$Action = 'open')
$ErrorActionPreference = 'Continue'; $env:WSL_UTF8 = '1'
$here = $PSScriptRoot
$v = @{}; foreach ($l in Get-Content (Join-Path $here 'versions.env')) { if ($l -match '^\s*([A-Z][A-Z0-9_]*)=(.*)$') { $v[$Matches[1]] = $Matches[2].Trim() } }
$Distro = "RunShore-Ubuntu-$($v['UBUNTU_VERSION'])"
$Repo = 'runshore-v2-containerd'
$Url = 'http://127.0.0.1:5173/'
$logDir = Join-Path $env:USERPROFILE 'RunShore\logs'; New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir ("launcher-{0}-{1}.log" -f $Action, (Get-Date -Format 'yyyyMMdd-HHmmss'))
Start-Transcript -Path $log | Out-Null
function Say($m) { Write-Host "  $m" }
function Cmd($m) { Write-Host "+ $m" }
function Done([int]$code, [switch]$Pause) {
  Write-Host ''; Write-Host "Log: $log"; Stop-Transcript | Out-Null
  if ($Pause) { Read-Host 'Press Enter to close' | Out-Null }
  exit $code
}
function Registered { ((& wsl.exe --list --quiet) -replace "`0", '' -split "`r?`n" | ForEach-Object { $_.Trim() }) -contains $Distro }
function UiUp { try { return ((Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 -Uri $Url).StatusCode -eq 200) } catch { return $false } }
function WaitUi([int]$sec) {
  for ($i = 0; $i -lt $sec; $i += 5) { if (UiUp) { Say "UI ready after $i s"; return $true }; Start-Sleep -Seconds 5 }
  return $false
}
function OpenBrowser {
  $c = 'HKCU:', 'HKLM:' | ForEach-Object { (Get-ItemProperty "$_\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe" -ErrorAction SilentlyContinue).'(default)' } | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  if ($c) { Cmd "chrome $Url"; Start-Process $c $Url } else { Cmd "default browser $Url"; Start-Process $Url }
}
function Boot { Cmd "wsl.exe -d $Distro --exec /bin/true   (starts the distro: k3s and the RunShore service start with it)"; & wsl.exe -d $Distro --exec /bin/true 2>&1 | Out-Null }

Write-Host "==== RunShore: $Action   (distro $Distro)"
if ($Action -ne 'logs' -and $Action -ne 'repair' -and -not (Registered)) {
  Say "[STOP] $Distro is not installed. Use 'Repair RunShore' (or run RunShore-Setup.exe) first."; Done 1 -Pause
}
switch ($Action) {
  'open' {
    if (UiUp) { Say 'RunShore is already running' } else { Boot; if (-not (WaitUi 180)) { Say '[FAIL] the UI did not answer within 3 minutes -- try Start RunShore, or Status'; Done 1 -Pause } }
    OpenBrowser; Done 0
  }
  'start' {
    Boot
    Cmd "wsl.exe -d $Distro -- bash -lc 'cd ~/$Repo && bash platform/local/k3s/deploy.sh'   (resumes paused databases)"
    & wsl.exe -d $Distro -- bash -lc "cd ~/$Repo && bash platform/local/k3s/deploy.sh"
    if ($LASTEXITCODE -ne 0) { Say "[FAIL] Kubernetes did not start (exit $LASTEXITCODE, see above)"; Done 1 -Pause }
    if (-not (WaitUi 180)) { Say '[FAIL] the UI did not answer within 3 minutes'; Done 1 -Pause }
    OpenBrowser; Done 0
  }
  'stop' {
    $u = ((& wsl.exe -d $Distro -- id -un) -replace "`0", '' -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[a-z_][a-z0-9_-]*$' } | Select-Object -Last 1)
    if (-not $u -or $u -eq 'root') { Say '[STOP] no RunShore Linux user found in the distro'; Done 1 -Pause }
    $h = "/home/$u"
    Cmd "pause databases + stop k3s (platform/local/k3s/shutdown.sh as root with $u's kubeconfig; data kept)"
    & wsl.exe -d $Distro -u root -- bash -lc "HOME=$h KUBECONFIG=$h/.kube/config bash $h/$Repo/platform/local/k3s/shutdown.sh"
    if ($LASTEXITCODE -ne 0) { Say "[STOP] shutdown reported a problem (exit $LASTEXITCODE): the distro is left running so nothing is cut off"; Done 1 -Pause }
    Cmd 'systemctl stop runshore-stack.service'
    & wsl.exe -d $Distro -u root -- systemctl stop runshore-stack.service 2>&1 | Out-Host
    Cmd "wsl.exe --terminate $Distro"
    & wsl.exe --terminate $Distro 2>&1 | Out-Host
    Say 'RunShore stopped (databases paused, data kept). Start RunShore resumes it.'; Done 0 -Pause
  }
  'status' {
    Cmd 'wsl.exe --list --verbose'; ((& wsl.exe --list --verbose) -replace "`0", '') | Write-Host
    Cmd "kubectl --context k3s get nodes (inside $Distro)"
    & wsl.exe -d $Distro -- bash -lc 'kubectl --context k3s get nodes 2>&1 | head -3; systemctl is-active runshore-stack.service'
    Say ("UI {0}: {1}" -f $Url, $(if (UiUp) { 'answers' } else { 'not answering' })); Done 0 -Pause
  }
  'logs' { Cmd "explorer $logDir"; Start-Process explorer.exe $logDir; Done 0 }
  'repair' {
    $inst = Join-Path $here 'windows\install_runshore_windows.ps1'
    Cmd "powershell (administrator) -File $inst   (code from GitHub; nothing is removed)"
    Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', "`"$inst`"")
    Done 0
  }
  'remove-distro' {
    $bdir = Join-Path $env:USERPROFILE 'RunShore\backups'; New-Item -ItemType Directory -Force -Path $bdir | Out-Null
    $tar = Join-Path $bdir ("$Distro-{0}.tar" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Say "This backs up $Distro to $tar, then removes it. Other WSL distros are not touched."
    if ((Read-Host 'Back up now? (Type y and Enter. Do not paste other commands while this waits.)') -ne 'y') { Say 'Nothing changed.'; Done 0 -Pause }
    Cmd "wsl.exe --terminate $Distro"; & wsl.exe --terminate $Distro 2>&1 | Out-Host
    Cmd "wsl.exe --export $Distro $tar   (can take 30 minutes)"; & wsl.exe --export $Distro $tar 2>&1 | Out-Host
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tar) -or (Get-Item $tar).Length -lt 100MB) { Say '[FAIL] backup did not complete -- nothing removed'; Done 1 -Pause }
    $sha = (Get-FileHash -Algorithm SHA256 -LiteralPath $tar).Hash; Set-Content -LiteralPath "$tar.sha256" -Value "$sha  $(Split-Path $tar -Leaf)"
    Say ("backup OK: {0:N2} GiB  SHA256 {1}" -f ((Get-Item $tar).Length / 1GB), $sha)
    if ((Read-Host "Type REMOVE to remove $Distro") -cne 'REMOVE') { Say "Not removed. Backup kept: $tar"; Done 0 -Pause }
    Cmd "wsl.exe --unregister $Distro"; & wsl.exe --unregister $Distro 2>&1 | Out-Host
    if (Registered) { Say "[FAIL] still registered. Backup kept: $tar"; Done 1 -Pause }
    Say "Removed. Backup kept: $tar  (restore: wsl --import $Distro <folder> `"$tar`")"; Done 0 -Pause
  }
}
