#define AppName "Kiwy Remote"
[Setup]
AppId=KiwyRemote.Windows
AppName={#AppName}
AppVersion=0.5.0
AppVerName={#AppName} 0.5.0 (preview)
AppPublisher=Kiwy-dev
AppPublisherURL=https://github.com/Kiwy-dev/kiwy-remote
AppSupportURL=https://github.com/Kiwy-dev/kiwy-remote/issues
VersionInfoVersion=0.5.0.0
DefaultDirName={localappdata}\Programs\Kiwy Remote
DisableDirPage=yes
DisableProgramGroupPage=yes
UsePreviousAppDir=no
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputBaseFilename=KiwyRemote-Setup-x64
SetupIconFile=..\..\windows\KiwyRemote\Kiwy.ico
UninstallDisplayIcon={app}\KiwyRemote.exe
UninstallDisplayName=Kiwy Remote
Uninstallable=yes
WizardStyle=modern
Compression=lzma2/normal
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
LicenseFile={#Payload}\LICENSE

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "{#Payload}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Kiwy Remote\Kiwy Remote"; Filename: "{app}\KiwyRemote.exe"; WorkingDir: "{app}"
Name: "{userprograms}\Kiwy Remote\{cm:UninstallProgram,Kiwy Remote}"; Filename: "{uninstallexe}"
Name: "{userdesktop}\Kiwy Remote"; Filename: "{app}\KiwyRemote.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\KiwyRemote.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Kiwy Remote}"; Flags: nowait postinstall skipifsilent unchecked

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Kiwy Remote"; Flags: uninsdeletevalue

[UninstallDelete]
Type: files; Name: "{localappdata}\KiwyRemote\devices.dat"
Type: files; Name: "{localappdata}\KiwyRemote\devices.dat.tmp"
Type: files; Name: "{localappdata}\KiwyRemote\session-*.bin"
