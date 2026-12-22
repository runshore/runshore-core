<#
scripts/install/windows/app/build.ps1 -- builds RunShore-Setup.exe on a Windows PC from this repo.
WHERE TO RUN: on the Windows PC, PowerShell, from a copy of the repo:
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\install\windows\app\build.ps1
1. PowerShell parse check of the Windows .ps1 files   2. Inno Setup 6 (asks before installing it)
3. ISCC compile   4. copy the .exe to Downloads, SHA256   Result line also goes to output\result.txt.
#>
$ErrorActionPreference = 'Continue'; $ProgressPreference = 'SilentlyContinue'
$here = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..')).Path   # repo root
$outDir = Join-Path $PSScriptRoot 'output'; New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$res = Join-Path $outDir 'result.txt'
# not named R: "r" is a built-in alias (Invoke-History) and aliases win over functions
function Result($m) { Set-Content -LiteralPath $res -Value $m; Write-Host ''; Write-Host $m; exit 0 }
function Cmd($m) { Write-Host "+ $m" }

Write-Host '==== 1. parse check'
foreach ($f in Get-ChildItem -Path (Join-Path $here 'scripts\install\windows') -Recurse -Filter *.ps1) {
  $e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
  if ($e) { Write-Host "  PARSE-ERROR $($f.Name)"; $e | ForEach-Object { Write-Host "    $_" }; Result "BUILD: FAIL parse $($f.Name)" }
  Write-Host "  PARSE-OK $($f.Name)"
}

Write-Host ''; Write-Host '==== 2. Inno Setup 6'
function FindIscc {
  @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
}
$iscc = FindIscc
if (-not $iscc) {
  Write-Host '  Inno Setup 6 is not installed. Source: https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe (the official release).'
  Write-Host '  Its digital signature is checked before it runs.'
  if ((Read-Host 'Download and install Inno Setup 6? (Type y and Enter. Do not paste other commands while this waits.)') -ne 'y') { Result 'BUILD: STOP Inno Setup not installed' }
  $exe = Join-Path $env:TEMP 'innosetup-6.exe'
  Cmd "Invoke-WebRequest https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe -OutFile $exe"
  try { Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe' -OutFile $exe } catch { Result "BUILD: FAIL download Inno Setup: $($_.Exception.Message)" }
  $sig = Get-AuthenticodeSignature -FilePath $exe
  Write-Host ("  signature: {0}   signer: {1}" -f $sig.Status, $sig.SignerCertificate.Subject)
  if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'CN="?Pyrsys B\.V\."?(,|$)') { Remove-Item $exe -ErrorAction SilentlyContinue; Result 'BUILD: FAIL Inno Setup download is not validly signed -- not run' }
  Cmd "$exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-"
  Start-Process -FilePath $exe -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-' -Wait
  Remove-Item $exe -ErrorAction SilentlyContinue
  $iscc = FindIscc
  if (-not $iscc) { Result 'BUILD: FAIL Inno Setup installed but ISCC.exe not found' }
}
Write-Host "  ISCC: $iscc"

Write-Host ''; Write-Host '==== 3. compile'
$iss = Join-Path $here 'scripts\install\windows\app\RunShore.iss'
Cmd "ISCC.exe `"$iss`""
& $iscc $iss | Out-Host
if ($LASTEXITCODE -ne 0) { Result "BUILD: FAIL ISCC exit $LASTEXITCODE" }
$out = Get-ChildItem -Path (Join-Path $here 'scripts\install\windows\app\output') -Filter 'RunShore-Setup-*.exe' | Sort-Object LastWriteTime | Select-Object -Last 1
if (-not $out) { Result 'BUILD: FAIL no RunShore-Setup-*.exe produced' }

Write-Host ''; Write-Host '==== 4. deliver'
$dest = Join-Path $env:USERPROFILE ("Downloads\" + $out.Name)
Cmd "copy $($out.Name) -> $dest"
Copy-Item -LiteralPath $out.FullName -Destination $dest -Force
$sha = (Get-FileHash -Algorithm SHA256 -LiteralPath $dest).Hash
Result ("BUILD: PASS {0} {1:N1}MB sha256={2} staged={3}" -f $dest, ($out.Length / 1MB), $sha, $out.FullName)
