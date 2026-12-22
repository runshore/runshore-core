; scripts/install/windows/app/RunShore.iss -- RunShore-Setup.exe (Inno Setup 6), containerd edition.
; Build (Windows): ISCC.exe RunShore.iss   (paths below are relative to this file, as in the repo)
; Installs the Windows install scripts + launcher to Program Files\RunShore, adds Start menu items,
; then (ticked on the last page) runs install_runshore_windows.ps1 in a window: code from GitHub with a
; read-only deploy key, WSL 2 Ubuntu, k3s, setup.sh. Uninstall removes the app and the logon task;
; it removes the RunShore distro only if you say yes (backed up first). Other WSL distros: never touched.
#define AppName "RunShore"
#define AppVer "0.1.0"
#define Branch "work/containerd-runtime"
#define TaskName "RunShore WSL autostart"

[Setup]
AppId={{6C1E0B5E-7F2A-4D51-9B7E-2A8D3C5E9F14}
AppName={#AppName}
AppVersion={#AppVer}
AppVerName={#AppName} {#AppVer} (containerd edition, testing)
AppPublisher=RunShore
DefaultDirName={autopf}\RunShore
DefaultGroupName=RunShore
DisableProgramGroupPage=yes
PrivilegesRequired=admin
OutputDir=output
OutputBaseFilename=RunShore-Setup-{#AppVer}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayName=RunShore (Windows, WSL 2)
SetupLogging=yes

[Files]
Source: "..\..\versions.env"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\install_runshore_windows.ps1"; DestDir: "{app}\windows"; Flags: ignoreversion
Source: "..\prepare_windows_host.ps1"; DestDir: "{app}\windows"; Flags: ignoreversion
Source: "runshore.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "README.md"; DestDir: "{app}"; Flags: ignoreversion

[Tasks]
Name: "autostart"; Description: "Start RunShore automatically when I log on to Windows (recommended while testing)"

[Icons]
Name: "{group}\Open RunShore"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File ""{app}\runshore.ps1"" open"; WorkingDir: "{app}"
Name: "{group}\Start RunShore"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\runshore.ps1"" start"; WorkingDir: "{app}"
Name: "{group}\Stop RunShore"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\runshore.ps1"" stop"; WorkingDir: "{app}"
Name: "{group}\RunShore status"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\runshore.ps1"" status"; WorkingDir: "{app}"
Name: "{group}\Repair RunShore"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\runshore.ps1"" repair"; WorkingDir: "{app}"
Name: "{group}\RunShore logs"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\runshore.ps1"" logs"; WorkingDir: "{app}"
Name: "{group}\Back up and remove the RunShore distro"; Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\runshore.ps1"" remove-distro"; WorkingDir: "{app}"
Name: "{group}\Uninstall RunShore"; Filename: "{uninstallexe}"

[Run]
Filename: "powershell.exe"; Parameters: "-NoProfile -ExecutionPolicy Bypass -NoExit -File ""{app}\windows\install_runshore_windows.ps1"" -Branch ""{#Branch}"""; WorkingDir: "{app}\windows"; Description: "Install RunShore now (opens a window: GitHub deploy key, WSL 2, k3s, setup -- 20 to 40 minutes)"; Flags: postinstall waituntilterminated
Filename: "powershell.exe"; Parameters: "-NoProfile -Command ""Enable-ScheduledTask -TaskName '{#TaskName}' -ErrorAction SilentlyContinue | Out-Null"""; Flags: runhidden; Tasks: autostart
Filename: "powershell.exe"; Parameters: "-NoProfile -Command ""Disable-ScheduledTask -TaskName '{#TaskName}' -ErrorAction SilentlyContinue | Out-Null"""; Flags: runhidden; Tasks: not autostart

[UninstallRun]
Filename: "powershell.exe"; Parameters: "-NoProfile -Command ""Unregister-ScheduledTask -TaskName '{#TaskName}' -Confirm:$false -ErrorAction SilentlyContinue; Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'RunShore\runshore-logon.ps1') -ErrorAction SilentlyContinue"""; Flags: runhidden; RunOnceId: "RemoveRunShoreAutostart"

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  rc: Integer;
begin
  if CurUninstallStep = usUninstall then
  begin
    if MsgBox('Also back up and remove the RunShore WSL distro (RunShore-Ubuntu-24.04)?' + #13#10 + #13#10 +
              'Yes: it is exported to %USERPROFILE%\RunShore\backups first, then removed after you type REMOVE.' + #13#10 +
              'No: the distro and its data stay; only this app is removed. Other WSL distros are never touched.',
              mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
      Exec('powershell.exe', '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{app}\runshore.ps1') + '" remove-distro',
           ExpandConstant('{app}'), SW_SHOW, ewWaitUntilTerminated, rc);
  end;
end;
