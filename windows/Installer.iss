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

[Files]
Source: "*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Eevee"; Filename: "{app}\Eevee.exe"

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Eevee"; Flags: dontcreatekey uninsdeletevalue

[Run]
Filename: "{app}\Eevee.exe"; Description: "Open Eevee"; Flags: nowait postinstall skipifsilent
Filename: "{app}\Eevee.exe"; Parameters: "--quiet"; Flags: nowait; Check: Reopens

[UninstallRun]
Filename: "{app}\Eevee.exe"; Parameters: "--lid-back"; Flags: runhidden; RunOnceId: "Lid"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\brain"
Type: filesandordirs; Name: "{app}\old"

[Code]
var
  Moved, Copying, Finished: Boolean;
  Place: String;

function Reopens: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:reopen|no}') = 'yes');
end;

procedure Wipe(Path: String);
begin
  if DirExists(Path) then DelTree(Path, True, True, True) else DeleteFile(Path);
end;

function Shift(From, Into: String): Integer;
var
  Found: TFindRec;
  Names: TStringList;
  I: Integer;
begin
  Result := 0;
  Names := TStringList.Create;
  try
    if FindFirst(From + '\*', Found) then
    try
      repeat
        if (Found.Name <> '.') and (Found.Name <> '..') and (Found.Name <> 'old') and (Pos('unins', Found.Name) <> 1) then Names.Add(Found.Name);
      until not FindNext(Found);
    finally
      FindClose(Found);
    end;
    for I := 0 to Names.Count - 1 do
    begin
      if Into = '' then Wipe(From + '\' + Names[I])
      else
      begin
        Wipe(Into + '\' + Names[I]);
        if not RenameFile(From + '\' + Names[I], Into + '\' + Names[I]) then Result := Result + 1;
      end;
    end;
  finally
    Names.Free;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Here, Old: String;
begin
  Here := ExpandConstant('{app}');
  Old := Here + '\old';
  if CurStep = ssInstall then
  begin
    Place := Here;
    if FileExists(Old + '\whole') and FileExists(Old + '\Eevee.exe') then
    begin
      Moved := True;
      Shift(Here, '');
    end
    else if FileExists(Here + '\Eevee.exe') then
    begin
      DelTree(Old, True, True, True);
      ForceDirectories(Old);
      Moved := True;
      if Shift(Here, Old) > 0 then RaiseException('Eevee is still open. Close it and try again.');
      SaveStringToFile(Old + '\whole', 'yes', False);
    end;
    Copying := True;
  end;
  if CurStep = ssPostInstall then
  begin
    Finished := True;
    DeleteFile(Old + '\whole');
    DelTree(Old, True, True, True);
  end;
end;

procedure DeinitializeSetup;
var
  Here: String;
  Code, Tries: Integer;
  Back: Boolean;
begin
  if Finished then exit;
  Here := Place;
  if Here = '' then Here := ExpandConstant('{userpf}\Eevee');
  Back := False;
  if Moved then
  begin
    if Copying then Shift(Here, '');
    DeleteFile(Here + '\old\whole');
    for Tries := 1 to 40 do
    begin
      Back := Shift(Here + '\old', Here) = 0;
      if Back then break;
      Sleep(500);
    end;
    if Back then DelTree(Here + '\old', True, True, True) else Log('The old copy could not be put back.');
  end;
  if (ExpandConstant('{param:reopen|no}') = 'yes') and FileExists(Here + '\Eevee.exe') then
    Exec(Here + '\Eevee.exe', '--quiet', Here, SW_SHOWNORMAL, ewNoWait, Code);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Place: String;
  Code: Integer;
begin
  if CurUninstallStep = usUninstall then
  begin
    Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /T /IM Eevee.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
    Sleep(1500);
  end;
  if CurUninstallStep <> usPostUninstall then exit;
  Place := ExpandConstant('{localappdata}\Eevee');
  if DirExists(Place) and not UninstallSilent and
     (MsgBox('Delete your chats, memories and keys on this PC too?', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    DelTree(Place, True, True, True);
end;
