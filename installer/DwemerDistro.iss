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

[Messages]
DiskSpaceMBLabel=
DiskSpaceGBLabel=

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

[Run]
; The WSL install step runs from CurStepChanged(ssPostInstall) so its exit code is checked.
Filename: "{app}\Installer\DwemerDistroActions.bat"; Parameters: "hide-inno ""{app}\Installer"""; Flags: waituntilterminated runhidden

[UninstallDelete]
Type: files; Name: "{userdesktop}\DwemerDistro.lnk"
Type: files; Name: "{commondesktop}\DwemerDistro.lnk"
Type: files; Name: "{app}\Manual WSL Uninstall.txt"
Type: files; Name: "{app}\Uninstall Distro.bat"
Type: files; Name: "{app}\Update Launcher.bat"
Type: files; Name: "{app}\Logs\install.log"
Type: files; Name: "{app}\Logs\bootstrap.log"
Type: files; Name: "{app}\Logs\uninstall.log"
Type: files; Name: "{app}\Logs\windows-features.log"
Type: files; Name: "{app}\Logs\launcher-recovery-update.log"
Type: filesandordirs; Name: "{app}\LauncherBackup"

[Code]
var
  WslSetupPage: TWizardPage;
  PrepareWslCheckBox: TNewCheckBox;
  InstallWslCheckBox: TNewCheckBox;
  DeleteDistroFolderCheckBox: TNewCheckBox;
  CreateDesktopShortcutCheckBox: TNewCheckBox;
  WslLocationLabel: TNewStaticText;
  WslNotesLabel: TNewStaticText;
  WslImportFailed: Boolean;
  WslImportStartFailed: Boolean;
  WslImportExitCode: Integer;

procedure UpdateWslSetupControls();
begin
  if PrepareWslCheckBox <> nil then begin
    PrepareWslCheckBox.Enabled := InstallWslCheckBox.Checked;
  end;

  if DeleteDistroFolderCheckBox <> nil then begin
    DeleteDistroFolderCheckBox.Enabled := InstallWslCheckBox.Checked;
    if not InstallWslCheckBox.Checked then begin
      DeleteDistroFolderCheckBox.Checked := False;
    end;
  end;
end;

procedure InstallWslCheckBoxClick(Sender: TObject);
begin
  UpdateWslSetupControls();
end;

procedure InitializeWizard();
begin
  WslSetupPage :=
    CreateCustomPage(
      wpSelectDir,
      'DwemerDistro WSL Setup',
      'Choose how the initial WSL distro should be installed.'
    );

  PrepareWslCheckBox := TNewCheckBox.Create(WslSetupPage);
  PrepareWslCheckBox.Parent := WslSetupPage.Surface;
  PrepareWslCheckBox.Left := 0;
  PrepareWslCheckBox.Top := 0;
  PrepareWslCheckBox.Width := WslSetupPage.SurfaceWidth;
  PrepareWslCheckBox.Height := ScaleY(24);
  PrepareWslCheckBox.Caption := 'Prepare WSL automatically (recommended)';
  PrepareWslCheckBox.Checked := True;

  InstallWslCheckBox := TNewCheckBox.Create(WslSetupPage);
  InstallWslCheckBox.Parent := WslSetupPage.Surface;
  InstallWslCheckBox.Left := 0;
  InstallWslCheckBox.Top := ScaleY(30);
  InstallWslCheckBox.Width := WslSetupPage.SurfaceWidth;
  InstallWslCheckBox.Height := ScaleY(24);
  InstallWslCheckBox.Caption := 'Install WSL DwemerDistro';
  InstallWslCheckBox.Checked := True;
  InstallWslCheckBox.OnClick := @InstallWslCheckBoxClick;

  DeleteDistroFolderCheckBox := TNewCheckBox.Create(WslSetupPage);
  DeleteDistroFolderCheckBox.Parent := WslSetupPage.Surface;
  DeleteDistroFolderCheckBox.Left := 0;
  DeleteDistroFolderCheckBox.Top := ScaleY(60);
  DeleteDistroFolderCheckBox.Width := WslSetupPage.SurfaceWidth;
  DeleteDistroFolderCheckBox.Height := ScaleY(24);
  DeleteDistroFolderCheckBox.Caption := 'Cleanup unused distro files after install';
  DeleteDistroFolderCheckBox.Checked := False;

  WslLocationLabel := TNewStaticText.Create(WslSetupPage);
  WslLocationLabel.Parent := WslSetupPage.Surface;
  WslLocationLabel.Left := 0;
  WslLocationLabel.Top := ScaleY(96);
  WslLocationLabel.Width := WslSetupPage.SurfaceWidth;
  WslLocationLabel.Height := ScaleY(40);

  WslNotesLabel := TNewStaticText.Create(WslSetupPage);
  WslNotesLabel.Parent := WslSetupPage.Surface;
  WslNotesLabel.Left := 0;
  WslNotesLabel.Top := ScaleY(142);
  WslNotesLabel.Width := WslSetupPage.SurfaceWidth;
  WslNotesLabel.Height := ScaleY(130);
  WslNotesLabel.Caption :=
    'DwemerDistro can prepare Windows Subsystem for Linux automatically without PowerShell or Ubuntu.' + #13#10 + #13#10 +
    'Windows may need a restart before import can continue. If that happens, restart Windows and run this installer again.' + #13#10 + #13#10 +
    'After WSL is ready, this installer imports its own DwemerAI4Skyrim3 distro.' + #13#10 + #13#10 +
    'If DwemerAI4Skyrim3 is already registered for this Windows user, the import step will be skipped.';

  CreateDesktopShortcutCheckBox := TNewCheckBox.Create(WizardForm);
  CreateDesktopShortcutCheckBox.Parent := WizardForm.FinishedPage;
  CreateDesktopShortcutCheckBox.Left := WizardForm.FinishedLabel.Left;
  CreateDesktopShortcutCheckBox.Top := WizardForm.FinishedLabel.Top + WizardForm.FinishedLabel.Height + ScaleY(16);
  CreateDesktopShortcutCheckBox.Width := WizardForm.FinishedPage.ClientWidth - CreateDesktopShortcutCheckBox.Left;
  CreateDesktopShortcutCheckBox.Height := ScaleY(24);
  CreateDesktopShortcutCheckBox.Caption := 'Create a Desktop shortcut for all users';
  CreateDesktopShortcutCheckBox.Checked := True;
  CreateDesktopShortcutCheckBox.Visible := False;

  UpdateWslSetupControls();
end;

function GetWslImportFailureDetails(): String;
begin
  if WslImportStartFailed then begin
    Result := 'The WSL setup step could not be started (error code ' + IntToStr(WslImportExitCode) + ').';
  end else begin
    Result := 'The WSL setup step failed with exit code ' + IntToStr(WslImportExitCode) + '.';
  end;
  Result := Result + #13#10 + 'Log file: ' + ExpandConstant('{app}\Logs\install.log');
end;

{ A failed import must never be presented as a completed setup. }
procedure ApplyWslImportFailureToFinishedPage();
begin
  WizardForm.FinishedHeadingLabel.Caption := 'Setup finished with errors';
  WizardForm.FinishedLabel.Height :=
    WizardForm.FinishedPage.ClientHeight - WizardForm.FinishedLabel.Top;
  WizardForm.FinishedLabel.Caption :=
    'The DwemerDistro launcher was installed, but WSL setup for DwemerAI4Skyrim3 did not finish.' + #13#10 + #13#10 +
    GetWslImportFailureDetails() + #13#10 + #13#10 +
    'The launcher files were kept. No Desktop shortcut was created.' + #13#10 +
    'Check the log, then start the installed launcher to retry or run this installer again.';
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = WslSetupPage.ID then begin
    WslLocationLabel.Caption :=
      'WSL import location:' + #13#10 +
      ExpandConstant('{app}\WSL\DwemerAI4Skyrim3');
  end;

  if CreateDesktopShortcutCheckBox <> nil then begin
    CreateDesktopShortcutCheckBox.Visible := (CurPageID = wpFinished) and not WslImportFailed;
  end;

  if (CurPageID = wpFinished) and WslImportFailed then begin
    ApplyWslImportFailureToFinishedPage();
  end;
end;

procedure CreateDesktopShortcut();
begin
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
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = WslSetupPage.ID then begin
    if not InstallWslCheckBox.Checked then begin
      Result :=
        MsgBox(
          'This will install only the DwemerDistro launcher and uninstall support. It will not extract the Distro folder, enable WSL features, or import DwemerAI4Skyrim3.' + #13#10 + #13#10 +
          'Continue with launcher-only install?',
          mbConfirmation,
          MB_YESNO
        ) = IDYES;
    end else if (PrepareWslCheckBox <> nil) and not PrepareWslCheckBox.Checked then begin
      Result :=
        MsgBox(
          'Automatic WSL preparation is disabled. Continue only if WSL2 is already installed and ready on this PC.' + #13#10 + #13#10 +
          'Continue without automatic WSL preparation?',
          mbConfirmation,
          MB_YESNO
        ) = IDYES;
    end;
  end;

  if (CurPageID = wpFinished) and
     not WslImportFailed and
     (CreateDesktopShortcutCheckBox <> nil) and
     CreateDesktopShortcutCheckBox.Checked then begin
    try
      CreateDesktopShortcut();
    except
      MsgBox(
        'The desktop shortcut could not be created automatically.' + #13#10 + #13#10 +
        'You can launch DwemerDistro from:' + #13#10 +
        ExpandConstant('{app}\{#LauncherExeName}'),
        mbError,
        MB_OK
      );
    end;
  end;
end;

function ShouldInstallWsl(): Boolean;
begin
  Result := True;
  if InstallWslCheckBox <> nil then begin
    Result := InstallWslCheckBox.Checked;
  end;
end;

function ShouldPrepareWsl(): Boolean;
begin
  Result := ShouldInstallWsl();
  if Result and (PrepareWslCheckBox <> nil) then begin
    Result := PrepareWslCheckBox.Checked;
  end;
end;

function ShouldDeleteDistroFolderAfterImport(): Boolean;
begin
  Result := False;
  if DeleteDistroFolderCheckBox <> nil then begin
    Result := DeleteDistroFolderCheckBox.Checked;
  end;
end;

function GetCleanupDistroFlag(Param: String): String;
begin
  if ShouldInstallWsl() and ShouldDeleteDistroFolderAfterImport() then begin
    Result := '1';
  end else begin
    Result := '0';
  end;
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

  if not Exec(PrereqPath, Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then begin
    Log('Failed to start WSL prerequisite helper. System error: ' + IntToStr(ResultCode));
    Result := -1;
    exit;
  end;

  Log('WSL prerequisite helper exit code: ' + IntToStr(ResultCode));
  Result := ResultCode;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  PrereqExitCode: Integer;
begin
  Result := '';
  if not ShouldPrepareWsl() then begin
    exit;
  end;

  PrereqExitCode := RunWslPrerequisiteHelper();
  if PrereqExitCode = 0 then begin
    exit;
  end;

  if PrereqExitCode = 10 then begin
    NeedsRestart := True;
    Result :=
      'DwemerDistro prepared WSL, but Windows must restart before the DwemerAI4Skyrim3 distro can be imported.' + #13#10 + #13#10 +
      'Restart Windows, then run this installer again.';
    exit;
  end;

  if PrereqExitCode = 21 then begin
    Result :=
      'DwemerDistro requires a supported 64-bit Windows version with WSL2 support.' + #13#10 + #13#10 +
      'Install current Windows updates, then run this installer again.';
    exit;
  end;

  if PrereqExitCode = 22 then begin
    Result :=
      'DwemerDistro could not prepare WSL because virtualization appears to be unavailable or disabled.' + #13#10 + #13#10 +
      'Enable Intel VT-x or AMD-V/SVM in BIOS/UEFI, then run this installer again.';
    exit;
  end;

  Result :=
    'DwemerDistro could not prepare WSL automatically.' + #13#10 + #13#10 +
    'Check ' + ExpandConstant('{app}\Logs\install.log') + ' for details, then run this installer again.';
end;

function RunWslInstallActions(): Boolean;
var
  ActionsPath: String;
  Params: String;
  ShowCmd: Integer;
  ResultCode: Integer;
begin
  ActionsPath := ExpandConstant('{app}\Installer\DwemerDistroActions.bat');
  Params :=
    'install "' + ExpandConstant('{app}') + '" "DwemerAI4Skyrim3" "1" "' +
    GetCleanupDistroFlag('') + '"';

  if WizardSilent then begin
    ShowCmd := SW_HIDE;
  end else begin
    ShowCmd := SW_SHOWNORMAL;
  end;

  Log('Running WSL install actions: ' + ActionsPath + ' ' + Params);

  { ExecAsOriginalUser keeps the imported distro registered to the original user. }
  if not ExecAsOriginalUser(ActionsPath, Params, ExpandConstant('{app}'), ShowCmd,
    ewWaitUntilTerminated, ResultCode) then begin
    WslImportStartFailed := True;
    WslImportExitCode := ResultCode;
    Log('Failed to start WSL install actions. System error: ' + IntToStr(ResultCode));
    Result := False;
    exit;
  end;

  WslImportExitCode := ResultCode;
  Log('WSL install actions exit code: ' + IntToStr(ResultCode));
  Result := (ResultCode = 0);
end;

{ Runs after the files are installed, so the launcher stays in place for a retry. }
procedure CurStepChanged(CurStep: TSetupStep);
var
  ImportSucceeded: Boolean;
begin
  if CurStep <> ssPostInstall then begin
    exit;
  end;

  if not ShouldInstallWsl() then begin
    exit;
  end;

  WizardForm.StatusLabel.Caption := 'Configuring DwemerDistro WSL image...';
  WizardForm.FilenameLabel.Caption := '';

  try
    ImportSucceeded := RunWslInstallActions();
  except
    ImportSucceeded := False;
    WslImportStartFailed := True;
    WslImportExitCode := -1;
    Log('Unexpected error while running WSL install actions: ' + GetExceptionMessage);
  end;

  if ImportSucceeded then begin
    exit;
  end;

  WslImportFailed := True;

  if CreateDesktopShortcutCheckBox <> nil then begin
    CreateDesktopShortcutCheckBox.Checked := False;
    CreateDesktopShortcutCheckBox.Visible := False;
  end;

  ApplyWslImportFailureToFinishedPage();

  if WizardSilent then begin
    exit;
  end;

  MsgBox(
    'DwemerDistro could not finish WSL setup for DwemerAI4Skyrim3.' + #13#10 + #13#10 +
    GetWslImportFailureDetails() + #13#10 + #13#10 +
    'The launcher files were kept. Check the log, then retry from the installed launcher or run setup again:' + #13#10 +
    ExpandConstant('{app}\{#LauncherExeName}'),
    mbError,
    MB_OK
  );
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
