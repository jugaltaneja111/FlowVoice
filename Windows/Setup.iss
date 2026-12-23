[Setup]
AppId=FlowVoice.Desktop
AppName=FlowVoice
AppVersion=0.10.1
DefaultDirName={localappdata}\Programs\FlowVoice
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\installer
OutputBaseFilename=FlowVoice-Setup-0.10.1-x64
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
[Run]
Filename: "{app}\FlowVoice.exe"; Description: "Launch FlowVoice"; Flags: nowait postinstall skipifsilent
