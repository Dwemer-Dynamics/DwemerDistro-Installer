param(
    [string]$InstallRoot,
    [string]$DownloadUrl = "https://github.com/Dwemer-Dynamics/DwemerDistro-Launcher/releases/latest/download/DwemerDistro-win-x64.zip",
    [string]$ReleaseZip
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($InstallRoot)) {
    $InstallRoot = Split-Path -Parent $PSScriptRoot
}

$InstallRoot = [System.IO.Path]::GetFullPath($InstallRoot)
$logRoot = Join-Path $InstallRoot "Logs"
$logPath = Join-Path $logRoot "launcher-recovery-update.log"

function Write-Log {
    param([string]$Message)

    if (-not (Test-Path -LiteralPath $logRoot)) {
        New-Item -ItemType Directory -Force -Path $logRoot | Out-Null
    }

    $line = "[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message
    Write-Host $Message
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Restart-Elevated {
    $arguments = @(
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        "`"$PSCommandPath`"",
        "-InstallRoot",
        "`"$InstallRoot`"",
        "-DownloadUrl",
        "`"$DownloadUrl`""
    )

    if (-not [string]::IsNullOrWhiteSpace($ReleaseZip)) {
        $arguments += @("-ReleaseZip", "`"$ReleaseZip`"")
    }

    Write-Host "Requesting administrator permission to update files in $InstallRoot..."
    $process = Start-Process -FilePath "powershell.exe" -ArgumentList $arguments -Verb RunAs -Wait -PassThru
    exit $process.ExitCode
}

if (-not (Test-IsAdministrator)) {
    Restart-Elevated
}

$tempRoot = $null
try {
    Write-Log "Starting launcher recovery update."
    Write-Log "Install root: $InstallRoot"

    if (-not (Test-Path -LiteralPath $InstallRoot)) {
        throw "Install root does not exist: $InstallRoot"
    }

    $launcherPath = Join-Path $InstallRoot "DwemerDistro.exe"
    $updaterPath = Join-Path $InstallRoot "DwemerDistroUpdater.exe"
    if (-not (Test-Path -LiteralPath $launcherPath)) {
        Write-Log "WARNING: Existing launcher was not found at $launcherPath. Continuing so the update can restore it."
    }

    $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("DwemerDistroLauncherUpdate-{0}" -f ([Guid]::NewGuid().ToString("N")))
    $extractRoot = Join-Path $tempRoot "extract"
    New-Item -ItemType Directory -Force -Path $extractRoot | Out-Null

    $zipPath = Join-Path $tempRoot "DwemerDistro-win-x64.zip"
    if (-not [string]::IsNullOrWhiteSpace($ReleaseZip)) {
        $releaseZipFull = [System.IO.Path]::GetFullPath($ReleaseZip)
        if (-not (Test-Path -LiteralPath $releaseZipFull)) {
            throw "Release zip not found: $releaseZipFull"
        }

        Write-Log "Using local launcher release zip: $releaseZipFull"
        Copy-Item -LiteralPath $releaseZipFull -Destination $zipPath -Force
    }
    else {
        Write-Log "Downloading latest launcher release from $DownloadUrl"
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest `
            -Uri $DownloadUrl `
            -OutFile $zipPath `
            -UseBasicParsing `
            -Headers @{ "User-Agent" = "DwemerDistro-RecoveryUpdater" }
    }

    Write-Log "Extracting launcher release."
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractRoot -Force

    $newLauncher = Get-ChildItem -LiteralPath $extractRoot -Recurse -File -Filter "DwemerDistro.exe" | Select-Object -First 1
    $newUpdater = Get-ChildItem -LiteralPath $extractRoot -Recurse -File -Filter "DwemerDistroUpdater.exe" | Select-Object -First 1
    if ($null -eq $newLauncher) {
        throw "Downloaded launcher release did not contain DwemerDistro.exe."
    }

    if ($null -eq $newUpdater) {
        throw "Downloaded launcher release did not contain DwemerDistroUpdater.exe."
    }

    Write-Log "Stopping any running launcher processes."
    Get-Process -Name "DwemerDistro", "DwemerDistroUpdater" -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    $backupRoot = Join-Path $InstallRoot "LauncherBackup"
    $backupDir = Join-Path $backupRoot (Get-Date -Format "yyyyMMdd-HHmmss")
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null

    foreach ($name in @("DwemerDistro.exe", "DwemerDistroUpdater.exe", "DwemerDistro.pdb")) {
        $existing = Join-Path $InstallRoot $name
        if (Test-Path -LiteralPath $existing) {
            Copy-Item -LiteralPath $existing -Destination (Join-Path $backupDir $name) -Force
        }
    }

    Write-Log "Backed up existing launcher files to $backupDir"
    Write-Log "Copying launcher release files into install root."

    $releaseRoot = $newLauncher.DirectoryName
    Copy-Item -Path (Join-Path $releaseRoot "*") -Destination $InstallRoot -Recurse -Force

    Get-ChildItem -LiteralPath $InstallRoot -File -Filter "DwemerDistro*.exe" -ErrorAction SilentlyContinue |
        Unblock-File -ErrorAction SilentlyContinue

    if (-not (Test-Path -LiteralPath $launcherPath)) {
        throw "Launcher update did not produce $launcherPath."
    }

    if (-not (Test-Path -LiteralPath $updaterPath)) {
        throw "Launcher update did not produce $updaterPath."
    }

    $versionInfo = (Get-Item -LiteralPath $launcherPath).VersionInfo
    Write-Log "Launcher update complete. Installed version: $($versionInfo.ProductVersion)"
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
}
finally {
    if (-not [string]::IsNullOrWhiteSpace($tempRoot) -and (Test-Path -LiteralPath $tempRoot)) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
