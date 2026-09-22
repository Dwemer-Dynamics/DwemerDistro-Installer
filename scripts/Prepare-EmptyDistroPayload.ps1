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

    [switch]$Force,

    [switch]$AllowDirtyDistroCore,

    [switch]$KeepFailedStaging
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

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
    $result = & wsl.exe --distribution $DistributionName --user root -- wslpath -a $normalizedPath
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($result)) {
        throw "Could not convert to a WSL path: $WindowsPath"
    }
    return ($result | Select-Object -First 1).Trim()
}

function Assert-EmptyServerState {
    param([Parameter(Mandatory = $true)][object]$Status)

    $expected = @("herika", "lorkhan", "dialectic", "stobe", "reign")
    $servers = @($Status.servers)
    if ($Status.schema_version -ne 1 -or $servers.Count -ne 5) {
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

$buildRoot = Join-Path ([IO.Path]::GetTempPath()) "DwemerDistro-BaseBuild"
$installPath = Join-Path $buildRoot $DistributionName
$resolvedBuildRoot = [IO.Path]::GetFullPath($buildRoot)
$resolvedInstallPath = [IO.Path]::GetFullPath($installPath)
if (-not $resolvedInstallPath.StartsWith("$resolvedBuildRoot\", [StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing staging path outside the dedicated build root: $resolvedInstallPath"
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
$sourceHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $sourceTar).Hash.ToLowerInvariant()

try {
    New-Item -ItemType Directory -Force -Path $resolvedInstallPath | Out-Null
    Invoke-NativeChecked -FilePath "wsl.exe" `
        -ArgumentList @("--import", $DistributionName, $resolvedInstallPath, $sourceTar, "--version", "2") `
        -FailureMessage "Could not import the source distro payload"
    $registered = $true

    $coreWslPath = Convert-ToWslPath -WindowsPath $distroCore
    Invoke-StagingBash -Command @"
set -euo pipefail
rm -rf -- /home/dwemer/dwemerdistro
install -d -o dwemer -g dwemer /home/dwemer/dwemerdistro
cp -a '$coreWslPath/bin' '$coreWslPath/etc' '$coreWslPath/update.sh' '$coreWslPath/.version.txt' /home/dwemer/dwemerdistro/
chown -R dwemer:dwemer /home/dwemer/dwemerdistro
find /home/dwemer/dwemerdistro/bin /home/dwemer/dwemerdistro/etc -type f -exec sed -i 's/\r$//' {} +
sed -i 's/\r$//' /home/dwemer/dwemerdistro/update.sh /home/dwemer/dwemerdistro/.version.txt
chmod +x /home/dwemer/dwemerdistro/update.sh /home/dwemer/dwemerdistro/bin/*
# Use the isolated cluster before Core initializes the UTF-8 database default.
sed -ri 's/^[#[:space:]]*port[[:space:]]*=.*/port = 55432/' /etc/postgresql/*/main/postgresql.conf
DDISTRO_POSTGRES_PORT=55432 /home/dwemer/dwemerdistro/update.sh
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
sed -ri 's/^[#[:space:]]*port[[:space:]]*=.*/port = 55432/' /etc/postgresql/*/main/postgresql.conf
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

    Invoke-StagingBash -Command @"
set -e
test ! -e /var/www/html/HerikaServer
test ! -e /var/www/html/StobeServer
test ! -e /var/www/html/DialecticServer
test ! -e /var/www/html/LorkhanServer
test ! -e /etc/lorkhanserver
test ! -e /var/lib/lorkhanserver
test ! -e /var/www/html/ReignServer
test ! -e /var/lib/dwemerdistro/reign
test ! -e /opt/dwemerdistro/reign
test -x /usr/local/bin/ddistro_reign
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
find /etc/postgresql -mindepth 3 -maxdepth 3 -type f -name postgresql.conf -print -quit | grep -q .
sed -ri 's/^[#[:space:]]*port[[:space:]]*=.*/port = 5432/' /etc/postgresql/*/main/postgresql.conf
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

    Invoke-NativeChecked -FilePath "wsl.exe" -ArgumentList @("--terminate", $DistributionName) `
        -FailureMessage "Could not stop the staging distro before export"
    Invoke-NativeChecked -FilePath "wsl.exe" -ArgumentList @("--export", $DistributionName, $outputTar) `
        -FailureMessage "Could not export the empty DwemerDistro payload"

    Assert-TarLayout -TarPath $outputTar

    $outputFile = Get-Item -LiteralPath $outputTar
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
        payload = [ordered]@{
            filename = $outputFile.Name
            size_bytes = $outputFile.Length
            sha256 = $outputHash
        }
        server_status = $serverStatus
        validation = [ordered]@{
            forbidden_server_paths_absent = $true
            application_databases_absent = $true
            server_manager_installed = $true
            reign_runtime_manager_installed = $true
            default_database_utf8 = $true
            default_locale_utf8 = $true
            netcat_available = $true
            dashboard_installed = $true
            portable_pgvector = $true
            pgvector_load_test_passed = $true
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
