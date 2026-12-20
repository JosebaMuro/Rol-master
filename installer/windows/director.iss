; Instalador de Amo del Calabozo para Windows (Inno Setup 6)
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{6F7B2C1E-3D4A-4E59-9C7B-5A1D2E3F4B6C}
AppName=Amo del Calabozo
AppVersion={#AppVersion}
AppPublisher=Joseba
DefaultDirName={autopf}\Director de Rol
DefaultGroupName=Amo del Calabozo
OutputBaseFilename=AmoDelCalabozo-windows-x64-setup
OutputDir=Output
Compression=lzma2/ultra64
SolidCompression=yes
#ifdef Repartir
DiskSpanning=yes
DiskSliceSize=max
#endif
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
UninstallDisplayIcon={app}\director_de_rol.exe

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Excludes: "incluidos"; Flags: ignoreversion recursesubdirs createallsubdirs
; Voces y Whisper incluidos: los pesos de los modelos apenas se comprimen y comprimirlos alarga mucho la compilación
Source: "..\..\build\windows\x64\runner\Release\incluidos\*"; DestDir: "{app}\incluidos"; Flags: ignoreversion recursesubdirs createallsubdirs nocompression

[InstallDelete]
; Al actualizar, quita los modelos incluidos de la versión anterior
Type: filesandordirs; Name: "{app}\incluidos"

[Icons]
Name: "{group}\Amo del Calabozo"; Filename: "{app}\director_de_rol.exe"
Name: "{autodesktop}\Amo del Calabozo"; Filename: "{app}\director_de_rol.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\director_de_rol.exe"; Description: "{cm:LaunchProgram,Amo del Calabozo}"; Flags: nowait postinstall skipifsilent
