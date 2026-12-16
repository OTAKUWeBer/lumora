; Lumora Windows installer (Inno Setup 6)
;
;   flutter build windows --release
;   "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" installer\lumora.iss
;
; Output: dist\Lumora-<version>-windows-setup.exe
; Override the version from the command line: ISCC /DAppVersion=1.2.0 installer\lumora.iss

#ifndef AppVersion
  #define AppVersion "2.1.3"
#endif
#define AppName "Lumora"
#define AppExe "lumora.exe"
#define AppPublisher "OTAKUWeBer"
#define AppUrl "https://github.com/OTAKUWeBer/lumora"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
; Keep this AppId forever: upgrades and uninstall rely on it.
AppId={{6F1C2B7A-4E3D-4B8A-9C61-2D5E8F0A7B13}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}/issues
AppUpdatesURL={#AppUrl}/releases
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; Per-user by default (no admin prompt); the user can choose "all users" instead.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=..\dist
OutputBaseFilename={#AppName}-{#AppVersion}-windows-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} music player setup

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; The whole Flutter release folder: exe, DLLs (flutter, libmpv, plugins) and data\.
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\{cm:UninstallProgram,{#AppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

; Uninstalling removes only what was installed. Lumora writes nothing into its install
; folder (the library database, settings and download tools live in %APPDATA% and are kept,
; so a reinstall remembers everything), and the folder may be one the user picked that
; holds other files: never delete it wholesale.
