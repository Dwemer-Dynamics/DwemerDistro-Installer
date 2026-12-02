#ifndef AppVersion
#define AppVersion "1.0"
#endif

#ifndef LauncherExeName
#define LauncherExeName "DwemerDistro.exe"
#endif

#ifndef EnableDiskSpanning
#define EnableDiskSpanning "no"
#endif

#define AppName "DwemerDistro"
#define AppPublisher "Dwemer Dynamics"
#define AppUrl "https://dwemerdynamics.hostwiki.io/"

[Setup]
AppId=9B65C1B9-F276-49C4-ABBA-A27FB4993395
AppName={#AppName}
AppVerName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}
AppUpdatesURL={#AppUrl}
DefaultDirName=C:\DwemerDistro
DefaultGroupName=DwemerDistro
; The WSL ownership guard supports only local, absolute, non-redirected paths.
AllowUNCPath=no
AllowNetworkDrive=no
; Always show the folder page so the space check is visible on reinstalls too.
DisableDirPage=no
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=DwemerDistroInstaller
Compression=lzma2/ultra64
SolidCompression=yes
DiskSpanning={#EnableDiskSpanning}
DiskSliceSize=max
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
UninstallFilesDir={app}\Installer
UninstallDisplayIcon={app}\{#LauncherExeName}
SetupIconFile=..\staging\Distro\Misc\ddistro.ico
; Build-Installer.ps1 -SignToolPath defines EnableSigning and passes the "dwemersign" command,
; so the setup program and its uninstaller carry the same Authenticode signature as the files inside.
#ifdef EnableSigning
SignTool=dwemersign
SignedUninstaller=yes
#endif

[Messages]
; The folder page shows its own space line, including the WSL disk.
DiskSpaceMBLabel=
DiskSpaceGBLabel=
PrepareToInstallNeedsRestart=After Windows restarts, run the DwemerDistro installer again to finish setup.%n%nRestart Windows now?

[InstallDelete]
Type: filesandordirs; Name: "{app}\Payload"
Type: filesandordirs; Name: "{app}\Resources"
Type: filesandordirs; Name: "{app}\Installer\InnoRuntime"
Type: files; Name: "{app}\Installer\unins*.exe"
Type: files; Name: "{app}\Installer\unins*.dat"
Type: files; Name: "{app}\Installer\unins*.msg"
Type: files; Name: "{app}\Logs\bootstrap.log"
Type: files; Name: "{app}\Logs\uninstall.log"
Type: files; Name: "{app}\Logs\windows-features.log"

[Dirs]
Name: "{app}\Logs"; Permissions: users-modify
Name: "{app}\Distro"; Permissions: users-modify; Check: ShouldInstallWsl
Name: "{app}\WSL"; Permissions: users-modify; Check: ShouldInstallWsl
Name: "{app}\WSL\DwemerAI4Skyrim3"; Permissions: users-modify; Check: ShouldInstallWsl
Name: "{app}\Installer"

[Files]
Source: "..\staging\Launcher\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\staging\Support\Uninstall.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\staging\Support\Uninstall.exe"; DestDir: "{app}\Installer"; DestName: "Uninstaller.exe"; Flags: ignoreversion
Source: "..\staging\Support\DwemerDistroPrereq.exe"; DestDir: "{app}\Installer"; Flags: ignoreversion
Source: "..\staging\Support\DwemerDistroPrereq.exe"; DestDir: "{tmp}"; Flags: dontcopy
Source: "..\assets\Manual WSL Uninstall.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\assets\Uninstall Distro.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\assets\Update Launcher.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\staging\Distro\*"; DestDir: "{app}\Distro"; Flags: ignoreversion recursesubdirs createallsubdirs; Check: ShouldInstallWsl
Source: "..\scripts\DwemerDistroActions.bat"; DestDir: "{app}\Installer"; Flags: ignoreversion
Source: "..\scripts\UpdateLauncher.ps1"; DestDir: "{app}\Installer"; Flags: ignoreversion

[Icons]
Name: "{commonprograms}\DwemerDistro\DwemerDistro"; Filename: "{app}\{#LauncherExeName}"; WorkingDir: "{app}"; IconFilename: "{app}\{#LauncherExeName}"
Name: "{commonprograms}\DwemerDistro\Update Launcher"; Filename: "{app}\Update Launcher.bat"; WorkingDir: "{app}"; IconFilename: "{app}\{#LauncherExeName}"

[UninstallDelete]
Type: files; Name: "{userdesktop}\DwemerDistro.lnk"
Type: files; Name: "{commondesktop}\DwemerDistro.lnk"
Type: files; Name: "{app}\Manual WSL Uninstall.txt"
Type: files; Name: "{app}\Uninstall Distro.bat"
Type: files; Name: "{app}\Update Launcher.bat"
Type: files; Name: "{app}\Logs\install.log"
Type: files; Name: "{app}\Logs\install-stage.txt"
Type: files; Name: "{app}\Logs\bootstrap.log"
Type: files; Name: "{app}\Logs\uninstall.log"
Type: files; Name: "{app}\Logs\windows-features.log"
Type: files; Name: "{app}\Logs\launcher-recovery-update.log"
Type: filesandordirs; Name: "{app}\LauncherBackup"

[Code]
const
  ModeFull = 0;
  ModeFullManualWsl = 1;
  ModeLauncherOnly = 2;
  { Full install = about 5 GB of extracted files plus the WSL disk created by wsl --import.
    A laptop with about 10 GB free failed; 15 GB is a conservative gate. }
  FullInstallRequiredGB = 15;
  LauncherOnlyRequiredGB = 1;
  StageNone = 0;
  StagePrereq = 1;
  StageImport = 2;

var
  SpaceLabel: TNewStaticText;
  AdvancedCheckBox: TNewCheckBox;
  AdvancedPage: TWizardPage;
  FullRadio: TNewRadioButton;
  ManualWslRadio: TNewRadioButton;
  LauncherOnlyRadio: TNewRadioButton;
  AdvancedSpaceLabel: TNewStaticText;
  PrereqPage: TOutputMarqueeProgressWizardPage;
  PreparingOpenLogButton: TNewButton;
  StartLauncherCheckBox: TNewCheckBox;
  CreateDesktopShortcutCheckBox: TNewCheckBox;
  FinishedOpenLogButton: TNewButton;
  PrereqRan: Boolean;
  PrereqExitCode: Integer;
  WslImportFailed: Boolean;
  WslImportStartFailed: Boolean;
  WslImportExitCode: Integer;
  ProgressTimerID: LongWord;
  ProgressStartTick: LongWord;
  ProgressStage: Integer;
  InProgressTimer: Boolean;
  PrevDirEditChange: TNotifyEvent;

function SetTimer(hWnd, nIDEvent, uElapse, lpTimerFunc: LongWord): LongWord;
  external 'SetTimer@user32.dll stdcall';
function KillTimer(hWnd, uIDEvent: LongWord): Integer;
  external 'KillTimer@user32.dll stdcall';
function GetTickCount(): LongWord;
  external 'GetTickCount@kernel32.dll stdcall';

function GetSetupMode(): Integer;
begin
  Result := ModeFull;
  if (AdvancedCheckBox <> nil) and AdvancedCheckBox.Checked then begin
    if LauncherOnlyRadio.Checked then
      Result := ModeLauncherOnly
    else if ManualWslRadio.Checked then
      Result := ModeFullManualWsl;
  end;
end;

function ShouldInstallWsl(): Boolean;
begin
  Result := GetSetupMode() <> ModeLauncherOnly;
end;

function ShouldPrepareWsl(): Boolean;
begin
  Result := GetSetupMode() = ModeFull;
end;

function GetInstallLogPath(): String;
begin
  Result := ExpandConstant('{app}\Logs\install.log');
end;

function GetStagePath(): String;
begin
  Result := ExpandConstant('{app}\Logs\install-stage.txt');
end;

function GetInstallDrive(): String;
begin
  Result := ExtractFileDrive(WizardDirValue);
end;

{ Sizes are shown in binary GB, matching File Explorer. }
function FormatGB(Bytes: Int64): String;
var
  Tenths: Int64;
begin
  Tenths := (Bytes * 10) div 1073741824;
  Result := IntToStr(Tenths div 10) + '.' + IntToStr(Tenths mod 10) + ' GB';
end;

function GetRequiredGB(Mode: Integer): Integer;
begin
  if Mode = ModeLauncherOnly then
    Result := LauncherOnlyRequiredGB
  else
    Result := FullInstallRequiredGB;
end;

function GetRequiredBytes(Mode: Integer): Int64;
begin
  Result := GetRequiredGB(Mode);
  Result := Result * 1073741824;
end;

function GetFreeBytes(var FreeBytes: Int64): Boolean;
var
  Drive: String;
  TotalBytes: Int64;
begin
  Drive := GetInstallDrive();
  Result := (Drive <> '') and GetSpaceOnDisk64(AddBackslash(Drive), FreeBytes, TotalBytes);
end;

function HasEnoughSpace(Mode: Integer): Boolean;
var
  FreeBytes: Int64;
begin
  { If free space cannot be read, Inno's own folder validation still applies. }
  Result := (not GetFreeBytes(FreeBytes)) or (FreeBytes >= GetRequiredBytes(Mode));
end;

function GetSpaceText(Mode: Integer): String;
var
  Drive: String;
  FreeBytes: Int64;
begin
  Drive := GetInstallDrive();
  Result := 'Space needed on ' + Drive + ' ' + IntToStr(GetRequiredGB(Mode)) + ' GB';
  if Mode = ModeLauncherOnly then
    Result := Result + ' (launcher only)'
  else
    Result := Result + ' (about 5 GB of setup files plus the WSL disk)';

  if GetFreeBytes(FreeBytes) then
    Result := Result + #13#10 + 'Space available on ' + Drive + ' ' + FormatGB(FreeBytes)
  else
    Result := Result + #13#10 + 'Space available on ' + Drive + ' could not be checked';

  if Mode <> ModeLauncherOnly then
    Result := Result + #13#10 + 'The 4.7 GB WSL image file is deleted after a successful import.';

  if not HasEnoughSpace(Mode) then
    Result := Result + #13#10 + 'Not enough space. Choose another drive or free up space.';
end;

procedure ShowSpaceText(ALabel: TNewStaticText; Mode: Integer);
begin
  { Hidden while resizing so the grown label repaints in full. }
  ALabel.Visible := False;
  ALabel.Caption := GetSpaceText(Mode);
  if HasEnoughSpace(Mode) then
    ALabel.Font.Color := WizardForm.SelectDirLabel.Font.Color
  else
    ALabel.Font.Color := $0000B0;
  WizardForm.AdjustLabelHeight(ALabel);
  ALabel.Visible := True;
end;

procedure UpdateSpaceLabels();
begin
  if SpaceLabel <> nil then begin
    ShowSpaceText(SpaceLabel, ModeFull);
    AdvancedCheckBox.Top := SpaceLabel.Top + SpaceLabel.Height + ScaleY(14);
  end;
  if AdvancedSpaceLabel <> nil then
    ShowSpaceText(AdvancedSpaceLabel, GetSetupMode());
end;

procedure DirEditChange(Sender: TObject);
begin
  if PrevDirEditChange <> nil then
    PrevDirEditChange(Sender);
  UpdateSpaceLabels();
end;

procedure AdvancedRadioClick(Sender: TObject);
begin
  UpdateSpaceLabels();
end;

function ConfirmEnoughSpace(Mode: Integer): Boolean;
var
  FreeBytes: Int64;
  Drive: String;
begin
  Result := HasEnoughSpace(Mode);
  if Result then
    exit;

  Drive := GetInstallDrive();
  GetFreeBytes(FreeBytes);
  Log('Not enough free space on ' + Drive + ': ' + IntToStr(FreeBytes) + ' bytes free, ' +
    IntToStr(GetRequiredBytes(Mode)) + ' bytes required.');
  if not WizardSilent then
    MsgBox(
      'There is not enough free space on drive ' + Drive + #13#10 + #13#10 +
      'Needed: ' + IntToStr(GetRequiredGB(Mode)) + ' GB' + #13#10 +
      'Available: ' + FormatGB(FreeBytes) + #13#10 + #13#10 +
      'Choose a folder on another drive or free up space, then click Next again.',
      mbError,
      MB_OK
    );
end;

procedure OpenInstallLog(Sender: TObject);
var
  LogPath: String;
  ErrorCode: Integer;
begin
  LogPath := GetInstallLogPath();
  if not FileExists(LogPath) then begin
    MsgBox('The log file was not found:' + #13#10 + LogPath, mbInformation, MB_OK);
    exit;
  end;
  if not ShellExecAsOriginalUser('open', ExpandConstant('{win}\notepad.exe'), AddQuotes(LogPath), '',
    SW_SHOWNORMAL, ewNoWait, ErrorCode) then
    MsgBox('The log could not be opened. It is saved at:' + #13#10 + LogPath, mbInformation, MB_OK);
end;

function CreateOpenLogButton(AParent: TWinControl): TNewButton;
begin
  Result := TNewButton.Create(WizardForm);
  Result.Parent := AParent;
  Result.Caption := '&Open log';
  Result.Width := WizardForm.NextButton.Width;
  Result.Height := WizardForm.NextButton.Height;
  Result.OnClick := @OpenInstallLog;
  Result.Visible := False;
end;

function CreateWrappedLabel(AParent: TWinControl; ALeft, ATop, AWidth: Integer; const ACaption: String): TNewStaticText;
begin
  Result := TNewStaticText.Create(WizardForm);
  Result.Parent := AParent;
  Result.AutoSize := False;
  Result.WordWrap := True;
  Result.Left := ALeft;
  Result.Top := ATop;
  Result.Width := AWidth;
  Result.Caption := ACaption;
  WizardForm.AdjustLabelHeight(Result);
end;

function CreateAdvancedRadio(ATop: Integer; const ACaption, ADescription: String; var NextTop: Integer): TNewRadioButton;
var
  Description: TNewStaticText;
begin
  Result := TNewRadioButton.Create(AdvancedPage);
  Result.Parent := AdvancedPage.Surface;
  Result.Left := 0;
  Result.Top := ATop;
  Result.Width := AdvancedPage.SurfaceWidth;
  Result.Height := ScaleY(20);
  Result.Caption := ACaption;
  Result.OnClick := @AdvancedRadioClick;

  Description := CreateWrappedLabel(AdvancedPage.Surface, ScaleX(18), ATop + Result.Height + ScaleY(2),
    AdvancedPage.SurfaceWidth - ScaleX(18), ADescription);
  NextTop := Description.Top + Description.Height + ScaleY(12);
end;

procedure InitializeWizard();
var
  NextTop: Integer;
begin
  { Folder page: space line and the Advanced options switch. }
  WizardForm.DiskSpaceLabel.Visible := False;
  SpaceLabel := CreateWrappedLabel(WizardForm.SelectDirPage, WizardForm.SelectDirBrowseLabel.Left,
    WizardForm.DirEdit.Top + WizardForm.DirEdit.Height + ScaleY(16),
    WizardForm.SelectDirPage.ClientWidth - WizardForm.SelectDirBrowseLabel.Left, '');

  AdvancedCheckBox := TNewCheckBox.Create(WizardForm);
  AdvancedCheckBox.Parent := WizardForm.SelectDirPage;
  AdvancedCheckBox.Left := SpaceLabel.Left;
  AdvancedCheckBox.Width := SpaceLabel.Width;
  AdvancedCheckBox.Height := ScaleY(20);
  AdvancedCheckBox.Caption := 'Show &advanced options';
  AdvancedCheckBox.Checked := False;

  PrevDirEditChange := WizardForm.DirEdit.OnChange;
  WizardForm.DirEdit.OnChange := @DirEditChange;

  AdvancedPage :=
    CreateCustomPage(
      wpSelectDir,
      'Advanced options',
      'Most people should keep Full install.'
    );

  NextTop := 0;
  FullRadio := CreateAdvancedRadio(NextTop, '&Full install (recommended)',
    'Installs the launcher and the DwemerDistro WSL server. Turns on the Windows features that WSL needs.',
    NextTop);
  ManualWslRadio := CreateAdvancedRadio(NextTop, 'Full install, I prepare &WSL myself',
    'Does not change Windows features. Choose this only if WSL 2 already works on this PC.',
    NextTop);
  LauncherOnlyRadio := CreateAdvancedRadio(NextTop, '&Launcher only',
    'Installs only the DwemerDistro launcher. WSL is not set up. Run this installer again later for a full install.',
    NextTop);
  FullRadio.Checked := True;

  AdvancedSpaceLabel := CreateWrappedLabel(AdvancedPage.Surface, 0, NextTop + ScaleY(4),
    AdvancedPage.SurfaceWidth, '');

  PrereqPage :=
    CreateOutputMarqueeProgressPage(
      'Preparing Windows',
      'DwemerDistro is turning on the Windows features that WSL needs.'
    );

  PreparingOpenLogButton := CreateOpenLogButton(WizardForm.PreparingPage);

  { Finished page controls; positioned in CurPageChanged once the final text is known. }
  StartLauncherCheckBox := TNewCheckBox.Create(WizardForm);
  StartLauncherCheckBox.Parent := WizardForm.FinishedPage;
  StartLauncherCheckBox.Caption := '&Start DwemerDistro';
  StartLauncherCheckBox.Checked := True;
  StartLauncherCheckBox.Visible := False;

  CreateDesktopShortcutCheckBox := TNewCheckBox.Create(WizardForm);
  CreateDesktopShortcutCheckBox.Parent := WizardForm.FinishedPage;
  CreateDesktopShortcutCheckBox.Caption := 'Create a &desktop shortcut';
  CreateDesktopShortcutCheckBox.Checked := True;
  CreateDesktopShortcutCheckBox.Visible := False;

  FinishedOpenLogButton := CreateOpenLogButton(WizardForm.FinishedPage);
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = AdvancedPage.ID) and not AdvancedCheckBox.Checked;
end;

function FormatElapsed(): String;
var
  Seconds: LongWord;
begin
  Seconds := (GetTickCount() - ProgressStartTick) div 1000;
  Result := IntToStr(Seconds div 60) + ' min ' + IntToStr(Seconds mod 60) + ' s';
end;

function GetImportStageText(): String;
var
  Stage: AnsiString;
begin
  Result := 'Setting up the DwemerDistro WSL server...';
  if not LoadStringFromFile(GetStagePath(), Stage) then
    exit;
  Stage := Trim(Stage);
  if Stage = 'check' then
    Result := 'Checking for an existing DwemerDistro WSL server...'
  else if Stage = 'update' then
    Result := 'Updating WSL...'
  else if Stage = 'import' then
    Result := 'Importing the DwemerDistro WSL server. This can take several minutes...'
  else if Stage = 'verify' then
    Result := 'Checking the imported DwemerDistro WSL server...'
  else if Stage = 'cleanup' then
    Result := 'Deleting the temporary WSL image file...';
end;

{ Runs from the message loop while Exec waits, so the window keeps showing live status. }
procedure ProgressTimerProc(Arg1, Arg2, Arg3, Arg4: LongWord);
var
  Elapsed: String;
begin
  if InProgressTimer then
    exit;
  InProgressTimer := True;
  try
    try
      Elapsed := 'Elapsed: ' + FormatElapsed() + '. Keep this window open.';
      if ProgressStage = StagePrereq then begin
        PrereqPage.SetText('Turning on WSL. This can take several minutes and may download Windows components.', Elapsed);
        PrereqPage.Animate;
      end else if ProgressStage = StageImport then begin
        WizardForm.StatusLabel.Caption := GetImportStageText();
        WizardForm.FilenameLabel.Caption := Elapsed;
      end;
    except
      Log('Progress update failed: ' + GetExceptionMessage);
    end;
  finally
    InProgressTimer := False;
  end;
end;

procedure StartProgressTimer(Stage: Integer);
begin
  ProgressStage := Stage;
  ProgressStartTick := GetTickCount();
  ProgressTimerProc(0, 0, 0, 0);
  ProgressTimerID := SetTimer(0, 0, 500, CreateCallback(@ProgressTimerProc));
end;

procedure StopProgressTimer();
begin
  if ProgressTimerID <> 0 then
    KillTimer(0, ProgressTimerID);
  ProgressTimerID := 0;
  ProgressStage := StageNone;
end;

function RunWslPrerequisiteHelper(): Integer;
var
  ResultCode: Integer;
  PrereqPath: String;
  Params: String;
begin
  ExtractTemporaryFile('DwemerDistroPrereq.exe');
  PrereqPath := ExpandConstant('{tmp}\DwemerDistroPrereq.exe');
  Params := 'prepare-wsl "' + ExpandConstant('{app}') + '"';
  Log('Running WSL prerequisite helper: ' + PrereqPath + ' ' + Params);

  PrereqPage.Show;
  StartProgressTimer(StagePrereq);
  try
    if not Exec(PrereqPath, Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then begin
      Log('Failed to start WSL prerequisite helper. System error: ' + IntToStr(ResultCode));
      Result := -1;
      exit;
    end;
  finally
    StopProgressTimer();
    PrereqPage.Hide;
  end;

  Log('WSL prerequisite helper exit code: ' + IntToStr(ResultCode));
  Result := ResultCode;
end;

function GetModeText(Mode: Integer): String;
begin
  if Mode = ModeLauncherOnly then
    Result := 'Launcher only (WSL is not set up)'
  else if Mode = ModeFullManualWsl then
    Result := 'Full install (WSL already prepared, Windows features not changed)'
  else
    Result := 'Full install (launcher and DwemerDistro WSL server)';
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo, MemoTypeInfo,
  MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  Mode: Integer;
  FreeBytes: Int64;
  SpaceLine: String;
begin
  Mode := GetSetupMode();
  SpaceLine := 'Needs ' + IntToStr(GetRequiredGB(Mode)) + ' GB';
  if GetFreeBytes(FreeBytes) then
    SpaceLine := SpaceLine + ', ' + FormatGB(FreeBytes) + ' available';

  Result := 'Install folder:' + NewLine + Space + WizardDirValue + NewLine;
  if Mode <> ModeLauncherOnly then
    Result := Result + Space + 'WSL disk: ' + AddBackslash(WizardDirValue) + 'WSL\DwemerAI4Skyrim3' + NewLine;

  Result := Result + NewLine + 'Setup type:' + NewLine + Space + GetModeText(Mode) + NewLine;
  if Mode <> ModeLauncherOnly then
    Result := Result + Space + 'The WSL image file is deleted after a verified import. Tools and logs stay.' + NewLine;
  if Mode = ModeFull then
    Result := Result + Space + 'Windows may ask to restart once. If so, run this installer again.' + NewLine;

  Result := Result + NewLine + 'Disk space on ' + GetInstallDrive() + NewLine + Space + SpaceLine;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  ErrorCode: Integer;
begin
  Result := True;

  if (CurPageID = wpSelectDir) and not AdvancedCheckBox.Checked then
    Result := ConfirmEnoughSpace(ModeFull);

  if CurPageID = AdvancedPage.ID then
    Result := ConfirmEnoughSpace(GetSetupMode());

  { Reset on every Install click so a failed earlier attempt cannot block a different mode. }
  if CurPageID = wpReady then begin
    PrereqRan := False;
    PrereqExitCode := 0;
    if ShouldPrepareWsl() then begin
      PrereqExitCode := RunWslPrerequisiteHelper();
      PrereqRan := True;
    end;
  end;

  if (CurPageID = wpFinished) and not WslImportFailed then begin
    if CreateDesktopShortcutCheckBox.Checked then begin
      try
        CreateShellLink(
          ExpandConstant('{commondesktop}\DwemerDistro.lnk'),
          'Launch DwemerDistro',
          ExpandConstant('{app}\{#LauncherExeName}'),
          '',
          ExpandConstant('{app}'),
          ExpandConstant('{app}\{#LauncherExeName}'),
          0,
          SW_SHOWNORMAL
        );
      except
        Log('Desktop shortcut failed: ' + GetExceptionMessage);
        if not WizardSilent then
          MsgBox(
            'The desktop shortcut could not be created.' + #13#10 + #13#10 +
            'You can start DwemerDistro from the Start menu or from:' + #13#10 +
            ExpandConstant('{app}\{#LauncherExeName}'),
            mbError,
            MB_OK
          );
      end;
    end;

    { Started as the original user so WSL commands see the same registrations. }
    if StartLauncherCheckBox.Checked and not WizardSilent then begin
      if not ExecAsOriginalUser(ExpandConstant('{app}\{#LauncherExeName}'), '', ExpandConstant('{app}'),
        SW_SHOWNORMAL, ewNoWait, ErrorCode) then
        Log('Could not start DwemerDistro. System error: ' + IntToStr(ErrorCode));
    end;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  PreparingOpenLogButton.Visible := False;
  if not ShouldPrepareWsl() or not PrereqRan or (PrereqExitCode = 0) then
    exit;

  if PrereqExitCode = 10 then begin
    NeedsRestart := True;
    Result := 'Windows must restart to finish turning on WSL. DwemerDistro has not been installed yet.';
    exit;
  end;

  if PrereqExitCode = 21 then
    Result :=
      'This version of Windows cannot run WSL 2.' + #13#10 + #13#10 +
      'Install the latest Windows updates, then run this installer again.'
  else if PrereqExitCode = 22 then
    Result :=
      'Virtualization is turned off on this PC, so WSL cannot run.' + #13#10 + #13#10 +
      'Turn on Intel VT-x or AMD SVM in the BIOS/UEFI settings, then run this installer again.'
  else
    Result :=
      'The Windows features that WSL needs could not be turned on (code ' + IntToStr(PrereqExitCode) + ').' + #13#10 + #13#10 +
      'Click Open log for details, then run this installer again.';

  Result := Result + #13#10 + #13#10 + 'Log: ' + GetInstallLogPath();
  PreparingOpenLogButton.Left := WizardForm.PreparingLabel.Left;
  PreparingOpenLogButton.Top := WizardForm.PreparingPage.ClientHeight - PreparingOpenLogButton.Height - ScaleY(4);
  PreparingOpenLogButton.Visible := True;
end;

function GetSkipWslUpdateFlag(): String;
begin
  { The prerequisite helper already ran wsl --update when it succeeded. }
  if PrereqRan and (PrereqExitCode = 0) then
    Result := '1'
  else
    Result := '0';
end;

function RunWslInstallActions(): Boolean;
var
  ActionsPath: String;
  Params: String;
  ResultCode: Integer;
begin
  ActionsPath := ExpandConstant('{app}\Installer\DwemerDistroActions.bat');
  Params :=
    'install "' + ExpandConstant('{app}') + '" "DwemerAI4Skyrim3" "1" "1" "' +
    GetSkipWslUpdateFlag() + '"';

  Log('Running WSL install actions: ' + ActionsPath + ' ' + Params);
  DeleteFile(GetStagePath());

  { ExecAsOriginalUser keeps the imported distro registered to the original user. }
  StartProgressTimer(StageImport);
  try
    if not ExecAsOriginalUser(ActionsPath, Params, ExpandConstant('{app}'), SW_HIDE,
      ewWaitUntilTerminated, ResultCode) then begin
      WslImportStartFailed := True;
      WslImportExitCode := ResultCode;
      Log('Failed to start WSL install actions. System error: ' + IntToStr(ResultCode));
      Result := False;
      exit;
    end;
  finally
    StopProgressTimer();
    DeleteFile(GetStagePath());
  end;

  WslImportExitCode := ResultCode;
  Log('WSL install actions exit code: ' + IntToStr(ResultCode));
  Result := (ResultCode = 0);
end;

{ Runs after the files are installed, so the launcher stays in place for a rerun. }
procedure CurStepChanged(CurStep: TSetupStep);
var
  ImportSucceeded: Boolean;
begin
  if (CurStep <> ssPostInstall) or not ShouldInstallWsl() then
    exit;

  WizardForm.StatusLabel.Caption := 'Setting up the DwemerDistro WSL server...';
  WizardForm.FilenameLabel.Caption := '';
  WizardForm.ProgressGauge.Style := npbstMarquee;
  try
    try
      ImportSucceeded := RunWslInstallActions();
    except
      ImportSucceeded := False;
      WslImportStartFailed := True;
      WslImportExitCode := -1;
      Log('Unexpected error while running WSL install actions: ' + GetExceptionMessage);
    end;
  finally
    WizardForm.ProgressGauge.Style := npbstNormal;
  end;

  WslImportFailed := not ImportSucceeded;
end;

function GetWslImportFailureText(): String;
begin
  if WslImportStartFailed then
    Result := 'The WSL setup step could not be started.'
  else if WslImportExitCode = 3 then
    Result := 'The WSL image file is missing from the install folder.'
  else
    Result :=
      'WSL could not import it. Check free space on ' + GetInstallDrive() +
      ' and restart Windows if WSL was just turned on.';

  Result :=
    'The launcher was installed, but the DwemerDistro WSL server was not set up.' + #13#10 + #13#10 +
    Result + #13#10 + #13#10 +
    'Run this installer again to retry. Existing files and WSL data are kept.' + #13#10 + #13#10 +
    'Code ' + IntToStr(WslImportExitCode) + '. Log: ' + GetInstallLogPath();
end;

procedure LayoutFinishedPage();
var
  NextTop: Integer;
begin
  WizardForm.FinishedLabel.AutoSize := False;
  WizardForm.FinishedLabel.WordWrap := True;

  if WslImportFailed then
    WizardForm.FinishedHeadingLabel.Caption := 'DwemerDistro setup did not finish'
  else
    WizardForm.FinishedHeadingLabel.Caption := 'DwemerDistro is installed';
  WizardForm.FinishedLabel.Top :=
    WizardForm.FinishedLabel.Top + WizardForm.AdjustLabelHeight(WizardForm.FinishedHeadingLabel);

  if WslImportFailed then
    WizardForm.FinishedLabel.Caption := GetWslImportFailureText()
  else begin
    if ShouldInstallWsl() then
      WizardForm.FinishedLabel.Caption := 'The DwemerDistro launcher and WSL server are ready.'
    else
      WizardForm.FinishedLabel.Caption :=
        'The DwemerDistro launcher is installed. WSL was not set up. ' +
        'Run this installer again and choose Full install to add it.';
    WizardForm.FinishedLabel.Caption := WizardForm.FinishedLabel.Caption + #13#10 + #13#10 + 'Click Finish to exit.';
  end;
  WizardForm.AdjustLabelHeight(WizardForm.FinishedLabel);

  NextTop := WizardForm.FinishedLabel.Top + WizardForm.FinishedLabel.Height + ScaleY(16);
  FinishedOpenLogButton.Visible := WslImportFailed;
  StartLauncherCheckBox.Visible := not WslImportFailed;
  CreateDesktopShortcutCheckBox.Visible := not WslImportFailed;

  if WslImportFailed then begin
    FinishedOpenLogButton.Left := WizardForm.FinishedLabel.Left;
    FinishedOpenLogButton.Top := NextTop;
    StartLauncherCheckBox.Checked := False;
    CreateDesktopShortcutCheckBox.Checked := False;
    exit;
  end;

  StartLauncherCheckBox.Left := WizardForm.FinishedLabel.Left;
  StartLauncherCheckBox.Top := NextTop;
  StartLauncherCheckBox.Width := WizardForm.FinishedLabel.Width;
  StartLauncherCheckBox.Height := ScaleY(20);

  CreateDesktopShortcutCheckBox.Left := WizardForm.FinishedLabel.Left;
  CreateDesktopShortcutCheckBox.Top := NextTop + ScaleY(26);
  CreateDesktopShortcutCheckBox.Width := WizardForm.FinishedLabel.Width;
  CreateDesktopShortcutCheckBox.Height := ScaleY(20);
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = wpSelectDir) or (CurPageID = AdvancedPage.ID) then
    UpdateSpaceLabels();

  if CurPageID = wpFinished then
    LayoutFinishedPage();
end;

function GetCustomSetupExitCode(): Integer;
begin
  Result := 0;
  if WslImportFailed then begin
    Result := 1;
  end;
end;

{ All entry points use the same helper; initialization must never delete WSL data. }
function CheckUninstallOwnership(): Integer;
var
  HelperPath: String;
  ResultCode: Integer;
begin
  HelperPath := ExpandConstant('{app}\Uninstall.exe');
  if not Exec(HelperPath, '--check-distro', ExpandConstant('{app}'),
    SW_HIDE, ewWaitUntilTerminated, ResultCode) then begin
    Log('Could not run the WSL ownership guard. Uninstall stopped.');
    Result := 20;
    exit;
  end;
  Result := ResultCode;
end;

function InitializeUninstall(): Boolean;
var
  OwnershipCode: Integer;
begin
  OwnershipCode := CheckUninstallOwnership();
  Result := (OwnershipCode = 0) or ((OwnershipCode = 10) and not UninstallSilent);
  if not Result then begin
    Log('Uninstall stopped: ownership is unknown, or silent removal would leave owned distro data.');
    if not UninstallSilent then
      MsgBox('Uninstall stopped because WSL ownership could not be verified.' + #13#10 + #13#10 +
        'No distro was removed. Run Uninstall Distro.bat from the Windows account that installed it, then try again.',
        mbError, MB_OK);
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  ResultCode: Integer;
begin
  if CurUninstallStep <> usUninstall then
    exit;

  { This event runs after Inno's confirmation and app-close cancel points, before file removal. }
  if UninstallSilent then begin
    if CheckUninstallOwnership() <> 0 then
      RaiseException('WSL ownership changed. Uninstall stopped without removing distro data.');
    exit;
  end;

  if not Exec(ExpandConstant('{app}\Uninstall.exe'), '--remove-distro',
    ExpandConstant('{app}'), SW_SHOWNORMAL, ewWaitUntilTerminated, ResultCode) then
    RaiseException('The WSL ownership guard could not start. Uninstall stopped.');

  if ResultCode = 2 then
    Abort;
  if ResultCode <> 0 then
    RaiseException('WSL cleanup was not completed safely. Uninstall stopped; remaining files were kept.');
end;
