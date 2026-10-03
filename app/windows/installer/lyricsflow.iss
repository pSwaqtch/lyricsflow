; Lyricsflow Windows installer (Inno Setup 6).
;
; Build the app first, then compile from app/:
;   flutter build windows --release --no-tree-shake-icons --dart-define=SPOTIFY_CLIENT_ID=<id>
;   iscc /DAppVersion=1.0.0 windows\installer\lyricsflow.iss
; -> build\installer\Lyricsflow-<version>-windows-setup.exe
;
; Per-user install (no admin prompt) to %LOCALAPPDATA%\Programs\Lyricsflow,
; Start-menu shortcut, optional desktop shortcut, uninstall entry. The
; Visual C++ runtime DLLs Flutter needs are copied from the build machine,
; so the app also starts on a clean Windows install.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppName "Lyricsflow"
#define AppExe "lyricsflow.exe"
#define BuildDir "..\..\build\windows\x64\runner\Release"
; 64-bit System32. ISCC is a 32-bit program, so Windows redirects its
; "System32" to SysWOW64 (32-bit DLLs); "Sysnative" reaches the real one.
#if FileExists(GetEnv("SystemRoot") + "\Sysnative\vcruntime140_1.dll")
  #define SysDir GetEnv("SystemRoot") + "\Sysnative"
#else
  #define SysDir GetEnv("SystemRoot") + "\System32"
#endif

[Setup]
AppId={{534D5CDE-EF5E-4232-ADB4-FCA7EFED854F}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Krupal Virani
AppPublisherURL=https://github.com/pSwaqtch/lyricsflow
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\build\installer
OutputBaseFilename={#AppName}-{#AppVersion}-windows-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Close a running copy before replacing its files.
CloseApplications=yes

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; Visual C++ runtime (app-local), needed by Flutter and its plugins.
Source: "{#SysDir}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SysDir}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SysDir}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
