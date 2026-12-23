[Setup]
AppId=FlowVoice.Desktop
AppName=FlowVoice
AppVersion=0.12.0
DefaultDirName={localappdata}\Programs\FlowVoice
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\installer
OutputBaseFilename=FlowVoice-Setup-0.12.0-x64
SetupIconFile=FlowVoice.ico
UninstallDisplayIcon={app}\FlowVoice.exe
WizardStyle=modern
Compression=lzma2/fast
SolidCompression=yes
DisableProgramGroupPage=yes
AppMutex=Local\FlowVoiceDesktopPreview
[Files]
Source: "..\preview\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{userprograms}\FlowVoice"; Filename: "{app}\FlowVoice.exe"; WorkingDir: "{app}"; IconFilename: "{app}\FlowVoice.exe"
[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "FlowVoice"; Flags: uninsdeletevalue
[Run]
Filename: "{app}\FlowVoice.exe"; Description: "Launch FlowVoice"; Flags: nowait postinstall skipifsilent
