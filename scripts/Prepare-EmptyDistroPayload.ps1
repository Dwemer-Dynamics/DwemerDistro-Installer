[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SourceTarPath,

    [Parameter(Mandatory = $true)]
    [string]$DistroCorePath,

    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[0-9a-f]{40}$')]
    [string]$DashboardCommit,

    [Parameter(Mandatory = $true)]
    [string]$OutputTarPath,

    [string]$DistributionName = "DwemerDistro-BaseBuild-$PID",

    # Parent folder for the temporary staging disk (tens of GB). Defaults to TEMP.
    [string]$BuildRoot,

    [switch]$Force,

    [switch]$AllowDirtyDistroCore,

    [string]$SharedKeysRuntimeBundle,

    [switch]$KeepFailedStaging
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# The one PHP branch each supported Debian release ships, with its security fix for CVE-2026-109618 and
# CVE-2026-109619 (DLA-4848-1, DSA-6574-1). Core's ensure_php_security and Build-Installer.ps1 use the same table.
$PhpBranches = @{
    "12" = @{ Branch = "8.2"; FixedPackage = '8.2.35-1~deb12u1'; FixedRuntime = '8.2.35' }
    "13" = @{ Branch = "8.4"; FixedPackage = '8.4.27-1~deb13u1'; FixedRuntime = '8.4.27' }
}

function Invoke-NativeChecked {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$ArgumentList,
        [Parameter(Mandatory = $true)][string]$FailureMessage
    )

    & $FilePath @ArgumentList
    if ($LASTEXITCODE -ne 0) {
        throw "$FailureMessage (exit $LASTEXITCODE)"
    }
}

function Get-WslDistributions {
    $raw = & wsl.exe --list --quiet
    if ($LASTEXITCODE -ne 0) {
        throw "Could not list registered WSL distributions."
    }

    return @($raw | ForEach-Object { ($_ -replace "`0", "").Trim() } | Where-Object { $_ })
}

function Invoke-StagingBash {
    param([Parameter(Mandatory = $true)][string]$Command)

    # Pass script text as data so WSL's outer shell cannot expand expressions before bash runs it.
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Command.Replace("`r", "")))
    Invoke-NativeChecked -FilePath "wsl.exe" `
        -ArgumentList @("--distribution", $DistributionName, "--user", "root", "--", "bash", "-lc", "echo $encodedCommand | base64 -d | bash") `
        -FailureMessage "Staging distro command failed"
}

function Convert-ToWslPath {
    param([Parameter(Mandatory = $true)][string]$WindowsPath)

    # WSL's command-line shell consumes unquoted backslashes in paths without spaces.
    $normalizedPath = $WindowsPath.Replace('\', '/')
    # A large freshly imported distro can time out on its first start (HCS_E_CONNECTION_TIMEOUT).
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $result = & wsl.exe --distribution $DistributionName --user root -- wslpath -a $normalizedPath
        if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($result)) { break }
        Start-Sleep -Seconds 5
    }
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($result)) {
        throw "Could not convert to a WSL path: $WindowsPath"
    }
    return ($result | Select-Object -First 1).Trim()
}

function Assert-EmptyServerState {
    param([Parameter(Mandatory = $true)][object]$Status)

    $expected = @("herika", "lorkhan", "chim", "dialectic", "stobe", "reign")
    $servers = @($Status.servers)
    if ($Status.schema_version -ne 1 -or $servers.Count -ne $expected.Count) {
        throw "Server manager returned an unexpected status contract."
    }

    foreach ($product in $expected) {
        $server = @($servers | Where-Object product -eq $product)
        if ($server.Count -ne 1) {
            throw "Server manager status did not contain exactly one '$product' entry."
        }
        if ($server[0].state -ne "not-installed" -or $server[0].database_present -ne $false) {
            throw "Payload is not empty for '$product': state=$($server[0].state), database_present=$($server[0].database_present)"
        }
    }
}

function Assert-TarLayout {
    param([Parameter(Mandatory = $true)][string]$TarPath)

    $forbiddenPrefixes = @(
        "var/www/html/HerikaServer",
        "var/www/html/StobeServer",
        "var/www/html/DialecticServer",
        "var/www/html/ReignServer",
        "var/www/html/LorkhanServer",
        "opt/dwemerdistro/sources/LorkhanServer",
        "etc/lorkhanserver",
        "var/lib/lorkhanserver",
        "var/log/lorkhanserver",
        "opt/dwemerdistro/sources/CHIM",
        "opt/chim",
        "var/log/chim-diagnostics",
        "etc/chim",
        "var/lib/chim",
        "var/lib/dwemerdistro/reign",
        "opt/dwemerdistro/reign",
        "var/www/html/data/dwemer.sql",
        "var/www/html/HerikaServer - Shortcut.lnk",
        "HerikaServer.lnk"
    )

    $dashboardFound = $false
    $identityInitializerFound = $false
    $freshImageMarkerFound = $false
    $gitConfigEntries = [System.Collections.Generic.List[string]]::new()
    & tar.exe -tf $TarPath | ForEach-Object {
        $archiveEntry = $_.TrimEnd("/")
        $entry = ($archiveEntry -replace "^\./", "")
        if ($entry -eq "var/www/html/Dwemer-Dashboard/index.php") {
            $dashboardFound = $true
        }
        if ($entry -eq "usr/local/bin/initialize_fresh_distro") { $identityInitializerFound = $true }
        if ($entry -eq "var/lib/dwemerdistro/fresh-image") { $freshImageMarkerFound = $true }
        if ($entry -match '^etc/ssh/ssh_host_.*_key(\.pub)?$') {
            throw "Exported payload contains an inherited SSH host key: $entry"
        }
        if ($entry -match '^(home/[^/]+|root)/\.gitconfig$') {
            throw "Exported payload contains inherited user Git configuration: $entry"
        }
        if ($entry -eq "etc/gitconfig" -or $entry -match '/\.git/config$') {
            $gitConfigEntries.Add($archiveEntry)
        }
        if ($entry -match '^var/backups/lorkhanserver') {
            throw "Payload contains retained LORKHAN data: $entry"
        }
        foreach ($prefix in $forbiddenPrefixes) {
            if ($entry -eq $prefix -or $entry.StartsWith("$prefix/", [StringComparison]::Ordinal)) {
                throw "Exported payload contains forbidden server content: $entry"
            }
        }
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect exported distro tar."
    }
    if (-not $dashboardFound) {
        throw "Exported payload is missing Dwemer-Dashboard/index.php."
    }
    if (-not $identityInitializerFound -or -not $freshImageMarkerFound) {
        throw "Exported payload is missing fresh-install identity initialization."
    }
    $machineId = & tar.exe -xOf $TarPath ./etc/machine-id
    if ($LASTEXITCODE -ne 0 -or -not [string]::IsNullOrWhiteSpace(($machineId -join ""))) {
        throw "Exported payload must contain an empty machine-id."
    }
    foreach ($gitConfigEntry in $gitConfigEntries) {
        $gitConfig = & tar.exe -xOf $TarPath $gitConfigEntry
        if ($LASTEXITCODE -ne 0) {
            throw "Could not inspect exported Git configuration: $gitConfigEntry"
        }
        $gitAuthConfig = $gitConfig |
            & git.exe config --file - --get-regexp '^(credential(\..*)?\.helper|http(\..*)?\.extraheader)$' 2>$null
        if ($LASTEXITCODE -eq 0) {
            throw "Exported payload contains Git authentication configuration in ${gitConfigEntry}: $($gitAuthConfig -join ', ')"
        }
        if ($LASTEXITCODE -ne 1) {
            throw "Could not validate exported Git configuration: $gitConfigEntry"
        }
    }
}

if ($DistributionName -notmatch '^DwemerDistro-BaseBuild-[A-Za-z0-9._-]+$') {
    throw "DistributionName must begin with DwemerDistro-BaseBuild- and contain only safe characters."
}

$sourceTar = [IO.Path]::GetFullPath($SourceTarPath)
$distroCore = [IO.Path]::GetFullPath($DistroCorePath)
$outputTar = [IO.Path]::GetFullPath($OutputTarPath)
$outputManifest = "$outputTar.manifest.json"

if (-not (Test-Path -LiteralPath $sourceTar -PathType Leaf)) {
    throw "Source WSL tar not found: $sourceTar"
}
if (-not (Test-Path -LiteralPath (Join-Path $distroCore "bin\ddistro_server") -PathType Leaf)) {
    throw "Distro core does not contain bin\ddistro_server: $distroCore"
}
if (-not (Test-Path -LiteralPath (Join-Path $distroCore "update.sh") -PathType Leaf)) {
    throw "Distro core update.sh is missing: $distroCore"
}

$coreCommit = (& git.exe -C $distroCore rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $coreCommit -notmatch '^[0-9a-f]{40}$') {
    throw "Could not resolve the distro core Git commit."
}
$coreDirty = -not [string]::IsNullOrWhiteSpace((& git.exe -C $distroCore status --short) -join "`n")
if ($coreDirty -and -not $AllowDirtyDistroCore) {
    throw "Distro core has uncommitted changes. Commit the exact source or pass -AllowDirtyDistroCore for a non-release test payload."
}

$outputParent = Split-Path -Parent $outputTar
New-Item -ItemType Directory -Force -Path $outputParent | Out-Null
if ((Test-Path -LiteralPath $outputTar) -or (Test-Path -LiteralPath $outputManifest)) {
    if (-not $Force) {
        throw "Output payload or manifest already exists. Pass -Force to replace the exact output files."
    }
    Remove-Item -LiteralPath $outputTar -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $outputManifest -Force -ErrorAction SilentlyContinue
}

if ([string]::IsNullOrWhiteSpace($BuildRoot)) {
    $buildParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
}
else {
    if ($BuildRoot -notmatch '^[A-Za-z]:[\\/]') {
        throw "BuildRoot must be an absolute path on a local drive: $BuildRoot"
    }
    $buildParent = [IO.Path]::GetFullPath($BuildRoot)
    if (-not (Test-Path -LiteralPath $buildParent -PathType Container)) {
        throw "BuildRoot does not exist: $buildParent"
    }
    if ((New-Object IO.DriveInfo($buildParent.Substring(0, 1))).DriveType -ne [IO.DriveType]::Fixed) {
        throw "BuildRoot must be on a fixed local drive: $buildParent"
    }
}
$buildRoot = Join-Path $buildParent "DwemerDistro-BaseBuild"
$installPath = Join-Path $buildRoot $DistributionName
$resolvedBuildRoot = [IO.Path]::GetFullPath($buildRoot)
$resolvedInstallPath = [IO.Path]::GetFullPath($installPath)
if (-not $resolvedInstallPath.StartsWith("$resolvedBuildRoot\", [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing staging path outside the dedicated build root: $resolvedInstallPath"
}
# Cleanup deletes below this folder, so it must not be redirected elsewhere.
foreach ($stagingParent in @($buildParent, $resolvedBuildRoot)) {
    if ((Test-Path -LiteralPath $stagingParent) -and
        ((Get-Item -LiteralPath $stagingParent -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Refusing a redirected staging folder: $stagingParent"
    }
}
if (Test-Path -LiteralPath $resolvedInstallPath) {
    throw "Staging install path already exists: $resolvedInstallPath"
}
if ((Get-WslDistributions) -contains $DistributionName) {
    throw "Staging WSL distribution is already registered: $DistributionName"
}

$registered = $false
$succeeded = $false
$serverStatus = $null
$pgvector = $null
$postgresql = $null
$phpSecurity = $null
$sourceHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $sourceTar).Hash.ToLowerInvariant()

try {
    New-Item -ItemType Directory -Force -Path $resolvedInstallPath | Out-Null
    Invoke-NativeChecked -FilePath "wsl.exe" `
        -ArgumentList @("--import", $DistributionName, $resolvedInstallPath, $sourceTar, "--version", "2") `
        -FailureMessage "Could not import the source distro payload"
    $registered = $true

    $coreWslPath = Convert-ToWslPath -WindowsPath $distroCore
    $debianRelease = ((Invoke-StagingBash -Command '. /etc/os-release && test "$ID" = debian && printf "%s" "$VERSION_ID"') -join "").Trim()
    if (-not $PhpBranches.ContainsKey($debianRelease)) {
        throw "Use a Debian 12 or Debian 13 base image (found Debian '$debianRelease')."
    }
    $PhpBranch = $PhpBranches[$debianRelease].Branch
    $PhpFixedPackageVersion = $PhpBranches[$debianRelease].FixedPackage
    $PhpFixedRuntimeVersion = $PhpBranches[$debianRelease].FixedRuntime
    if (-not $SharedKeysRuntimeBundle) { throw "Provide the pinned code-only shared-key runtime bundle for this unpublished candidate." }
    $keysBundleWslPath = Convert-ToWslPath -WindowsPath ([IO.Path]::GetFullPath($SharedKeysRuntimeBundle))
    Invoke-StagingBash -Command @"
set -euo pipefail
rm -rf -- /home/dwemer/dwemerdistro
install -d -o dwemer -g dwemer /home/dwemer/dwemerdistro
cp -a '$coreWslPath/bin' '$coreWslPath/etc' '$coreWslPath/update.sh' '$coreWslPath/.version.txt' '$coreWslPath/system-release.json' /home/dwemer/dwemerdistro/
chown -R dwemer:dwemer /home/dwemer/dwemerdistro
find /home/dwemer/dwemerdistro/bin /home/dwemer/dwemerdistro/etc -type f -exec sed -i 's/\r$//' {} +
sed -i 's/\r$//' /home/dwemer/dwemerdistro/update.sh /home/dwemer/dwemerdistro/.version.txt
chmod +x /home/dwemer/dwemerdistro/update.sh /home/dwemer/dwemerdistro/bin/*
# Fresh images start from the shipped defaults; update.sh keeps existing copies unchanged.
# Core's default php.ini is written for PHP 8.2; PHP 8.4 keeps Debian's php.ini, as Core's update.sh does.
if [ '$PhpBranch' = 8.2 ]; then
    install -o root -g root -m 644 /home/dwemer/dwemerdistro/etc/php.ini /etc/php/8.2/apache2/php.ini
fi
install -o root -g root -m 644 /home/dwemer/dwemerdistro/etc/dwemerdistro-lmstudio.json /etc/dwemerdistro-lmstudio.json
install -o root -g root -m 644 /home/dwemer/dwemerdistro/etc/cuda_config /etc/cuda_config
# A redistributable image must already have one PG17 cluster, with no retained donor data.
# Migration of a user's database belongs to Core maintenance, never to this image builder.
pg_cluster=`$(pg_lsclusters --json | python3 -c 'import json,sys; c=json.load(sys.stdin); assert len(c)==1 and str(c[0]["version"])=="17" and c[0]["start"]=="auto", "Use a PostgreSQL 17 base image with one automatic cluster and no retained donor"; n=c[0]["cluster"]; assert n in ("main","dwemer"); print(n)')
service postgresql stop
pg_conftool 17 "`$pg_cluster" set port 55432
PGPORT=55432 DDISTRO_POSTGRES_PORT=55432 DDISTRO_KEYS_IMAGE_BUILD=1 DDISTRO_KEYS_RUNTIME_BUNDLE='$keysBundleWslPath' /home/dwemer/dwemerdistro/update.sh
# Dashboard is part of the base, not an optional game server. Pin its source so
# this payload does not depend on a successful first-run network update.
rm -rf -- /var/www/html/Dwemer-Dashboard
git init /var/www/html/Dwemer-Dashboard
git -C /var/www/html/Dwemer-Dashboard remote add origin https://github.com/Dwemer-Dynamics/Dwemer-Dashboard.git
git -C /var/www/html/Dwemer-Dashboard fetch --depth 1 origin '$DashboardCommit'
git -C /var/www/html/Dwemer-Dashboard checkout -B main FETCH_HEAD
git -C /var/www/html/Dwemer-Dashboard config branch.main.remote origin
git -C /var/www/html/Dwemer-Dashboard config branch.main.merge refs/heads/main
test "`$(git -C /var/www/html/Dwemer-Dashboard rev-parse HEAD)" = '$DashboardCommit'
test -s /var/www/html/Dwemer-Dashboard/index.php
php -l /var/www/html/Dwemer-Dashboard/index.php
chown -R dwemer:www-data /var/www/html/Dwemer-Dashboard
chmod -R 775 /var/www/html/Dwemer-Dashboard
if ! command -v nc >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends netcat-openbsd
fi
command -v nc >/dev/null 2>&1
find /etc/postgresql -mindepth 3 -maxdepth 3 -type f -name postgresql.conf -print -quit | grep -q .
pg_conftool 17 "`$pg_cluster" set port 55432
/usr/local/bin/ensure_portable_pgvector
DDISTRO_POSTGRES_PORT=55432 /usr/local/bin/ddistro_server uninstall herika --confirm PURGE-HERIKA
DDISTRO_POSTGRES_PORT=55432 /usr/local/bin/ddistro_server uninstall stobe --confirm PURGE-STOBE
DDISTRO_POSTGRES_PORT=55432 /usr/local/bin/ddistro_server uninstall dialectic --confirm PURGE-DIALECTIC
# Only this imported staging distro is disposable; never remove data from the source distro.
service lorkhanserver-worker stop >/dev/null 2>&1 || true
sudo -u postgres dropdb -p 55432 --if-exists lorkhan
sudo -u postgres dropuser -p 55432 --if-exists lorkhan
update-rc.d lorkhanserver-worker remove >/dev/null 2>&1 || true
rm -f -- /var/log/apache2/lorkhanserver-access.log /var/log/apache2/lorkhanserver-error.log
rm -rf -- /var/www/html/LorkhanServer /opt/dwemerdistro/sources/LorkhanServer /etc/lorkhanserver /var/lib/lorkhanserver /var/log/lorkhanserver
find /var/backups -maxdepth 1 -name 'lorkhanserver*' -exec rm -rf -- {} +
a2dissite lorkhanserver >/dev/null 2>&1 || true
rm -f -- /etc/apache2/sites-available/lorkhanserver.conf /etc/init.d/lorkhanserver-worker /var/lib/dwemerdistro/servers/lorkhan.state
# CHIM (4) keeps its data on uninstall, so remove it directly from this disposable staging distro.
# Core's uninstall stops the worker and removes the site and its Listen line; it fails without the worker.
if [ -x /etc/init.d/chim ]; then
    DDISTRO_POSTGRES_PORT=55432 /usr/local/bin/ddistro_server uninstall chim --confirm PURGE-CHIM
fi
service chim stop >/dev/null 2>&1 || true
sudo -u postgres dropdb -p 55432 --if-exists chim
# The chim login's password is in /etc/chim; drop what the roles still own elsewhere, then the roles.
for role in chim chim_plugins; do
    sudo -u postgres psql -X -p 55432 -d postgres -Atc "SELECT 1 FROM pg_roles WHERE rolname='`$role'" | grep -qx 1 || continue
    for db in `$(sudo -u postgres psql -X -p 55432 -d postgres -Atc "SELECT datname FROM pg_database WHERE datallowconn"); do
        sudo -u postgres psql -X -p 55432 -d "`$db" -v ON_ERROR_STOP=1 -qc "DROP OWNED BY `$role"
    done
    sudo -u postgres dropuser -p 55432 --if-exists "`$role"
done
update-rc.d chim remove >/dev/null 2>&1 || true
rm -rf -- /opt/dwemerdistro/sources/CHIM /opt/chim /var/log/chim-diagnostics /etc/chim /var/lib/chim
a2dissite chim >/dev/null 2>&1 || true
rm -f -- /etc/apache2/sites-available/chim.conf /etc/init.d/chim /etc/logrotate.d/chim /var/lib/dwemerdistro/servers/chim.state /home/dwemer/.update_include_chim
[ ! -f /etc/apache2/ports.conf ] || sed -i "/^[[:space:]]*Listen[[:space:]].*:8100[[:space:]]*`$/d; /^[[:space:]]*Listen[[:space:]]*8100[[:space:]]*`$/d" /etc/apache2/ports.conf
# This imported staging distro is disposable. Reign's ordinary uninstall intentionally retains data.
sudo -u postgres dropdb -p 55432 --if-exists reign
rm -rf -- /var/www/html/ReignServer /var/lib/dwemerdistro/reign /opt/dwemerdistro/reign
rm -f -- /var/lib/dwemerdistro/servers/reign.state /run/dwemerdistro-reign/server.pid
a2dissite reign >/dev/null 2>&1 || true
rm -f -- /etc/apache2/sites-available/reign.conf
rm -f -- /HerikaServer.lnk '/var/www/html/HerikaServer - Shortcut.lnk' /var/www/html/data/dwemer.sql
rm -rf -- /tmp/dwemer-pgvector-portable.* /tmp/stobe_database_bootstrap.out /tmp/dialectic_database_bootstrap.out
"@

    $statusJson = & wsl.exe --distribution $DistributionName --user root -- bash -lc `
        "DDISTRO_POSTGRES_PORT=55432 /usr/local/bin/ddistro_server status all --json"
    if ($LASTEXITCODE -ne 0) {
        throw "Could not read final optional-server state from the staging distro."
    }
    $serverStatus = (($statusJson -join "`n") | ConvertFrom-Json)
    Assert-EmptyServerState -Status $serverStatus

    Invoke-StagingBash -Command @'
set -euo pipefail
sudo -u postgres psql -X -p 55432 -d postgres -v ON_ERROR_STOP=1 -Atc "SELECT 1 / CASE WHEN NOT EXISTS (SELECT 1 FROM pg_database WHERE datname='dwemerdistro_keys') THEN 1 ELSE 0 END;"
sudo -u postgres psql -X -p 55432 -d postgres -v ON_ERROR_STOP=1 -Atc "SELECT 1 / CASE WHEN NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('chim','chim_plugins')) THEN 1 ELSE 0 END;"
for config in /etc/chim4-s5.env /etc/chim4-dialogue.env /etc/chim4-tts.env; do
    test ! -e "$config" || { echo 'Private CHIM configuration is present; preserve and inspect the staging image.' >&2; exit 1; }
done
'@

    # Validate the extension in a rolled-back transaction, leaving no bundled mod database.
    Invoke-StagingBash -Command @'
set -euo pipefail
sudo -u postgres psql -X -p 55432 -d postgres -v ON_ERROR_STOP=1 <<'SQL'
SELECT 1 / CASE WHEN (SELECT pg_encoding_to_char(encoding) FROM pg_database WHERE datname='template1') = 'UTF8' THEN 1 ELSE 0 END AS default_utf8_check;
BEGIN;
CREATE EXTENSION IF NOT EXISTS vector;
LOAD 'vector';
SELECT 1 / CASE WHEN ('[1,2,3]'::vector <-> '[4,6,3]'::vector) = 5 THEN 1 ELSE 0 END AS vector_distance_check;
ROLLBACK;
SQL
'@
    $pgvectorJson = Invoke-StagingBash -Command @'
set -euo pipefail
library="$(pg_config --pkglibdir)/vector.so"
test -s "$library"
hash="$(sha256sum "$library" | awk '{print $1}')"
test "$hash" != 2fa5a5778d11c3df5536c316792814eacde2847deaacc34daa48083f9fc10eae
producer="$(readelf --debug-dump=info "$library" | awk '/DW_AT_producer/ { if (!seen++) print }')"
case " $producer " in
    *' -march=x86-64 '*) ;;
    *) echo 'pgvector does not prove a generic x86-64 build.' >&2; exit 1 ;;
esac
printf '{"library":"%s","sha256":"%s","cpu_target":"x86-64"}\n' "$library" "$hash"
'@
    $pgvector = (($pgvectorJson -join "`n") | ConvertFrom-Json)

    $postgresql = (Invoke-StagingBash -Command @'
set -euo pipefail
python3 - <<'PY'
import json, pathlib, re, subprocess
version = subprocess.check_output(['runuser','-u','postgres','--','psql','-XAt','-p','55432','-d','postgres','-c','SHOW server_version_num'], text=True).strip()
assert int(version) // 10000 == 17, 'Payload server must be PostgreSQL 17'
clients = {}
for tool in ('psql','pg_dump','pg_restore','pg_dumpall','pg_config'):
    text = subprocess.check_output([tool,'--version'], text=True)
    match = re.search(r'\b(\d+)\.\d+', text)
    assert match and int(match[1]) == 17, 'Payload tool must match PostgreSQL 17: ' + tool
    clients[tool] = 17
manifest = json.loads(pathlib.Path('/opt/dwemerdistro-keys/Config/DBManager/Schema/shared-pg17.json').read_text())
assert manifest['postgres_major'] == 17 and manifest['scope'] == 'shared'
print(json.dumps({'major':17, 'clients':clients, 'shared_keys_pg17':True}))
PY
'@) | ConvertFrom-Json

    # Prove the shared PHP CLI and Apache module carry the security fix, independently of the
    # helper's own report, and keep the evidence that Build-Installer.ps1 checks against the tar.
    $phpEvidenceScript = @'
set -euo pipefail
shopt -s inherit_errexit
runtime_fixed() {
    case "$1" in
        "$PHP_BRANCH".*) dpkg --compare-versions "$1" ge "$FIXED_RUNTIME" ;;
        *) return 1 ;;
    esac
}
package_version() {
    local state
    state="$(dpkg-query -W -f='${db:Status-Abbrev}|${Version}' "$1")"
    test "${state%%|*}" = 'ii '
    dpkg --compare-versions "${state#*|}" ge "$FIXED_PACKAGE"
    printf '%s' "${state#*|}"
}
evidence="$(/usr/local/bin/ensure_php_security --check --json)"
helper_json="${evidence#DDISTRO_PHP_SECURITY }"
test "$helper_json" != "$evidence"
cli_package="$(package_version "php$PHP_BRANCH-cli")"
mod_package="$(package_version "libapache2-mod-php$PHP_BRANCH")"
test "$cli_package" = "$mod_package"
test "$(readlink -f "$(command -v php)")" = "/usr/bin/php$PHP_BRANCH"
cli_runtime="$("/usr/bin/php$PHP_BRANCH" -n -r 'echo PHP_VERSION;')"
mod_runtime="$(LC_ALL=C grep -a -o -m 1 'X-Powered-By: PHP/[0-9][0-9.]*' "/usr/lib/apache2/modules/libphp$PHP_BRANCH.so" | head -n 1 | sed 's#.*PHP/##')"
runtime_fixed "$cli_runtime"
runtime_fixed "$mod_runtime"
a2query -q -m "php$PHP_BRANCH"
# Core ships its default php.ini for PHP 8.2 only; PHP 8.4 keeps the Debian package default.
if [ "$PHP_BRANCH" = 8.2 ]; then
    cmp -s /etc/php/8.2/apache2/php.ini /home/dwemer/dwemerdistro/etc/php.ini
    php_ini_default=distro
else
    php_ini_default=debian
fi
cli_sha="$(sha256sum "/usr/bin/php$PHP_BRANCH" | cut -d ' ' -f 1)"
mod_sha="$(sha256sum "/usr/lib/apache2/modules/libphp$PHP_BRANCH.so" | cut -d ' ' -f 1)"
python3 - "$PHP_BRANCH" "$php_ini_default" "$helper_json" "$FIXED_PACKAGE" "$FIXED_RUNTIME" "$cli_package" "$cli_runtime" "$cli_sha" "$mod_package" "$mod_runtime" "$mod_sha" <<'PY'
import json, sys
branch, php_ini_default = sys.argv[1:3]
helper = json.loads(sys.argv[3])
fixed_package, fixed_runtime, cli_package, cli_runtime, cli_sha, mod_package, mod_runtime, mod_sha = sys.argv[4:]
packages = helper["packages"]
names = {package["name"] for package in packages}
if (helper["schema_version"] != 1 or helper["status"] != "fixed" or helper["fixed_package_version"] != fixed_package
        or helper["php_cli_version"] != cli_runtime or helper["mod_php_runtime_version"] != mod_runtime
        or helper["mod_php_package_version"] != mod_package
        or helper["apache_php_module"] != f"/usr/lib/apache2/modules/libphp{branch}.so"
        or helper["stale_processes"] != 0 or helper["process_scan"] != "complete"
        or not {f"php{branch}-cli", f"php{branch}-common", f"libapache2-mod-php{branch}"} <= names
        or any(package["version"] != cli_package for package in packages)):
    sys.exit("PHP security helper evidence does not match the installed packages.")
print(json.dumps({
    "schema_version": 1,
    "php_branch": branch,
    "advisories": ["CVE-2026-109618", "CVE-2026-109619"],
    "fixed_package_version": fixed_package,
    "fixed_runtime_version": fixed_runtime,
    "security_suite": helper["security_suite"],
    "helper_status": helper["status"],
    "php_cli": {"package": f"php{branch}-cli", "version": cli_package, "runtime_version": cli_runtime,
                "binary": f"/usr/bin/php{branch}", "sha256": cli_sha},
    "mod_php": {"package": f"libapache2-mod-php{branch}", "version": mod_package, "runtime_version": mod_runtime,
                "library": f"/usr/lib/apache2/modules/libphp{branch}.so", "sha256": mod_sha, "enabled": True},
    "packages": packages,
    "apache_php_ini_is_distro_default": php_ini_default == "distro",
    "apache_php_ini_default": php_ini_default,
    "stale_processes": helper["stale_processes"],
    "process_scan": helper["process_scan"],
    "verified_at_utc": helper["checked_at_utc"],
}))
PY
'@
    $phpSecurityJson = Invoke-StagingBash -Command ("PHP_BRANCH='$PhpBranch'`nFIXED_PACKAGE='$PhpFixedPackageVersion'`nFIXED_RUNTIME='$PhpFixedRuntimeVersion'`n" + $phpEvidenceScript)
    $phpSecurity = (($phpSecurityJson -join "`n") | ConvertFrom-Json)
    if ($phpSecurity.helper_status -ne "fixed" -or $phpSecurity.stale_processes -ne 0 -or
        $phpSecurity.process_scan -ne "complete" -or
        $phpSecurity.fixed_package_version -ne $PhpFixedPackageVersion -or $phpSecurity.php_branch -ne $PhpBranch -or
        $phpSecurity.php_cli.sha256 -notmatch '^[0-9a-f]{64}$' -or
        $phpSecurity.mod_php.sha256 -notmatch '^[0-9a-f]{64}$') {
        throw "Staging distro did not prove the PHP security update."
    }

    Invoke-StagingBash -Command @"
set -e
test ! -e /var/www/html/HerikaServer
test ! -e /var/www/html/StobeServer
test ! -e /var/www/html/DialecticServer
test ! -e /var/www/html/LorkhanServer
test ! -e /etc/lorkhanserver
test ! -e /var/lib/lorkhanserver
test ! -e /opt/dwemerdistro/sources/CHIM
test ! -e /opt/chim
test ! -e /etc/chim
test ! -e /var/lib/chim
test ! -e /var/www/html/ReignServer
test ! -e /var/lib/dwemerdistro/reign
test ! -e /opt/dwemerdistro/reign
grep -Eq '^LANG="?C.UTF-8"?$' /etc/default/locale
grep -Eq '^LC_ALL="?C.UTF-8"?$' /etc/default/locale
test ! -e /var/www/html/data/dwemer.sql
test -x /usr/local/bin/ddistro_server
test -x /etc/start_env
test -s /var/www/html/Dwemer-Dashboard/index.php
command -v apache2 >/dev/null 2>&1
command -v php >/dev/null 2>&1
command -v nc >/dev/null 2>&1
service apache2 stop >/dev/null 2>&1 || true
service postgresql stop >/dev/null 2>&1 || true
# Downloaded Debian packages are rebuildable cache, not runtime. Keep the tar
# below Inno Setup's single-file input limit after adding the Assistant binaries.
apt-get clean
find /etc/postgresql -mindepth 3 -maxdepth 3 -type f -name postgresql.conf -print -quit | grep -q .
pg_cluster=`$(pg_lsclusters --json | python3 -c 'import json,sys; c=json.load(sys.stdin); assert len(c)==1 and str(c[0]["version"])=="17"; n=c[0]["cluster"]; assert n in ("main","dwemer"); print(n)')
pg_conftool 17 "`$pg_cluster" set port 5432
rm -rf -- /tmp/* /var/tmp/*
"@

    # Sanitize only this disposable build distro, immediately before its final export.
    Invoke-StagingBash -Command @'
set -euo pipefail
test -x /usr/local/bin/initialize_fresh_distro
command -v dbus-uuidgen >/dev/null
command -v ssh-keygen >/dev/null
command -v flock >/dev/null
if [ -e /etc/wsl.conf ] && ! cmp -s /etc/wsl.conf <(printf '[boot]\ncommand=/usr/local/bin/initialize_fresh_distro\n'); then
    echo 'Review unexpected wsl.conf before preparing the fresh image.' >&2
    exit 1
fi
printf '[boot]\ncommand=/usr/local/bin/initialize_fresh_distro\n' > /etc/wsl.conf
service ssh stop >/dev/null 2>&1 || true
rm -f -- /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub
# This disposable image must not contain a builder's Assistant account, API tokens,
# chats, memories or tasks. Recreate only empty state and the isolation attestation.
rm -rf -- /var/lib/dwemerdistro/assistant
# Shared provider keys are user credentials, never redistributable image state.
rm -rf -- /var/lib/dwemerdistro/provider-keys /var/lib/dwemerdistro/shared-keys
rm -f -- /etc/dwemer/api-keys.key /etc/dwemer/shared-keys.env
/usr/local/bin/install_assistant_runtime --install-prerequisites
/usr/local/bin/ddistro --json agent probe
test ! -S /var/lib/dwemerdistro/assistant/api/control.sock
rm -rf -- /var/lib/dwemerdistro/assistant/api
# Fresh users must not inherit the image builder's identity or authentication settings.
find /home -mindepth 2 -maxdepth 2 -type f -name .gitconfig -delete
rm -f -- /root/.gitconfig
sanitize_git_auth_config() {
    local config_path="$1"
    local auth_keys=""
    [ -f "$config_path" ] || return 0
    auth_keys="$(git config --file "$config_path" --name-only --get-regexp '^(credential(\..*)?\.helper|http(\..*)?\.extraheader)$' 2>/dev/null || true)"
    while IFS= read -r auth_key; do
        [ -z "$auth_key" ] || git config --file "$config_path" --unset-all "$auth_key"
    done <<< "$auth_keys"
}
sanitize_git_auth_config /etc/gitconfig
while IFS= read -r -d '' repo_config; do
    sanitize_git_auth_config "$repo_config"
done < <(find /home /var/www/html -path '*/.git/config' -type f -print0)
rm -f -- /var/lib/dbus/machine-id /etc/machine-id
install -m 444 /dev/null /etc/machine-id
ln -s /etc/machine-id /var/lib/dbus/machine-id
install -d -m 755 /var/lib/dwemerdistro
touch /var/lib/dwemerdistro/fresh-image
chmod 600 /var/lib/dwemerdistro/fresh-image
sync
'@

    $assistantRuntime = (Invoke-StagingBash -Command @'
set -euo pipefail
python3 - <<'PY'
import hashlib, json, pathlib, subprocess
paths = ["/usr/local/bin/" + p for p in ("ddistro_api", "ddistro_agent", "ddistro", "ddistro_changes",
         "ddistro_access", "ddistro_exec", "ddistro_run", "ddistro_keys", "install_shared_keys", "install_assistant_runtime")] + [
         "/opt/dwemerdistro-agent/runtime/codex-x86_64-unknown-linux-musl",
         "/opt/dwemerdistro-agent/runtime/codex-code-mode-host"]
root = pathlib.Path("/var/lib/dwemerdistro/assistant")
allowed = {"agent/attestation.json", "agent/serve.lock"}
assert all(p.is_dir() or str(p.relative_to(root)) in allowed for p in root.rglob("*")), "Assistant state is not empty"
assert not list(root.rglob("auth.json")), "Assistant account was inherited"
assert not pathlib.Path('/var/lib/dwemerdistro/provider-keys').exists(), "Shared provider keys were inherited"
assert not pathlib.Path('/etc/dwemer/api-keys.key').exists(), "Encryption identity was inherited"
assert not pathlib.Path('/etc/dwemer/shared-keys.env').exists(), "Database credentials were inherited"
paths += [str(p) for p in pathlib.Path('/opt/dwemerdistro-keys').rglob('*') if p.is_file()]
paths += ['/usr/local/lib/dwemerdistro/keys.php', '/usr/local/lib/dwemerdistro/shared_keys.php', '/usr/local/lib/dwemerdistro/native_keys.php', '/usr/local/lib/dwemerdistro/legacy_keys.php', '/usr/local/lib/dwemerdistro/legacy_keys.sql']
assert json.loads(subprocess.check_output([paths[0], "protocol"]))["version"] == 1
status = json.loads(subprocess.check_output(["/usr/local/bin/ddistro", "--json", "agent", "status"]))
assert status["ok"] and status["data"]["probe_passed"], "Assistant isolation did not pass"
print(json.dumps({"api_version": 1, "state_empty": True, "probe_passed": True, "files": {
    p: hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest() for p in paths}}))
PY
'@) | ConvertFrom-Json

    Invoke-NativeChecked -FilePath "wsl.exe" -ArgumentList @("--terminate", $DistributionName) `
        -FailureMessage "Could not stop the staging distro before export"
    Invoke-NativeChecked -FilePath "wsl.exe" -ArgumentList @("--export", $DistributionName, $outputTar) `
        -FailureMessage "Could not export the empty DwemerDistro payload"

    Assert-TarLayout -TarPath $outputTar

    $outputFile = Get-Item -LiteralPath $outputTar
    if ($outputFile.Length -gt 4200000000) {
        throw 'Prepared payload exceeds the single-file installer limit. Remove rebuildable build caches and prepare it again.'
    }
    $outputHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $outputTar).Hash.ToLowerInvariant()
    $manifest = [ordered]@{
        schema_version = 1
        created_at_utc = [DateTimeOffset]::UtcNow.ToString("O")
        source_tar = [ordered]@{
            path = $sourceTar
            sha256 = $sourceHash
        }
        distro_core = [ordered]@{
            repository = "https://github.com/Dwemer-Dynamics/DwemerDistro-Core.git"
            commit = $coreCommit
            dirty = $coreDirty
        }
        dashboard = [ordered]@{
            repository = "https://github.com/Dwemer-Dynamics/Dwemer-Dashboard.git"
            commit = $DashboardCommit
        }
        pgvector = $pgvector
        postgresql = $postgresql
        php_security = $phpSecurity
        payload = [ordered]@{
            filename = $outputFile.Name
            size_bytes = $outputFile.Length
            sha256 = $outputHash
        }
        assistant_runtime = $assistantRuntime
        server_status = $serverStatus
        validation = [ordered]@{
            forbidden_server_paths_absent = $true
            application_databases_absent = $true
            server_manager_installed = $true
            chim_database_roles_absent = $true
            default_database_utf8 = $true
            default_locale_utf8 = $true
            netcat_available = $true
            dashboard_installed = $true
            portable_pgvector = $true
            pgvector_load_test_passed = $true
            php_security_fixed = $true
            inherited_host_keys_absent = $true
            inherited_git_config_absent = $true
            git_auth_config_absent = $true
            machine_id_empty = $true
            fresh_identity_initializer_installed = $true
        }
    }
    $manifest | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $outputManifest -Encoding utf8

    Write-Host "Empty distro payload ready: $outputTar" -ForegroundColor Green
    Write-Host "Manifest: $outputManifest" -ForegroundColor Green
    Write-Host "SHA-256: $outputHash" -ForegroundColor Green
    $succeeded = $true
}
finally {
    $keepStaging = $KeepFailedStaging -and -not $succeeded
    if ($keepStaging) {
        Write-Warning "Keeping failed staging distro for diagnosis: $DistributionName at $resolvedInstallPath"
    }

    if (-not $keepStaging -and $registered -and ((Get-WslDistributions) -contains $DistributionName)) {
        if ($DistributionName -notmatch '^DwemerDistro-BaseBuild-') {
            throw "Refusing to unregister unexpected WSL distribution: $DistributionName"
        }
        & wsl.exe --unregister $DistributionName | Out-Null
    }

    if (-not $keepStaging -and (Test-Path -LiteralPath $resolvedInstallPath)) {
        $finalInstallPath = [IO.Path]::GetFullPath($resolvedInstallPath)
        if (-not $finalInstallPath.StartsWith("$resolvedBuildRoot\", [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove unexpected staging path: $finalInstallPath"
        }
        Remove-Item -LiteralPath $finalInstallPath -Recurse -Force
    }
}
