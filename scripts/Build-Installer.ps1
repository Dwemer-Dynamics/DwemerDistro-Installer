param(
    [ValidateSet("Python", "Wpf")]
    [string]$LauncherSource = "Wpf",

    [string]$Version = "1.0",
    [string]$LauncherReleaseZip,
    [switch]$SkipWpfPublish
)

$ErrorActionPreference = "Stop"

$installerRoot = Split-Path $PSScriptRoot -Parent
$repoRoot = Split-Path $installerRoot -Parent
$stagingRoot = Join-Path $installerRoot "staging"
$distRoot = Join-Path $installerRoot "dist"
$issPath = Join-Path $installerRoot "installer\DwemerDistro.iss"
$maxSingleInnoSetupBytes = 4200000000

function Resolve-Iscc {
    $cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }

    $candidates = @(
        "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
        "C:\Program Files\Inno Setup 6\ISCC.exe",
        (Join-Path $env:LOCALAPPDATA "Programs\Inno Setup 6\ISCC.exe")
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }

    return $null
}

function Resolve-CSharpCompiler {
    $candidates = @(
        (Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"),
        (Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }

    $cmd = Get-Command csc.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }

    return $null
}

function Reset-Staging {
    $installerFull = [System.IO.Path]::GetFullPath($installerRoot)
    $stagingFull = [System.IO.Path]::GetFullPath($stagingRoot)

    if (-not $stagingFull.StartsWith($installerFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to clear staging outside installer root: $stagingFull"
    }

    if (Test-Path -LiteralPath $stagingFull) {
        Remove-Item -LiteralPath $stagingFull -Recurse -Force
    }

    New-Item -ItemType Directory -Force -Path `
        (Join-Path $stagingFull "Launcher"), `
        (Join-Path $stagingFull "Distro"), `
        (Join-Path $stagingFull "Support") | Out-Null
}

function Copy-Resources {
    $sourceRoot = Join-Path $repoRoot "DwemerAI4Skyrim3"
    $resourceRoot = Join-Path $stagingRoot "Distro"

    foreach ($name in @("README.txt", "Manual Start Server.bat", "Manual Update Server.bat")) {
        $source = Join-Path $sourceRoot $name
        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination $resourceRoot -Force
        }
    }

    foreach ($name in @("Tools", "Misc")) {
        $source = Join-Path $sourceRoot $name
        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination $resourceRoot -Recurse -Force
        }
    }
}

function Copy-Launcher {
    if ($LauncherSource -eq "Python") {
        $source = Join-Path $repoRoot "DwemerDistro-Launcher\dist\DwemerDistro.exe"
        if (-not (Test-Path -LiteralPath $source)) {
            throw "Python launcher exe not found: $source"
        }
        Copy-Item -LiteralPath $source -Destination (Join-Path $stagingRoot "Launcher\DwemerDistro.exe") -Force
        return "DwemerDistro.exe"
    }

    $launcherProject = Join-Path $repoRoot "DwemerDistro-Launcher\src\DwemerDistro.Launcher.Wpf\DwemerDistro.Launcher.Wpf.csproj"
    $updaterProject = Join-Path $repoRoot "DwemerDistro-Launcher\src\DwemerDistro.Updater\DwemerDistro.Updater.csproj"
    $publishDir = Join-Path $stagingRoot "Launcher"
    $updaterPublishDir = Join-Path $stagingRoot "Support\LauncherUpdater"
    if (-not [string]::IsNullOrWhiteSpace($LauncherReleaseZip)) {
        $releaseZipFull = [System.IO.Path]::GetFullPath($LauncherReleaseZip)
        if (-not (Test-Path -LiteralPath $releaseZipFull)) {
            throw "Launcher release zip not found: $releaseZipFull"
        }

        Expand-Archive -LiteralPath $releaseZipFull -DestinationPath $publishDir -Force
    }
    elseif (-not $SkipWpfPublish) {
        dotnet publish $launcherProject -c Release -r win-x64 --self-contained true `
            /p:PublishSingleFile=true `
            /p:IncludeNativeLibrariesForSelfExtract=true `
            -o $publishDir | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw "WPF launcher publish failed."
        }

        dotnet publish $updaterProject -c Release -r win-x64 --self-contained true `
            /p:PublishSingleFile=true `
            /p:IncludeNativeLibrariesForSelfExtract=true `
            -o $updaterPublishDir | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw "WPF updater publish failed."
        }

        Copy-Item -LiteralPath (Join-Path $updaterPublishDir "DwemerDistroUpdater.exe") `
            -Destination (Join-Path $publishDir "DwemerDistroUpdater.exe") -Force
    }

    $wpfExe = Join-Path $publishDir "DwemerDistro.exe"
    if (-not (Test-Path -LiteralPath $wpfExe)) {
        throw "WPF launcher exe not found after publish: $wpfExe"
    }

    $updaterExe = Join-Path $publishDir "DwemerDistroUpdater.exe"
    if (-not (Test-Path -LiteralPath $updaterExe)) {
        throw "WPF updater exe not found after publish: $updaterExe"
    }

    return "DwemerDistro.exe"
}

function Build-UninstallWrapper {
    $source = Join-Path $installerRoot "src\UninstallLauncher\UninstallLauncher.cs"
    $output = Join-Path $stagingRoot "Support\Uninstall.exe"
    if (-not (Test-Path -LiteralPath $source)) {
        throw "Uninstall wrapper source not found: $source"
    }

    $compiler = Resolve-CSharpCompiler
    if (-not $compiler) {
        throw "C# compiler not found. Expected .NET Framework csc.exe to build the Uninstall.exe wrapper."
    }

    $arguments = @(
        "/nologo",
        "/target:winexe",
        "/optimize+",
        "/platform:anycpu",
        "/reference:System.dll",
        "/reference:System.Core.dll",
        "/reference:System.Windows.Forms.dll",
        "/out:$output"
    )

    $icon = Join-Path $stagingRoot "Distro\Misc\ddistro.ico"
    if (Test-Path -LiteralPath $icon) {
        $arguments += "/win32icon:$icon"
    }

    $arguments += $source
    & $compiler @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Uninstall wrapper build failed."
    }
}

function Build-PrereqHelper {
    $source = Join-Path $installerRoot "src\PrereqHelper\DwemerDistroPrereq.cs"
    $output = Join-Path $stagingRoot "Support\DwemerDistroPrereq.exe"
    if (-not (Test-Path -LiteralPath $source)) {
        throw "Prerequisite helper source not found: $source"
    }

    $compiler = Resolve-CSharpCompiler
    if (-not $compiler) {
        throw "C# compiler not found. Expected .NET Framework csc.exe to build the DwemerDistroPrereq.exe helper."
    }

    $arguments = @(
        "/nologo",
        "/target:exe",
        "/optimize+",
        "/platform:anycpu",
        "/reference:System.dll",
        "/reference:System.Core.dll",
        "/out:$output"
    )

    $icon = Join-Path $stagingRoot "Distro\Misc\ddistro.ico"
    if (Test-Path -LiteralPath $icon) {
        $arguments += "/win32icon:$icon"
    }

    $arguments += $source
    & $compiler @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Prerequisite helper build failed."
    }
}

$tarSource = Join-Path $repoRoot "DwemerAI4Skyrim3\DwemerAI4Skyrim3.tar"
if (-not (Test-Path -LiteralPath $tarSource)) {
    throw "WSL tar payload not found: $tarSource"
}

$iscc = Resolve-Iscc
if (-not $iscc) {
    Write-Host "Inno Setup compiler (iscc.exe) was not found." -ForegroundColor Red
    Write-Host "Install Inno Setup 6, then rerun this script to produce the setup package." -ForegroundColor Red
    exit 1
}

Reset-Staging
New-Item -ItemType Directory -Force -Path $distRoot | Out-Null

Copy-Item -LiteralPath $tarSource -Destination (Join-Path $stagingRoot "Distro\DwemerAI4Skyrim3.tar") -Force
Copy-Resources
$launcherExeName = Copy-Launcher
Build-UninstallWrapper
Build-PrereqHelper

$tarLength = (Get-Item -LiteralPath $tarSource).Length
$enableDiskSpanning = if ($tarLength -gt $maxSingleInnoSetupBytes) { "yes" } else { "no" }
if ($enableDiskSpanning -eq "yes") {
    Write-Host "Large payload detected. Enabling Inno Setup disk spanning for reliable builds." -ForegroundColor Yellow
    Write-Host "Output will be setup exe plus setup-*.bin files; keep them together for distribution." -ForegroundColor Yellow
}

& $iscc "/DAppVersion=$Version" "/DLauncherExeName=$launcherExeName" "/DEnableDiskSpanning=$enableDiskSpanning" $issPath
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup build failed."
}

Write-Host "Installer build complete. Output folder: $distRoot" -ForegroundColor Green
