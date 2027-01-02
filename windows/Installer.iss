#ifndef Version
  #error Give it a version
#endif
#ifndef Kind
  #define Kind "x64"
#endif

[Setup]
AppId={{6C1B8A52-3F0D-4E5B-9C57-EE7EE0B1A2D4}
AppName=Eevee
AppVersion={#Version}
AppVerName=Eevee {#Version}
AppPublisher=Eevee
AppPublisherURL=https://github.com/Maestro2903/eevee
AppSupportURL=https://github.com/Maestro2903/eevee/issues
VersionInfoVersion={#Version}
DefaultDirName={userpf}\Eevee
PrivilegesRequired=lowest
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
SourceDir={#Source}
OutputDir={#To}
OutputBaseFilename=Eevee-{#Version}-Windows-{#Kind}
Compression=lzma2/max
SolidCompression=yes
LZMAUseSeparateProcess=yes
LZMANumBlockThreads=4
#if Kind == "ARM64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
MinVersion=10.0.22621
SetupIconFile=Eevee.ico
UninstallDisplayIcon={app}\Eevee.exe
WizardStyle=modern
CloseApplications=force
RestartApplications=no
SetupMutex=EeveeSetup

[InstallDelete]
Type: filesandordirs; Name: "{app}\brain"
Type: filesandordirs; Name: "{app}\Ear"
Type: files; Name: "{app}\*.dll"

[Files]
Source: "*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Eevee"; Filename: "{app}\Eevee.exe"

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Eevee"; Flags: dontcreatekey uninsdeletevalue

[Run]
Filename: "{app}\Eevee.exe"; Description: "Open Eevee"; Flags: nowait postinstall skipifsilent
Filename: "{app}\Eevee.exe"; Parameters: "--quiet"; Flags: nowait; Check: Reopens

[UninstallDelete]
Type: filesandordirs; Name: "{app}\brain"

[Code]
function Reopens: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:reopen|no}') = 'yes');
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Place: String;
begin
  if CurUninstallStep <> usPostUninstall then exit;
  Place := ExpandConstant('{localappdata}\Eevee');
  if DirExists(Place) and not UninstallSilent and
     (MsgBox('Delete your chats, memories and keys on this PC too?', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    DelTree(Place, True, True, True);
end;
