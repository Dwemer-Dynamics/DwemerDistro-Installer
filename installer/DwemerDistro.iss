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
Filename: "{app}\Installer\DwemerDistroActions.bat"; Parameters: "install ""{app}"" ""DwemerAI4Skyrim3"" ""{code:GetInstallWslFlag}"" ""{code:GetCleanupDistroFlag}"""; StatusMsg: "Configuring DwemerDistro WSL image..."; Flags: waituntilterminated runasoriginaluser; Check: ShouldInstallWsl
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
  CreateDesktopShortcutCheckBox.Caption := 'Create a Desktop shortcut for DwemerDistro';
  CreateDesktopShortcutCheckBox.Checked := True;
  CreateDesktopShortcutCheckBox.Visible := False;

  UpdateWslSetupControls();
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = WslSetupPage.ID then begin
    WslLocationLabel.Caption :=
      'WSL import location:' + #13#10 +
      ExpandConstant('{app}\WSL\DwemerAI4Skyrim3');
  end;

  if CreateDesktopShortcutCheckBox <> nil then begin
    CreateDesktopShortcutCheckBox.Visible := CurPageID = wpFinished;
  end;
end;

procedure CreateDesktopShortcut();
begin
  CreateShellLink(
    ExpandConstant('{userdesktop}\DwemerDistro.lnk'),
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

function GetInstallWslFlag(Param: String): String;
begin
  if ShouldInstallWsl() then begin
    Result := '1';
  end else begin
    Result := '0';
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

function IsWslDistroRegistered(const DistroName: String): Boolean;
var
  ResultCode: Integer;
  FindParams: String;
begin
  FindParams :=
    '/C "wsl.exe -l -q | findstr /I /X /C:"""' + DistroName + '""" >nul"';
  if not Exec(ExpandConstant('{sys}\cmd.exe'), FindParams, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then begin
    Log('Failed to query registered WSL distros. System error: ' + IntToStr(ResultCode));
    Result := False;
    exit;
  end;

  Result := ResultCode = 0;
end;

function RunWslCommand(const Params: String; const AcceptExitCode: Integer): Boolean;
var
  ResultCode: Integer;
begin
  Log('Running wsl.exe ' + Params);
  if not Exec(ExpandConstant('{sys}\wsl.exe'), Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then begin
    Log('Failed to start wsl.exe. System error: ' + IntToStr(ResultCode));
    Result := False;
    exit;
  end;

  Log('wsl.exe exit code: ' + IntToStr(ResultCode));
  Result := ResultCode = AcceptExitCode;
end;

function UnregisterInstalledWslDistro(): Boolean;
var
  DistroName: String;
  DistroPath: String;
  WslRoot: String;
begin
  DistroName := 'DwemerAI4Skyrim3';
  DistroPath := ExpandConstant('{app}\WSL\' + DistroName);
  WslRoot := ExpandConstant('{app}\WSL');

  if not DirExists(DistroPath) then begin
    Log('WSL distro path not found under install root. Skipping unregister.');
    Result := True;
    exit;
  end;

  Log('Running wsl --shutdown before unregister.');
  RunWslCommand('--shutdown', 0);

  Log('Terminating ' + DistroName + ' before unregister.');
  RunWslCommand('--terminate "' + DistroName + '"', 0);

  Log('Unregistering ' + DistroName + '.');
  if not RunWslCommand('--unregister "' + DistroName + '"', 0) then begin
    MsgBox(
      'The WSL distro "' + DistroName + '" could not be unregistered automatically.' + #13#10 + #13#10 +
      'The uninstall has been canceled so the distro is not left behind.' + #13#10 + #13#10 +
      'Try closing any running DwemerDistro sessions and run the uninstaller again.',
      mbCriticalError,
      MB_OK
    );
    Result := False;
    exit;
  end;

  if IsWslDistroRegistered(DistroName) then begin
    MsgBox(
      'The WSL distro "' + DistroName + '" is still registered after the uninstall attempt.' + #13#10 + #13#10 +
      'The uninstall has been canceled so the distro is not left behind.',
      mbCriticalError,
      MB_OK
    );
    Result := False;
    exit;
  end;

  Log(DistroName + ' was unregistered successfully.');

  if DirExists(DistroPath) then begin
    if DelTree(DistroPath, True, True, True) then begin
      Log('Deleted WSL distro folder: ' + DistroPath);
    end else begin
      Log('WARNING: Could not delete WSL distro folder: ' + DistroPath);
    end;
  end;

  if DirExists(WslRoot) then begin
    if RemoveDir(WslRoot) then begin
      Log('Deleted empty WSL root folder: ' + WslRoot);
    end;
  end;

  Result := True;
end;

function InitializeUninstall(): Boolean;
begin
  if UninstallSilent then begin
    Result := True;
    exit;
  end;

  Result :=
    MsgBox(
      'Uninstalling DwemerDistro will unregister the WSL distro "DwemerAI4Skyrim3".' + #13#10 + #13#10 +
      'This permanently deletes the Linux distro data under the DwemerDistro WSL install folder, including installed components and local server changes stored inside that distro.' + #13#10 + #13#10 +
      'Continue uninstall?',
      mbConfirmation,
      MB_YESNO
    ) = IDYES;

  if Result then begin
    Result := UnregisterInstalledWslDistro();
  end;
end;
