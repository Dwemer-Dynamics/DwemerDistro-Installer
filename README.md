<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/dwemerdistro-title-dark.png">
    <img src="assets/readme/dwemerdistro-title-light.png" alt="DWEMERDISTRO" height="96">
  </picture>
</p>

<p align="center"><b>The home for Dwemer Dynamics AI mods.</b><br>Windows installer</p>

<p align="center">
  <a href="https://github.com/Dwemer-Dynamics/DwemerDistro-Installer/releases/latest"><img src="https://img.shields.io/github/v/release/Dwemer-Dynamics/DwemerDistro-Installer?style=for-the-badge&label=Latest%20release&color=d98f40" alt="Latest release"></a>
  <a href="https://dwemerdynamics.com/dwemerdistro/"><img src="https://img.shields.io/badge/Install%20guide-dwemerdynamics.com-555?style=for-the-badge" alt="Install guide"></a>
  <a href="https://discord.gg/NDn9qud2ug"><img src="https://img.shields.io/badge/Discord-Join-5865F2?style=for-the-badge&logo=discord&logoColor=white" alt="Discord"></a>
  <a href="https://www.patreon.com/DwemerDynamics"><img src="https://img.shields.io/badge/Patreon-Support-F96854?style=for-the-badge&logo=patreon&logoColor=white" alt="Patreon"></a>
</p>

<p align="center">
  <a href="https://github.com/Dwemer-Dynamics/DwemerDistro-Installer/releases/latest/download/DwemerDistroInstaller.exe"><img src="assets/readme/download-dwemerdistro.png" alt="Download DwemerDistro" width="440"></a>
</p>

## What is DwemerDistro?

DwemerDistro runs the servers for Dwemer Dynamics AI mods on your PC. Install it once, then use the launcher to set up, run and update the mods you play.

- **One install for every mod.** CHIM, STOBE, DIALECTIC, REIGN and LORKHAN run side by side.
- **A launcher that does the work.** Quickstart, updates, repair and rollback, all from one Windows app.
- **Voices and AI your way.** Local voice, speech and language-model components, or an online AI service.
- **Kept to itself.** It runs in WSL as its own system, separate from Ubuntu or any other WSL setup you have.
- **No special graphics card needed.** Quickstart picks a setup that suits your PC.

## Get started

You need 64-bit Windows with WSL2 support, hardware virtualization turned on, administrator rights and a local drive.

1. **Download [DwemerDistroInstaller.exe](https://github.com/Dwemer-Dynamics/DwemerDistro-Installer/releases/latest/download/DwemerDistroInstaller.exe)** from the [latest release](https://github.com/Dwemer-Dynamics/DwemerDistro-Installer/releases/latest).
2. **Run the installer** and allow the administrator prompt. Keep `C:\DwemerDistro` and leave the WSL setup options ticked. If Windows asks to restart, restart and run it again.
3. **Open DwemerDistro** from the desktop shortcut. **Quickstart** walks you through setup: accept the recommended setup, update the distro and tick the mods you play.
4. **Install the recommended voices**, then click **Start Server**.
5. **Set up your game.** Follow your mod's guide below.

| Mod | Game | Guide |
|---|---|---|
| [CHIM (Legacy)](https://github.com/Dwemer-Dynamics/CHIM-Legacy) | Skyrim Special Edition and Skyrim VR | [Install CHIM](https://dwemerdynamics.com/chim/installation/) |
| [STOBE](https://github.com/Dwemer-Dynamics/STOBE) | Kenshi | [Install STOBE](https://dwemerdynamics.com/stobe/installation/) |
| [DIALECTIC](https://github.com/Dwemer-Dynamics/Dialectic) | Fallout: New Vegas and Tale of Two Wastelands | [Install DIALECTIC](https://dwemerdynamics.com/dialectic/installation/) |
| [REIGN](https://github.com/Dwemer-Dynamics/Reign) | Mount &amp; Blade II: Bannerlord | [Start REIGN](https://dwemerdynamics.com/reign/getting-started/) |
| [LORKHAN](https://github.com/Dwemer-Dynamics/LORKHAN) (beta) | Morrowind on OpenMW | [Install LORKHAN](https://dwemerdynamics.com/lorkhan/installation/) |
| [KAGRENAC](https://github.com/Dwemer-Dynamics/KAGRENAC) | Build your own AI mod | [Start building](https://dwemerdynamics.com/custom-mods/) |

## Help

- [DwemerDistro guide](https://dwemerdynamics.com/dwemerdistro/), including [what to do if the installer stops](https://dwemerdynamics.com/dwemerdistro/#Install)
- Setup problems? Bring `C:\DwemerDistro\Logs\install.log` to [Discord](https://discord.gg/NDn9qud2ug).

<details>
<summary><b>For developers</b></summary>

Fresh payloads require a PostgreSQL 17 base image with one automatic cluster (`main` or
`dwemer`) and no retained migration donor. Prepare the base separately; the payload builder
does not migrate a user's database. Preparation verifies server and client major 17,
pgvector for 17, and the compatible shared-key manifest. Installer builds reject older
payload evidence. The PostgreSQL 17 shared-key bundle must be available before preparing
a release image; see DwemerDistro-Core's API_KEYS.md for its reproducible bundle procedure.

This folder contains the installer project for a single-file DwemerDistro setup exe.

The installer is for the initial install path:

- installs the launcher files
- optionally installs the combined `Distro` folder with the WSL tar and distro tools/resources
- prepares WSL automatically with an elevated helper using `wsl --install --no-distribution`
- imports the WSL distro as the original Windows user
- offers a final installer checkbox to create an all-users desktop shortcut to the launcher

Launcher-only auto-updates should be handled by the launcher/updater system later, not by re-shipping the WSL tar.

Fresh WSL payloads contain the shared distro runtime but no game servers or application databases. Quickstart lets the user choose CHIM, LORKHAN, Dialectic, Stobe, and Reign independently, and the launcher can install, repair, update, uninstall, or reinstall each server later.

### Default Layout

The installer defaults to:

```text
C:\DwemerDistro\
  DwemerDistro.exe
  DwemerDistroUpdater.exe
  Uninstall.exe
  Uninstall Distro.bat
  Update Launcher.bat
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

The install folder must be on a local drive. UNC paths and mapped network drives are rejected on the folder page, because the WSL ownership guard only recognizes local, absolute, non-redirected paths.

### Installer Wizard

The installer includes a dedicated **DwemerDistro WSL Setup** page after the install folder selection.

It looks like:

```text
DwemerDistro WSL Setup

[x] Prepare WSL automatically (recommended)
[x] Install WSL DwemerDistro
[ ] Cleanup unused distro files after install

WSL import location:
C:\DwemerDistro\WSL\DwemerAI4Skyrim3

DwemerDistro can prepare Windows Subsystem for Linux automatically without PowerShell or Ubuntu.
Windows may need a restart before import can continue. If that happens, restart Windows and run this installer again.
After WSL is ready, this installer imports its own DwemerAI4Skyrim3 distro.
If DwemerAI4Skyrim3 is already registered for this Windows user, the import step will be skipped.
```

If the user unchecks WSL import, the installer warns and then installs only the launcher, the single installer batch script, and uninstall support. It does not extract the `Distro` folder, enable/check WSL Windows features, or import `DwemerAI4Skyrim3`.

If the user leaves automatic WSL preparation checked, the installer runs the elevated prerequisite helper before extracting the large distro payload. If Windows enables new WSL components and requires a reboot, setup stops with a restart message so the user can reboot and rerun the same installer. If virtualization is unavailable or disabled, setup stops with a specific BIOS/UEFI virtualization message.

The install root also includes:

- `C:\DwemerDistro\Manual WSL Uninstall.txt`
- `C:\DwemerDistro\Uninstall Distro.bat`
- `C:\DwemerDistro\Update Launcher.bat`

`Uninstall Distro.bat` is the WSL-only removal entrypoint. It uses the same ownership guard as `Uninstall.exe`; a missing helper does not fall back to name-only deletion.

The legacy `Distro\Tools\Uninstall Distro.bat` entrypoint is replaced at build time with a wrapper for the same guarded helper. The old `Compact Distro.bat` now directs users to **Settings > Reclaim Distro Disk Space** instead of unregistering and reimporting a distro. Installer builds reject any remaining direct unregister command in copied resource scripts.

`Update Launcher.bat` is the recovery update entrypoint if a broken launcher release prevents the normal in-app **Update Launcher** button from opening. It downloads the latest `DwemerDistro-win-x64.zip` release, backs up the current launcher files under `C:\DwemerDistro\LauncherBackup`, and replaces `DwemerDistro.exe` and `DwemerDistroUpdater.exe`.

If the user checks the delete option, `C:\DwemerDistro\Distro` is removed after a successful WSL import. That folder contains both the initial WSL tar and the old resources/tools content.

Installer and uninstall steps write to `C:\DwemerDistro\Logs\install.log`.

The final installer page includes a checked-by-default option to create a desktop shortcut for `DwemerDistro.exe`.
That shortcut is created on the all-users (common) desktop, so it is visible to every Windows account on the PC and not only to the administrator who ran setup. Uninstall removes the all-users shortcut. Per-user shortcuts left by older installs may need to be removed by the account that created them.

The installed runtime automation uses:

- `C:\DwemerDistro\Installer\DwemerDistroPrereq.exe`
- `C:\DwemerDistro\Installer\DwemerDistroActions.bat`
- `C:\DwemerDistro\Installer\UpdateLauncher.ps1`

The prerequisite helper handles WSL preparation and compatibility/restart reporting. The batch script handles WSL import, cleanup, desktop shortcut creation, hiding Inno internal uninstall files, and WSL unregister on uninstall. The launcher recovery script updates the launcher without starting the launcher UI.

Registration detection uses the prerequisite helper's UTF-16-aware WSL reader, not batch text parsing. A failed registration check stops import and cleanup. The batch import step skips existing registrations before running its update/import actions, and a fresh import is checked again before reporting success. Failed import or cleanup leaves a clear incomplete-setup message and a nonzero silent-setup exit code; installed launcher files remain available for recovery.

### Build

Install Inno Setup 6, then run:

```powershell
.\scripts\Prepare-EmptyDistroPayload.ps1 `
  -SourceTarPath C:\path\to\DwemerAI4Skyrim3.tar `
  -DistroCorePath C:\path\to\dwemerdistro `
  -DashboardCommit <verified-40-character-Dashboard-main-commit> `
  -OutputTarPath .\dist\DwemerDistro-empty.tar `
  -BuildRoot D:\build

.\scripts\Build-Installer.ps1 `
  -DistroTarPath .\dist\DwemerDistro-empty.tar `
  -DistroResourcePath C:\path\to\DwemerAI4Skyrim3
```

The payload preparation script imports the source tar into an isolated temporary WSL distribution, updates the distro core, installs the specified Dwemer-Dashboard commit, and purges all three game servers and their databases through `ddistro_server`. Dashboard and the shared Apache/PHP/PostgreSQL runtime remain installed. It validates the exported tar and writes a SHA-256 manifest beside it, including the Dashboard commit. The release installer rejects a missing manifest, a hash mismatch, a missing Dashboard, any included game server/database, or a payload built from a dirty distro-core worktree.

Payload preparation also removes inherited per-user Git configuration and strips authentication settings from retained repository configuration so fresh installs do not receive the image builder's identity or credentials. Installer builds reject payloads containing a user `.gitconfig`, a system or repository credential helper, or an HTTP authorization header.

The temporary staging distro disk needs tens of GB. It defaults to `%TEMP%\DwemerDistro-BaseBuild`; `-BuildRoot` places it under `<BuildRoot>\DwemerDistro-BaseBuild` instead. The root must be an existing folder on a fixed local drive, and redirected (junction or symbolic link) staging folders are refused. Only the uniquely named `DwemerDistro-BaseBuild-*` distribution created by the script is registered, and only its own folder is removed.

Payload preparation applies the shared PHP security update for CVE-2026-109618/CVE-2026-109619 through the Core updater's `ensure_php_security`. The base image's Debian release selects the PHP branch, as in Core: PHP 8.2 at `8.2.35-1~deb12u1` or later on Debian 12, PHP 8.4 at `8.4.27-1~deb13u1` or later on Debian 13. It then checks the PHP CLI and the enabled Apache PHP module independently of that helper (package state, `php` target, and the version compiled into each binary) and records the branch, package versions, runtime versions, and binary SHA-256 values under `php_security` in the manifest. Fresh payloads also start from the distro's default LM Studio catalog and, on PHP 8.2, its default Apache `php.ini`; PHP 8.4 keeps Debian's `php.ini`, as Core's updater does. Existing installs keep their own copies. `Build-Installer.ps1` rejects a payload without current evidence and re-verifies the tar itself: the payload must be the Debian release of its recorded branch, every installed official PHP package of that branch in its dpkg database must be at one fixed version that matches the evidence, no other PHP branch may be installed, the CLI and Apache module files must match their package checksums and the recorded hashes, and their embedded PHP versions must be at least the fixed release of that branch. Payloads recorded before this change carry no branch and are checked as PHP 8.2.

The preparation step runs the existing portable-pgvector repair before export, verifies its generic x86-64 compiler target, and tests extension loading and a vector-distance query in a rolled-back PostgreSQL transaction. The manifest records the extension hash and validation results. Installer builds reject payloads without this proof, including the known CPU-specific binary, so users do not need to compile its replacement during their first mod installation.

`-DistroResourcePath` is optional in the normal monorepo layout. Set it explicitly for isolated worktrees so installer icons, helper tools, and manual launch/update files come from the intended `DwemerAI4Skyrim3` resource folder.

The script stages:

- `DwemerDistro-Launcher\src\DwemerDistro.Launcher.Wpf` as `DwemerDistro.exe`
- `DwemerDistro-Launcher\src\DwemerDistro.Updater` as `DwemerDistroUpdater.exe`
- `DwemerDistro-Installer\src\UninstallLauncher\UninstallLauncher.cs` as `Uninstall.exe`
- `DwemerDistro-Installer\src\PrereqHelper\DwemerDistroPrereq.cs` as `DwemerDistroPrereq.exe`
- `DwemerDistro-Installer\scripts\UpdateLauncher.ps1`
- the validated empty-server WSL tar selected by `-DistroTarPath` into the staged `Distro` folder
- selected resources from `DwemerAI4Skyrim3` into the same staged `Distro` folder
- `DwemerDistro-Installer\scripts\DwemerDistroActions.bat`

The launcher is installed directly into the install root as `C:\DwemerDistro\DwemerDistro.exe`, with `C:\DwemerDistro\DwemerDistroUpdater.exe` beside it for launcher self-updates. The user-facing uninstaller is installed beside them as `C:\DwemerDistro\Uninstall.exe` and also as `C:\DwemerDistro\Installer\Uninstaller.exe`; Inno Setup's generated `unins*.exe` and `unins*.dat` files stay under `C:\DwemerDistro\Installer` so Windows Apps/Programs uninstall entries continue to work normally. Those internal `unins*` files are hidden after install so `Uninstaller.exe` is the visible entry point.

Output goes to:

```text
DwemerDistro-Installer\dist\
```

The build script automatically enables Inno Setup disk spanning only if the tar payload is larger than `4,200,000,000` bytes, matching Inno Setup's documented requirement for very large compressed installs. If disk spanning is enabled, output will be a setup exe plus `setup-*.bin` files that must be kept together.

### Python Fallback Build Option

If you explicitly need the old launcher for comparison, build the setup with:

```powershell
.\DwemerDistro-Installer\scripts\Build-Installer.ps1 -LauncherSource Python
```

Otherwise, the default build path publishes the WPF launcher and updater self-contained into the staged `Launcher` folder before compiling the installer.

For launcher releases that are built with GitHub Actions-injected values, such as managed service tokens, download the release zip and build from that artifact instead of republishing locally:

```powershell
.\DwemerDistro-Installer\scripts\Build-Installer.ps1 -LauncherSource Wpf -LauncherReleaseZip .\DwemerDistro-win-x64.zip
```

### Code Signing

Signing is optional and off by default. Pass `-SignToolPath` with the arguments that pick your certificate and timestamp server. The build then signs every staged `.exe` and `.dll` that is not already signed, has Inno Setup sign the setup program and its uninstaller, and stops if any result lacks a valid signature.

```powershell
# Certificate in the Windows certificate store (for example a hardware token):
.\DwemerDistro-Installer\scripts\Build-Installer.ps1 -LauncherReleaseZip .\DwemerDistro-win-x64.zip `
  -SignToolPath "C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64\signtool.exe" `
  -SignToolArguments '/fd','SHA256','/tr','http://timestamp.digicert.com','/td','SHA256','/a'
```

Cloud signing services work the same way: pass their `/dlib` and `/dmdf` arguments in `-SignToolArguments`. Never commit certificates, passwords or service credentials to this repository.

### Recovery Launcher Update

`Update Launcher.bat` runs `UpdateLauncher.ps1`, which reads the latest DwemerDistro-Launcher release from the GitHub API, downloads `DwemerDistro-win-x64.zip` only from that repository's release downloads, and installs it only if the file matches the SHA-256 digest GitHub publishes for the asset. A local zip given with `-ReleaseZip` is checked against `-ExpectedSha256` when you pass one.

### Notes

- If Windows features are enabled during install, setup stops before payload extraction and asks the user to restart Windows before rerunning the installer.
- The bootstrap skips WSL import if `DwemerAI4Skyrim3` is already registered.
- Uninstall checks the current Windows user's registration and its exact storage path under this installation. A distro stored elsewhere is kept; ambiguous ownership, redirected paths, and local data without a matching registration stop removal.
- WSL deletion happens only after Inno's confirmation and a separate data-deletion warning (default: No). Canceling either keeps the distro. Only the verified distro is terminated; other WSL sessions are not shut down.
- Silent uninstall is allowed only when there is no owned distro to remove and ownership is unambiguous. For an owned distro, run an interactive uninstall or the guarded WSL-only removal first. This prevents silent removal from orphaning its data and cleanup tools.
- WSL removes its registered disk. The helper deletes only empty storage directories, never unrecognized leftover files. Run it from the Windows account that installed the distro; elevation as a different account does not authorize deletion.
- Ownership decisions are retained in `%LOCALAPPDATA%\DwemerDistro\uninstall.log`, outside the application folder.
- If a standard user installed the distro via an elevated admin account mismatch, WSL may only see the distro from the original installing Windows account. The install log will note that case and show the manual command.

</details>

## License

See [LICENSE](LICENSE).

<p align="center"><a href="https://dwemerdynamics.com"><sub>A Dwemer Dynamics project</sub></a></p>
