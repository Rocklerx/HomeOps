; Inno Setup script for the HomeOps Windows installer.
; Built by scripts\package_windows.ps1 (ISCC.exe /DAppVersion=... /DStageDir=...).
;
; Per-user install: no administrator rights are needed. Files go to
; %LOCALAPPDATA%\Programs\HomeOps. The database (servers, history, settings)
; and the encrypted credential store live in %APPDATA%\HomeOps\HomeOps and
; are kept on uninstall.

#ifndef AppVersion
  #define AppVersion "1.8.0"
#endif
#ifndef StageDir
  #define StageDir "..\build\windows\stage\HomeOps"
#endif
#ifndef OutputDir
  #define OutputDir "..\releases"
#endif

#define AppName "HomeOps"
#define AppExeName "HomeOps.exe"

[Setup]
AppId={{7C3B2F4E-9A1D-4E6B-8F2C-5D0A9B1E3C47}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=HomeOps
AppComments=Agentless homelab management over SSH and SFTP
VersionInfoVersion={#AppVersion}.0
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} Setup
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=HomeOps-Windows-{#AppVersion}-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Close a running HomeOps (single-instance mutex created by the app).
AppMutex=HomeOps.SingleInstance
CloseApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
; 1.8.0: an update started from HomeOps (Settings > About) runs this Setup
; silently with /update=1 once HomeOps has closed; HomeOps opens again.
Filename: "{app}\{#AppExeName}"; Flags: nowait runasoriginaluser; Check: IsUpdate

[Code]
function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:update|0}') = '1';
end;
