; Build with:
;   iscc /DMyArch=x64compatible /DMyOutput=Veil-Windows-x64 /DMySource=dist\Veil-x64 apps\windows\veil.iss
#ifndef MyArch
  #define MyArch "x64compatible"
#endif
#ifndef MyOutput
  #define MyOutput "Veil-Windows"
#endif
#ifndef MySource
  #define MySource "dist\Veil"
#endif
#ifndef MyVersion
  #define MyVersion "1.1"
#endif

[Setup]
AppId={{7A17D7D0-4D62-4D57-9C55-1234567890AB}
AppName=Veil
AppVersion={#MyVersion}
AppPublisher=Veil
DefaultDirName={autopf}\Veil
DefaultGroupName=Veil
DisableProgramGroupPage=yes
OutputBaseFilename={#MyOutput}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed={#MyArch}
ArchitecturesInstallIn64BitMode={#MyArch}
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
UninstallDisplayIcon={app}\Veil.exe
SetupIconFile=Veil.Windows\Assets\veil.ico

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"; Flags: unchecked

[Files]
Source: "{#MySource}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Veil"; Filename: "{app}\Veil.exe"
Name: "{autodesktop}\Veil"; Filename: "{app}\Veil.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Veil.exe"; Description: "Launch Veil"; Flags: nowait postinstall skipifsilent
