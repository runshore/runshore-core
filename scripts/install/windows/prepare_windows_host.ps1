<#
scripts/install/windows/prepare_windows_host.ps1 -- prepare a Windows 10/11 PC for RunShore (WSL 2)

WHERE TO RUN: on the Windows PC, in PowerShell opened with "Run as administrator":
    powershell -NoProfile -ExecutionPolicy Bypass -File .\prepare_windows_host.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File .\prepare_windows_host.ps1 -CheckOnly   # report only

WHAT IT DOES (each step is skipped when already done; safe to run again):
  1. Windows version          WSL 2 needs Windows 10 build 19041 or newer, or Windows 11
  2. Virtualisation (BIOS)    must be on in the firmware. A script cannot switch it on; if it is
                              off this stops and explains how (Dell, HP, Lenovo, ASUS, Acer...)
  3. Windows features         Windows Subsystem for Linux + Virtual Machine Platform -> reboot
  4. WSL                      updates WSL, sets version 2 as the default
  5. Ubuntu                   installs the distro named from scripts/install/versions.env;
                              you create the Linux user once; systemd is switched on (k3s needs it)
  6. .wslconfig               memory for Linux (from this PC's RAM; your own value is kept),
                              no idle shutdown (RunShore keeps running with no window open)
  7. Logon task               at logon: start WSL, wait for RunShore, open it in Chrome
Exit codes: 0 ready, 1 blocked (see the message), 3 restart Windows and run this again.
Log: %USERPROFILE%\RunShore\logs\prepare-windows-<time>.log (also copied to the clipboard)
#>
param([switch]$CheckOnly, [string]$Distro = '')
$ErrorActionPreference = 'Continue'; $ProgressPreference = 'SilentlyContinue'
$env:WSL_UTF8 = '1'
$manifestPath = Join-Path $PSScriptRoot '..\versions.env'
if (-not (Test-Path $manifestPath)) {
  Write-Host "  [FAIL] Shared version manifest missing: $manifestPath"
  exit 1
}
$versions = @{}
foreach ($line in Get-Content $manifestPath) {
  if ($line -match '^\s*([A-Z][A-Z0-9_]*)=(.*)$') { $versions[$Matches[1]] = $Matches[2].Trim() }
}
$UbuntuVersion = $versions['UBUNTU_VERSION']
if (-not $UbuntuVersion) { Write-Host '  [FAIL] UBUNTU_VERSION is missing from versions.env'; exit 1 }
if (-not $Distro) { $Distro = "RunShore-Ubuntu-$UbuntuVersion" }
$ts  = Get-Date -Format 'yyyyMMdd-HHmmss'
$dir = Join-Path $env:USERPROFILE 'RunShore\logs'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
$log = Join-Path $dir "prepare-windows-$ts.log"
Start-Transcript -Path $log | Out-Null

function Step($t) { Write-Host ''; Write-Host "==== $t" }
function Row($s, $n, $m) { Write-Host ('  {0,-5} {1,-24} {2}' -f $s, $n, $m) }
function Cmd($t) { Write-Host "+ $t" }
function Wsl([string[]]$a) { $o = & wsl.exe @a 2>&1 | Out-String; return ($o -replace "`0", '').Trim() }
# runshore-linux-user: 'id -un' through wsl.exe can carry WSL warnings (for example the systemd
# user-session notice for root); only the last line that looks like a Linux user name counts.
function LinuxUser([string]$d) {
  $names = @((Wsl @('-d', $d, '--', 'id', '-un')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[a-z_][a-z0-9_-]*[$]?$' })
  if ($names.Count -gt 0) { return $names[-1] } else { return '' }
}
function Finish([int]$code) {
  Write-Host ''; Write-Host "Log: $log"; Stop-Transcript | Out-Null
  try { Get-Content $log -Raw | Set-Clipboard; Write-Host 'Log copied to the clipboard.' } catch {}
  exit $code
}
function Ask($q) {
  if ($CheckOnly) { return $false }
  $a = Read-Host "$q (Type y and Enter. Do not paste other commands while this waits.)"
  return ($a -eq 'y')
}

$admin = $false; try { $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch {}
Write-Host '==== RunShore: prepare this Windows PC (WSL 2)'
Write-Host ("  computer: {0}   user: {1}   administrator: {2}   mode: {3}" -f $env:COMPUTERNAME, $env:USERNAME, $admin, $(if ($CheckOnly) {'check only (no changes)'} else {'prepare'}))
if (-not $CheckOnly -and -not $admin) {
  Write-Host ''
  Write-Host '  This needs an administrator PowerShell: Start menu > type PowerShell > right-click'
  Write-Host '  "Windows PowerShell" > Run as administrator, then run the same command again.'
  Write-Host '  (To only look, add -CheckOnly; that works without administrator.)'
  Finish 1
}

# ---- 1. Windows version
Step '1. Windows version'
$os = Get-CimInstance Win32_OperatingSystem
$build = [int]$os.BuildNumber
Cmd 'Get-CimInstance Win32_OperatingSystem'
if ($build -ge 19041) { Row PASS 'Windows' ("{0} (build {1})" -f $os.Caption, $build) }
else { Row FAIL 'Windows' ("{0} (build {1}) -- WSL 2 needs build 19041 or newer: run Windows Update first" -f $os.Caption, $build); Finish 1 }

# ---- 2. Virtualisation in the firmware
Step '2. Virtualisation (BIOS / UEFI)'
$cs  = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
Cmd 'Get-CimInstance Win32_ComputerSystem, Win32_Processor'
Write-Host ("  processor: {0}   memory: {1} GB" -f $cpu.Name.Trim(), [math]::Round($cs.TotalPhysicalMemory / 1GB))
if ($cs.HypervisorPresent) { Row PASS 'virtualisation' 'on (a hypervisor is already running)' }
elseif ($cpu.VirtualizationFirmwareEnabled) { Row PASS 'virtualisation' 'on in the firmware' }
else {
  Row FAIL 'virtualisation' 'OFF in the BIOS/UEFI -- WSL 2 cannot run until it is switched on'
  Write-Host @'

  HOW TO SWITCH IT ON (a script cannot do this; it is a firmware setting):
   1. Open the firmware settings:
        Settings > Update & Security (Windows 11: System) > Recovery > Advanced start-up >
        Restart now > Troubleshoot > Advanced options > UEFI Firmware Settings > Restart
      or press the key while the PC starts:  Dell F2 | HP Esc then F10 | Lenovo F1 or F2
      (or the Novo button) | ASUS F2 or Del | Acer F2 | MSI Del | Microsoft Surface: hold Volume-up
   2. Find the setting -- usually under Advanced, CPU Configuration, Security or Virtualization:
        Intel: "Intel Virtualization Technology" / "Intel VT-x"
        AMD:   "SVM Mode" / "AMD-V"
      Set it to Enabled.
   3. Save and exit (usually F10). Windows starts again.
   4. Run this script again.
  Company laptop? The BIOS may be locked -- ask your IT team to enable "CPU virtualisation".
'@
  Finish 1
}

# ---- 3. Windows features
Step '3. Windows features'
Cmd "Get-CimInstance Win32_OptionalFeature (Microsoft-Windows-Subsystem-Linux, VirtualMachinePlatform)"
$want = @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform'); $missing = @()
foreach ($n in $want) {
  $f = Get-CimInstance Win32_OptionalFeature -Filter "Name='$n'"
  if ($f -and $f.InstallState -eq 1) { Row PASS $n 'enabled' } else { Row TODO $n 'not enabled'; $missing += $n }
}
if ($missing.Count -gt 0) {
  if ($CheckOnly) { Row INFO 'next' 'would enable the features above, then ask for a restart' ; Finish 3 }
  if (-not (Ask 'Enable these Windows features now (a restart follows)?')) { Write-Host '  Not changed.'; Finish 1 }
  foreach ($n in $missing) {
    Cmd "Enable-WindowsOptionalFeature -Online -FeatureName $n -All -NoRestart"
    try { Enable-WindowsOptionalFeature -Online -FeatureName $n -All -NoRestart -ErrorAction Stop | Out-Null; Row OK $n 'enabled' }
    catch { Row FAIL $n $_.Exception.Message; Finish 1 }
  }
  Write-Host ''; Write-Host '  RESTART WINDOWS NOW, then run this script again (it carries on from here).'
  Finish 3
}

# ---- 4. WSL itself
Step '4. WSL'
Cmd 'wsl.exe --version'
$v = Wsl @('--version')
if ($LASTEXITCODE -eq 0 -and $v -match 'WSL') { Row PASS 'WSL' (($v -split "`n")[0].Trim()) }
else {
  Row TODO 'WSL' 'the Microsoft Store version of WSL is missing or old'
  if ($CheckOnly) { Row INFO 'next' 'would run: wsl --update' }
  elseif (Ask 'Install/update WSL now (wsl --update)?') {
    Cmd 'wsl.exe --update'; Wsl @('--update') | Write-Host
    $v = Wsl @('--version'); if ($LASTEXITCODE -eq 0) { Row OK 'WSL' (($v -split "`n")[0].Trim()) } else { Row FAIL 'WSL' 'still missing: restart Windows and run this again'; Finish 3 }
  } else { Finish 1 }
}
if (-not $CheckOnly) { Cmd 'wsl.exe --set-default-version 2'; Wsl @('--set-default-version', '2') | Out-Null }

## ---- 5. Ubuntu distro
Step "5. Ubuntu $UbuntuVersion ($Distro)"
Cmd 'wsl.exe --list --quiet'
$list = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
if ($list -notcontains $Distro) {
  Row TODO $Distro 'not installed'
  if ($CheckOnly) { Row INFO 'next' "would run: wsl --install Ubuntu-$UbuntuVersion --name $Distro" ; Finish 0 }
  if (-not (Ask "Install Ubuntu $UbuntuVersion as '$Distro' now?")) { Write-Host '  Not changed.'; Finish 1 }
  Cmd "wsl.exe --install Ubuntu-$UbuntuVersion --name $Distro --no-launch"
  Wsl @('--install', "Ubuntu-$UbuntuVersion", '--name', $Distro, '--no-launch') | Write-Host
  $list = (Wsl @('--list', '--quiet')) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }
  if ($list -notcontains $Distro) { Row FAIL $Distro 'install did not register it (wsl --update, restart, run again)'; Finish 1 }
  Row OK $Distro 'installed'
} else { Row PASS $Distro 'installed' }

Cmd "wsl.exe -d $Distro -- id -un"
$who = LinuxUser $Distro
if ($who -eq 'root' -or -not $who) {
  Row TODO 'Linux user' 'not created yet'
  Write-Host ''
  Write-Host "  Create your Linux user once: open '$Distro' from the Start menu (or run: wsl -d $Distro)."
  Write-Host '  It asks for a new UNIX username and password (remember the password: sudo asks for it).'
  Write-Host '  Then type exit and run this script again.'
  Finish 3
}
Row PASS 'Linux user' $who

Cmd "wsl.exe -d $Distro -u root -- cat /etc/wsl.conf"
$conf = Wsl @('-d', $Distro, '-u', 'root', '--', 'bash', '-lc', 'cat /etc/wsl.conf 2>/dev/null || true')
if ($conf -match '(?m)^\s*systemd\s*=\s*true\s*$') { Row PASS 'systemd' 'on (/etc/wsl.conf)' }
elseif ($CheckOnly) { Row TODO 'systemd' 'off -- would add or update systemd=true under [boot]' }
else {
  $confLines = New-Object System.Collections.Generic.List[string]
  if ($conf) { foreach ($line in ($conf -split "`r?`n")) { $confLines.Add($line) } }
  $bootIndex = -1
  for ($i = 0; $i -lt $confLines.Count; $i++) {
    if ($confLines[$i].Trim() -match '^\[boot\]$') { $bootIndex = $i; break }
  }
  if ($bootIndex -lt 0) {
    if ($confLines.Count -gt 0 -and $confLines[$confLines.Count - 1].Trim() -ne '') { $confLines.Add('') }
    $confLines.Add('[boot]')
    $confLines.Add('systemd=true')
  } else {
    $sectionEnd = $confLines.Count
    for ($i = $bootIndex + 1; $i -lt $confLines.Count; $i++) {
      if ($confLines[$i].Trim() -match '^\[') { $sectionEnd = $i; break }
    }
    $systemdIndex = -1
    for ($i = $bootIndex + 1; $i -lt $sectionEnd; $i++) {
      if ($confLines[$i] -match '^\s*systemd\s*=') { $systemdIndex = $i; break }
    }
    if ($systemdIndex -ge 0) { $confLines[$systemdIndex] = 'systemd=true' }
    else { $confLines.Insert($bootIndex + 1, 'systemd=true') }
  }
  $content = ($confLines -join "`n") + "`n"
  $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($content))
  Cmd 'write /etc/wsl.conf (preserve existing sections; set [boot] systemd=true)'
  Wsl @('-d', $Distro, '-u', 'root', '--', 'bash', '-lc', "printf '%s' '$encoded' | base64 -d > /etc/wsl.conf") | Out-Null
  if ($LASTEXITCODE -ne 0) { Row FAIL 'systemd' 'could not update /etc/wsl.conf'; Finish 1 }
  Cmd "wsl.exe --terminate $Distro"; Wsl @('--terminate', $Distro) | Out-Null
  Row OK 'systemd' 'enabled in /etc/wsl.conf (takes effect at next distro start)'
}

# ---- 6. .wslconfig
Step '6. %USERPROFILE%\.wslconfig'
$ramGB = [math]::Round($cs.TotalPhysicalMemory / 1GB)
$memGB = [math]::Min(12, [math]::Max(4, $ramGB - 4))
$f = Join-Path $env:USERPROFILE '.wslconfig'
$lines = New-Object System.Collections.Generic.List[string]
if (Test-Path $f) { foreach ($l in (Get-Content $f)) { $lines.Add($l) } }
Write-Host '  --- before ---'; if ($lines.Count) { $lines | ForEach-Object { "    $_" } } else { '    (no file)' }
$changed = $false
function SetKey($sec, $key, $val, [bool]$keepExisting) {
  $h = -1; for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -ieq "[$sec]") { $h = $i; break } }
  if ($h -lt 0) { if ($lines.Count -gt 0 -and $lines[$lines.Count-1].Trim() -ne '') { $lines.Add('') }; $lines.Add("[$sec]"); $lines.Add("$key=$val"); return $true }
  $end = $lines.Count; for ($j = $h+1; $j -lt $lines.Count; $j++) { if ($lines[$j].Trim() -match '^\[') { $end = $j; break } }
  for ($j = $h+1; $j -lt $end; $j++) { if ($lines[$j] -match "^\s*$key\s*=") {
      if ($keepExisting -or $lines[$j].Trim() -eq "$key=$val") { return $false }
      $lines[$j] = "$key=$val"; return $true } }
  $lines.Insert($h+1, "$key=$val"); return $true
}
if (SetKey 'wsl2' 'memory' "${memGB}GB" $true) { $changed = $true; Write-Host "  memory: ${memGB}GB for Linux (this PC has $ramGB GB; Windows keeps the rest)" } else { Write-Host '  memory: your own value is kept' }
if (SetKey 'wsl2' 'vmIdleTimeout' '-1' $false) { $changed = $true }
if (SetKey 'general' 'instanceIdleTimeout' '-1' $false) { $changed = $true }
if (-not $changed) { Row PASS '.wslconfig' 'already set' }
elseif ($CheckOnly) { Row TODO '.wslconfig' 'would be updated as below'; $lines | ForEach-Object { "    $_" } }
elseif (-not (Ask 'Update the global .wslconfig now? This affects every WSL 2 distribution for this Windows user. Applying it will run wsl --shutdown and immediately stop ALL currently running WSL distributions. Save work in every WSL distro first.')) {
  Row WARN '.wslconfig' 'not changed; approval declined and no WSL shutdown was performed'
}
else {
  try {
    if (Test-Path $f) {
      $backup = "$f.bak-$ts"
      if (Test-Path -LiteralPath $backup) { throw "Refusing to overwrite existing backup: $backup" }
      Cmd "Copy-Item $f $backup"
      Copy-Item -LiteralPath $f -Destination $backup -ErrorAction Stop
    }
    Cmd "write $f"
    [IO.File]::WriteAllLines($f, $lines)
  } catch {
    Row FAIL '.wslconfig' "could not safely save the configuration: $($_.Exception.Message)"
    Finish 1
  }
  Write-Host '  --- after ---'; Get-Content $f | ForEach-Object { "    $_" }
  Cmd 'wsl.exe --shutdown   (stops every running WSL distribution for this user)'
  Wsl @('--shutdown') | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Row FAIL '.wslconfig' "configuration was written, but wsl --shutdown failed (exit $LASTEXITCODE); backup retained if one existed"
    Finish 1
  }
  Row OK '.wslconfig' 'updated; all WSL distributions were shut down as explicitly approved'
}

# ---- 7. Logon task: start WSL, wait for RunShore, open Chrome
Step '7. Logon task "RunShore WSL autostart"'
$task = Get-ScheduledTask -TaskName 'RunShore WSL autostart' -ErrorAction SilentlyContinue
$ps1  = Join-Path $env:LOCALAPPDATA 'RunShore\runshore-logon.ps1'
$body = @'
# RunShore logon script, written by scripts/install/windows/prepare_windows_host.ps1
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
$body = $body.Replace('__DISTRO__', $Distro)
function Code($t) { ($t -split "`r?`n" | Where-Object { $_.Trim() -and -not $_.TrimStart().StartsWith('#') }) -join "`n" }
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
  } elseif ($taskIssues.Count -eq 1 -and $taskIssues[0] -eq 'scheduled task is disabled') {
    # runshore-task-disabled: the owner switched autostart off on purpose; respect it, do not block setup.
    Row WARN 'logon task' "disabled by you -- left off (RunShore will not start at Windows logon; enable it in Task Scheduler to change)"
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

# ---- Next
Step 'READY'
Write-Host "  This PC is ready for RunShore. Next, in Ubuntu ('$Distro' in the Start menu):"
Write-Host '    1. get or unpack the RunShore release inside Ubuntu, then cd into its folder'
Write-Host '    2. bash setup/setup.sh'
Write-Host '    3. bash scripts/install/linux_host.sh validate'
Write-Host '  A release file downloaded on Windows is at /mnt/c/Users/<you>/Downloads/ inside Ubuntu.'
Finish 0
