# DwemerDistro Installer

This folder contains the installer project for a single-file DwemerDistro setup exe.

The installer is for the initial install path:

- installs the launcher files
- optionally installs the combined `Distro` folder with the WSL tar and distro tools/resources
- uses a single installed batch script to enable/check WSL Windows features when run as administrator
- uses that same batch script to import the WSL distro as the original Windows user
- offers a final installer checkbox to create a desktop shortcut to the launcher

Launcher-only auto-updates should be handled by the launcher/updater system later, not by re-shipping the 3.7GB WSL tar.

## Default Layout

The installer defaults to:

```text
C:\DwemerDistro\
  DwemerDistro.exe
  Uninstall.exe
  Uninstall Distro.bat
  Installer\
    Uninstaller.exe
    unins000.exe
    unins000.dat
  Distro\
  WSL\DwemerAI4Skyrim3\
  Logs\
```

The WSL distro is imported into:

```powershell
C:\DwemerDistro\WSL\DwemerAI4Skyrim3
```

That avoids AppData and avoids putting the mutable WSL VHDX under `Program Files`.

## Installer Wizard

The installer includes a dedicated **DwemerDistro WSL Setup** page after the install folder selection.

It looks like:

```text
DwemerDistro WSL Setup

[x] Install WSL DwemerDistro
[ ] Cleanup unused distro files after install

WSL import location:
C:\DwemerDistro\WSL\DwemerAI4Skyrim3

The launcher is installed separately from the WSL distro.
Uncheck WSL import for a launcher-only install.
WSL Windows features must be enabled, Windows may need a restart before import succeeds.
Ensure these Windows features are enabled:
Virtual Machine Platform
Windows Hypervisor Platform
Windows Subsystem for Linux
If DwemerAI4Skyrim3 is already registered for this Windows user, the import step will be skipped.
```

If the user unchecks WSL import, the installer warns and then installs only the launcher, the single installer batch script, and uninstall support. It does not extract the `Distro` folder, enable/check WSL Windows features, or import `DwemerAI4Skyrim3`.

The install root also includes:

- `C:\DwemerDistro\Manual WSL Uninstall.txt`
- `C:\DwemerDistro\Uninstall Distro.bat`

`Uninstall Distro.bat` is the fallback manual WSL removal entrypoint if `Uninstall.exe` cannot unregister `DwemerAI4Skyrim3` automatically.

If the user checks the delete option, `C:\DwemerDistro\Distro` is removed after a successful WSL import. That folder contains both the initial WSL tar and the old resources/tools content.

Installer and uninstall steps write to `C:\DwemerDistro\Logs\install.log`.

The final installer page includes a checked-by-default option to create a desktop shortcut for `DwemerDistro.exe`.
That shortcut is created on the installing user's desktop.

The installed runtime automation now uses a single batch file:

- `C:\DwemerDistro\Installer\DwemerDistroActions.bat`

That one script handles WSL install, cleanup, desktop shortcut creation, hiding Inno internal uninstall files, and WSL unregister on uninstall.

## Build

Install Inno Setup 6, then run:

```powershell
.\DwemerDistro-Installer\scripts\Build-Installer.ps1 -LauncherSource Python
```

The script stages:

- `DwemerDistro-Launcher\dist\DwemerDistro.exe`
- `DwemerDistro-Installer\src\UninstallLauncher\UninstallLauncher.cs` as `Uninstall.exe`
- `DwemerAI4Skyrim3\DwemerAI4Skyrim3.tar` into the staged `Distro` folder
- selected resources from `DwemerAI4Skyrim3` into the same staged `Distro` folder
- `DwemerDistro-Installer\scripts\DwemerDistroActions.bat`

The launcher is installed directly into the install root as `C:\DwemerDistro\DwemerDistro.exe`. The user-facing uninstaller is installed beside it as `C:\DwemerDistro\Uninstall.exe` and also as `C:\DwemerDistro\Installer\Uninstaller.exe`; Inno Setup's generated `unins*.exe` and `unins*.dat` files stay under `C:\DwemerDistro\Installer` so Windows Apps/Programs uninstall entries continue to work normally. Those internal `unins*` files are hidden after install so `Uninstaller.exe` is the visible entry point.

Output goes to:

```text
DwemerDistro-Installer\dist\
```

The current 3.7GB tar payload should still attempt a single setup exe. The build script automatically enables Inno Setup disk spanning only if the tar payload is larger than `4,200,000,000` bytes, matching Inno Setup's documented requirement for very large compressed installs. If disk spanning is enabled, output will be a setup exe plus `setup-*.bin` files that must be kept together.

## WPF Launcher Build Option

Once the WPF launcher reaches parity, build the setup with:

```powershell
.\DwemerDistro-Installer\scripts\Build-Installer.ps1 -LauncherSource Wpf
```

That publishes the WPF launcher self-contained into the staged `Launcher` folder before compiling the installer. The compiled setup still installs the launcher into the base install folder.

For launcher releases that are built with GitHub Actions-injected values, such as managed service tokens, download the release zip and build from that artifact instead of republishing locally:

```powershell
.\DwemerDistro-Installer\scripts\Build-Installer.ps1 -LauncherSource Wpf -LauncherReleaseZip .\DwemerDistro-win-x64.zip
```

## Notes

- If Windows features are enabled during install, Windows may need a restart before WSL import succeeds.
- The bootstrap skips WSL import if `DwemerAI4Skyrim3` is already registered.
- Uninstall shows a warning, then runs `wsl --unregister DwemerAI4Skyrim3`. This deletes the WSL distro data.
- If a standard user installed the distro via an elevated admin account mismatch, WSL may only see the distro from the original installing Windows account. The install log will note that case and show the manual command.
