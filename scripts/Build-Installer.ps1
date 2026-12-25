param(
    [ValidateSet("Python", "Wpf")]
    [string]$LauncherSource = "Wpf",

    [string]$Version = "1.0",
    [string]$LauncherReleaseZip,
    [string]$DistroTarPath,
    [string]$DistroResourcePath,
    [switch]$SkipWpfPublish,

    # Optional Authenticode signing. Pass the signtool.exe path and the arguments that select the
    # certificate and timestamp server, without "sign" or a file name; for example
    #   -SignToolArguments '/fd','SHA256','/tr','http://timestamp.digicert.com','/td','SHA256','/a'
    # or the /dlib and /dmdf arguments of a cloud signing service. Without -SignToolPath nothing is signed.
    [string]$SignToolPath,
    [string[]]$SignToolArguments = @()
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

function Test-SigningEnabled {
    return -not [string]::IsNullOrWhiteSpace($SignToolPath)
}

function Join-SignToolArguments {
    # Inno Setup receives the sign command as one string, so arguments with spaces are quoted with $q.
    return ($SignToolArguments | ForEach-Object {
        if ($_ -match '\s') { '$q' + $_ + '$q' } else { $_ }
    }) -join ' '
}

function Invoke-CodeSign {
    param([string]$Path)

    $existing = Get-AuthenticodeSignature -LiteralPath $Path
    if ($existing.Status -eq 'Valid') {
        Write-Host "Already signed: $Path"
        return
    }

    & $SignToolPath sign @SignToolArguments $Path
    if ($LASTEXITCODE -ne 0) {
        throw "Code signing failed for $Path."
    }

    $signed = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signed.Status -ne 'Valid') {
        throw "Code signing did not produce a valid signature for $Path ($($signed.Status))."
    }

    Write-Host "Signed: $Path ($($signed.SignerCertificate.Subject))"
}

function Invoke-StagedCodeSign {
    # Every executable the installer drops gets a signature; already signed files are left alone.
    foreach ($folder in @("Launcher", "Support")) {
        $root = Join-Path $stagingRoot $folder
        if (Test-Path -LiteralPath $root) {
            Get-ChildItem -LiteralPath $root -Recurse -File -Include "*.exe", "*.dll" | ForEach-Object { Invoke-CodeSign -Path $_.FullName }
        }
    }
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

# The one PHP branch each supported Debian release ships, with its security fix for CVE-2026-109618 and
# CVE-2026-109619 (DLA-4848-1, DSA-6574-1). Prepare-EmptyDistroPayload.ps1 records the branch it verified.
$phpBranches = @{
    "8.2" = @{ Debian = "12"; FixedPackage = '8.2.35-1~deb12u1'; FixedRuntime = [version]'8.2.35' }
    "8.4" = @{ Debian = "13"; FixedPackage = '8.4.27-1~deb13u1'; FixedRuntime = [version]'8.4.27' }
}

# Payloads recorded before Debian 13 support carry no branch; they were PHP 8.2.
function Get-PayloadPhpBranch {
    param([Parameter(Mandatory = $true)][object]$Manifest)
    $proof = $Manifest.php_security
    $branch = if ($null -ne $proof -and $proof.PSObject.Properties.Name -contains "php_branch") { [string]$proof.php_branch } else { "8.2" }
    if (-not $phpBranches.ContainsKey($branch)) {
        throw "Distro payload records an unsupported PHP branch: $branch"
    }
    return $branch
}

function Test-AsciiDigit {
    param([string]$Text, [int]$Index)
    return $Index -lt $Text.Length -and $Text[$Index] -ge [char]'0' -and $Text[$Index] -le [char]'9'
}

# dpkg's character order: '~' before everything (even the end), letters before other symbols.
function Get-DebianCharOrder {
    param([string]$Text, [int]$Index)
    if ($Index -ge $Text.Length -or (Test-AsciiDigit $Text $Index)) { return 0 }
    $code = [int][char]$Text[$Index]
    if (($code -ge 65 -and $code -le 90) -or ($code -ge 97 -and $code -le 122)) { return $code }
    if ($code -eq 126) { return -1 }
    return $code + 256
}

function Compare-DebianVersionPart {
    param([string]$Left, [string]$Right)
    $i = 0
    $j = 0
    while ($i -lt $Left.Length -or $j -lt $Right.Length) {
        while (($i -lt $Left.Length -and -not (Test-AsciiDigit $Left $i)) -or
               ($j -lt $Right.Length -and -not (Test-AsciiDigit $Right $j))) {
            $leftOrder = Get-DebianCharOrder $Left $i
            $rightOrder = Get-DebianCharOrder $Right $j
            if ($leftOrder -ne $rightOrder) { return [Math]::Sign($leftOrder - $rightOrder) }
            $i++
            $j++
        }
        while ($i -lt $Left.Length -and $Left[$i] -eq [char]'0') { $i++ }
        while ($j -lt $Right.Length -and $Right[$j] -eq [char]'0') { $j++ }
        $firstDiff = 0
        while ((Test-AsciiDigit $Left $i) -and (Test-AsciiDigit $Right $j)) {
            if ($firstDiff -eq 0) { $firstDiff = [int][char]$Left[$i] - [int][char]$Right[$j] }
            $i++
            $j++
        }
        if (Test-AsciiDigit $Left $i) { return 1 }
        if (Test-AsciiDigit $Right $j) { return -1 }
        if ($firstDiff -ne 0) { return [Math]::Sign($firstDiff) }
    }
    return 0
}

# Same result as dpkg --compare-versions: -1, 0, or 1.
function Compare-DebianVersion {
    param([string]$Left, [string]$Right)
    $parts = foreach ($version in @($Left, $Right)) {
        if ($version -notmatch '^(?:([0-9]+):)?([0-9][A-Za-z0-9.+~:-]*?)(?:-([A-Za-z0-9.+~]+))?$') {
            throw "Invalid Debian package version: $version"
        }
        , @([long]$(if ($Matches[1]) { $Matches[1] } else { 0 }), $Matches[2], [string]$Matches[3])
    }
    if ($parts[0][0] -ne $parts[1][0]) { return [Math]::Sign($parts[0][0] - $parts[1][0]) }
    $upstream = Compare-DebianVersionPart $parts[0][1] $parts[1][1]
    if ($upstream -ne 0) { return $upstream }
    return Compare-DebianVersionPart $parts[0][2] $parts[1][2]
}

function Get-EmbeddedPhpVersion {
    param([string]$Path)
    # PHP_VERSION is compiled into each SAPI's X-Powered-By header string.
    $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($Path))
    $match = [regex]::Match($text, 'X-Powered-By: PHP/([0-9]+\.[0-9]+\.[0-9]+)')
    if (-not $match.Success) {
        throw "Could not read the PHP version embedded in $Path."
    }
    return $match.Groups[1].Value
}

function Assert-PackagedFile {
    param([string]$ExtractRoot, [string]$Package, [string]$RelativePath, [string]$ExpectedSha256)
    $path = Join-Path $ExtractRoot $RelativePath
    $md5sums = Get-Content -LiteralPath (Join-Path $ExtractRoot "var\lib\dpkg\info\$Package.md5sums")
    $entry = @($md5sums | Where-Object { $_ -match "^([0-9a-f]{32})  $([regex]::Escape($RelativePath))$" })
    if ($entry.Count -ne 1) {
        throw "Payload package $Package does not list $RelativePath."
    }
    $packagedMd5 = $entry[0].Substring(0, 32)
    if ((Get-FileHash -Algorithm MD5 -LiteralPath $path).Hash.ToLowerInvariant() -ne $packagedMd5) {
        throw "Payload file /$RelativePath does not match package $Package."
    }
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant() -ne $ExpectedSha256) {
        throw "Payload file /$RelativePath does not match its PHP security evidence."
    }
}

# Check the exported tar itself, not only the version that the manifest claims.
function Assert-PhpSecurityPayload {
    param([Parameter(Mandatory = $true)][string]$TarPath, [Parameter(Mandatory = $true)][object]$Manifest)

    $proof = $Manifest.php_security
    $branch = Get-PayloadPhpBranch $Manifest
    $phpFixedPackageVersion = $phpBranches[$branch].FixedPackage
    $phpFixedRuntimeVersion = $phpBranches[$branch].FixedRuntime
    if ($null -eq $proof -or $proof.schema_version -ne 1 -or $proof.helper_status -ne "fixed" -or
        $Manifest.validation.php_security_fixed -ne $true -or $proof.mod_php.enabled -ne $true -or
        (Compare-DebianVersion ([string]$proof.fixed_package_version) $phpFixedPackageVersion) -lt 0) {
        throw "Release installers require current PHP security evidence ($phpFixedPackageVersion or later). Rebuild the payload with Prepare-EmptyDistroPayload.ps1."
    }

    $extractRoot = Join-Path ([IO.Path]::GetTempPath()) ("DwemerDistro-PhpProof-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $extractRoot | Out-Null
    try {
        & tar.exe -xf $TarPath -C $extractRoot ./var/lib/dpkg/status ./usr/lib/os-release ./usr/bin/php$branch `
            ./usr/lib/apache2/modules/libphp$branch.so ./var/lib/dpkg/info/php$branch-cli.md5sums `
            ./var/lib/dpkg/info/libapache2-mod-php$branch.md5sums
        if ($LASTEXITCODE -ne 0) {
            throw "Could not read PHP package state from the distro payload."
        }
        $osRelease = Get-Content -LiteralPath (Join-Path $extractRoot "usr\lib\os-release")
        $debianRelease = $osRelease | Where-Object { $_ -match '^VERSION_ID="?([0-9]+)"?$' } | ForEach-Object { $Matches[1] } | Select-Object -First 1
        if (-not ($osRelease -contains 'ID=debian') -or $debianRelease -ne $phpBranches[$branch].Debian) {
            throw "Distro payload is not Debian $($phpBranches[$branch].Debian), which PHP $branch requires (found Debian '$debianRelease')."
        }

        $installed = @{}
        $statusText = [IO.File]::ReadAllText((Join-Path $extractRoot "var\lib\dpkg\status")) -replace "`r", ""
        foreach ($stanza in ($statusText -split "`n`n")) {
            $fields = @{}
            foreach ($line in ($stanza -split "`n")) {
                if ($line -match '^([A-Za-z0-9-]+):[ ]*(.*)$') { $fields[$Matches[1]] = $Matches[2] }
            }
            if (-not $fields.ContainsKey("Package")) { continue }
            $source = if ($fields.ContainsKey("Source")) { ($fields["Source"] -split " ")[0] } else { $fields["Package"] }
            if ($source -notmatch '^php[0-9]+\.[0-9]+$') { continue }
            $status = [string]$fields["Status"]
            if ($status -match ' (not-installed|config-files)$') { continue }
            if ($source -ne "php$branch") {
                throw "Distro payload contains an unsupported PHP branch package: $($fields["Package"])"
            }
            if ($status -ne "install ok installed") {
                throw "Distro payload PHP package $($fields["Package"]) is not completely installed ($status)."
            }
            $installed[$fields["Package"]] = $fields["Version"]
        }

        foreach ($required in @("php$branch-cli", "php$branch-common", "libapache2-mod-php$branch")) {
            if (-not $installed.ContainsKey($required)) {
                throw "Distro payload is missing PHP package $required."
            }
        }
        $versions = @($installed.Values | Sort-Object -Unique)
        if ($versions.Count -ne 1 -or (Compare-DebianVersion $versions[0] $phpFixedPackageVersion) -lt 0) {
            throw "Distro payload PHP packages are not all at $phpFixedPackageVersion or later: $(($installed.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ', ')"
        }
        $recorded = @{}
        foreach ($package in @($proof.packages)) { $recorded[[string]$package.name] = [string]$package.version }
        $recordedText = ($recorded.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ","
        $installedText = ($installed.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }) -join ","
        if ($recordedText -ne $installedText -or $proof.php_cli.version -ne $versions[0] -or $proof.mod_php.version -ne $versions[0]) {
            throw "PHP security evidence is stale: it does not match the payload's installed PHP packages."
        }

        Assert-PackagedFile $extractRoot "php$branch-cli" "usr/bin/php$branch" ([string]$proof.php_cli.sha256)
        Assert-PackagedFile $extractRoot "libapache2-mod-php$branch" "usr/lib/apache2/modules/libphp$branch.so" ([string]$proof.mod_php.sha256)
        foreach ($runtime in @(
            @("PHP CLI", (Join-Path $extractRoot "usr\bin\php$branch"), [string]$proof.php_cli.runtime_version),
            @("Apache PHP module", (Join-Path $extractRoot "usr\lib\apache2\modules\libphp$branch.so"), [string]$proof.mod_php.runtime_version))) {
            $embedded = Get-EmbeddedPhpVersion $runtime[1]
            $parsed = [version]$embedded
            if ("$($parsed.Major).$($parsed.Minor)" -ne $branch -or $parsed -lt $phpFixedRuntimeVersion -or $embedded -ne $runtime[2]) {
                throw "$($runtime[0]) in the payload reports PHP $embedded; $phpFixedRuntimeVersion or later on $branch is required."
            }
        }
        Write-Host "Validated PHP $branch security update: $($versions[0])" -ForegroundColor Green
    }
    finally {
        $finalExtractRoot = [IO.Path]::GetFullPath($extractRoot)
        if ($finalExtractRoot.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase) -and
            (Split-Path -Leaf $finalExtractRoot) -like "DwemerDistro-PhpProof-*") {
            Remove-Item -LiteralPath $finalExtractRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# Verify the shipped binaries and empty Assistant state, independently of manifest claims.
function Assert-AssistantPayload {
    param([string]$TarPath, [object]$Manifest)

    $proof = $Manifest.PSObject.Properties['assistant_runtime']
    if ($null -eq $proof -or $proof.Value.api_version -ne 1 -or $proof.Value.state_empty -ne $true -or $proof.Value.probe_passed -ne $true) {
        throw 'Rebuild the payload with Assistant API v1, its verified runtime and empty account state.'
    }
    $files = $proof.Value.files
    $pinned = @{
        '/opt/dwemerdistro-agent/runtime/codex-x86_64-unknown-linux-musl' = 'edfc602904a8b44824d8741ee1c38574ba880734157e17181de72aa56deac316'
        '/opt/dwemerdistro-agent/runtime/codex-code-mode-host' = 'f7d8d2508f4c757b712ba736579b95d3249b602245136760cd95770cd21d9fec'
    }
    $required = @('ddistro_api', 'ddistro_agent', 'ddistro', 'ddistro_changes', 'ddistro_access',
        'ddistro_exec', 'ddistro_run', 'ddistro_keys', 'install_shared_keys', 'install_assistant_runtime') | ForEach-Object { '/usr/local/bin/' + $_ }
    $required = @($required) + @($pinned.Keys) + @('/opt/dwemerdistro-keys/Config/Autoloader.php', '/opt/dwemerdistro-keys/Config/DBManager/Schema/shared-pg17.json', '/opt/dwemerdistro-keys/Core/ApiKeyManager/ApiKeyManager.php', '/opt/dwemerdistro-keys/schema.sql', '/opt/dwemerdistro-keys/.bundle-sha256', '/usr/local/lib/dwemerdistro/keys.php', '/usr/local/lib/dwemerdistro/shared_keys.php')
    $extractRoot = Join-Path ([IO.Path]::GetTempPath()) ('DwemerDistro-AssistantProof-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $extractRoot | Out-Null
    try {
        $entries = @($required | ForEach-Object { '.' + $_ })
        & tar.exe -xf $TarPath -C $extractRoot @entries
        if ($LASTEXITCODE -ne 0) { throw 'Assistant payload is missing required runtime files.' }
        foreach ($path in $required) {
            $property = $files.PSObject.Properties[$path]
            if ($null -eq $property -or $property.Value -notmatch '^[0-9a-f]{64}$') {
                throw "Assistant payload lacks a verified hash: $path"
            }
            $expected = [string]$property.Value
            if ($pinned.ContainsKey($path) -and $expected -ne $pinned[$path]) {
                throw "Assistant runtime is not the reviewed pinned build: $path"
            }
            $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $extractRoot $path.TrimStart('/'))).Hash.ToLowerInvariant()
            if ($actual -ne $expected) { throw "Assistant runtime hash mismatch: $path" }
        }
        $sharedSchema = Get-Content -Raw -LiteralPath (Join-Path $extractRoot 'opt/dwemerdistro-keys/Config/DBManager/Schema/shared-pg17.json') | ConvertFrom-Json
        if ($sharedSchema.scope -ne 'shared' -or $sharedSchema.postgres_major -ne 17) {
            throw 'The bundled shared-key schema does not support PostgreSQL 17.'
        }
    }
    finally {
        # Only the unique temporary proof directory created above may be removed.
        Remove-Item -LiteralPath $extractRoot -Recurse -Force
    }
}

function Assert-EmptyDistroPayload {
    param([Parameter(Mandatory = $true)][string]$TarPath)

    $manifestPath = "$TarPath.manifest.json"
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Empty distro manifest not found: $manifestPath. Build the payload with Prepare-EmptyDistroPayload.ps1."
    }

    $manifest = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
    if ($manifest.schema_version -ne 1) {
        throw "Unsupported distro payload manifest schema: $($manifest.schema_version)"
    }
    $postgres = $manifest.PSObject.Properties['postgresql']
    if ($null -eq $postgres -or $postgres.Value.major -ne 17 -or $postgres.Value.shared_keys_pg17 -ne $true) {
        throw 'Rebuild the payload from a PostgreSQL 17 base with the compatible shared-key runtime.'
    }
    foreach ($tool in @('psql', 'pg_dump', 'pg_restore', 'pg_dumpall', 'pg_config')) {
        if ($postgres.Value.clients.$tool -ne 17) { throw "Payload tool must match PostgreSQL 17: $tool" }
    }
    if ($manifest.validation.server_manager_installed -ne $true -or
        $manifest.validation.default_database_utf8 -ne $true -or
        $manifest.validation.default_locale_utf8 -ne $true) {
        throw "Rebuild the empty payload with the server manager and verified UTF-8 defaults."
    }
    if ($manifest.validation.chim_database_roles_absent -ne $true) {
        throw "Rebuild the empty payload so it proves the CHIM database roles are absent."
    }
    if ($manifest.distro_core.dirty -ne $false) {
        throw "Release installers require a payload built from a clean distro-core commit."
    }
    if ($manifest.validation.netcat_available -ne $true) {
        throw "Release installers require a payload that verifies the netcat runtime dependency."
    }
    if ($manifest.validation.inherited_host_keys_absent -ne $true -or
        $manifest.validation.inherited_git_config_absent -ne $true -or
        $manifest.validation.git_auth_config_absent -ne $true -or
        $manifest.validation.machine_id_empty -ne $true -or
        $manifest.validation.fresh_identity_initializer_installed -ne $true) {
        throw "Release installers require a payload prepared with fresh-install identities."
    }
    if ($manifest.validation.dashboard_installed -ne $true -or
        $manifest.dashboard.commit -notmatch '^[0-9a-f]{40}$') {
        throw "Release installers require a payload with a verified Dwemer-Dashboard checkout."
    }
    if ($manifest.validation.portable_pgvector -ne $true -or
        $manifest.validation.pgvector_load_test_passed -ne $true -or
        $manifest.pgvector.cpu_target -ne "x86-64" -or
        $manifest.pgvector.library -ne '/usr/lib/postgresql/17/lib/vector.so' -or
        $manifest.pgvector.sha256 -notmatch '^[0-9a-f]{64}$' -or
        $manifest.pgvector.sha256 -eq '2fa5a5778d11c3df5536c316792814eacde2847deaacc34daa48083f9fc10eae') {
        throw "Release installers require a prebuilt, load-tested portable pgvector extension."
    }

    $actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $TarPath).Hash.ToLowerInvariant()
    if ($actualHash -ne [string]$manifest.payload.sha256) {
        throw "Distro payload SHA-256 does not match its manifest."
    }

    $servers = @($manifest.server_status.servers)
    foreach ($product in @("herika", "lorkhan", "chim", "dialectic", "stobe", "reign")) {
        $server = @($servers | Where-Object product -eq $product)
        if ($server.Count -ne 1 -or $server[0].state -ne "not-installed" -or $server[0].database_present -ne $false) {
            throw "Distro payload manifest does not prove that '$product' is absent."
        }
    }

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
    $pgvectorFound = $false
    $identityInitializerFound = $false
    $freshImageMarkerFound = $false
    $modPhpEnabled = $false
    $payloadPhpBranch = Get-PayloadPhpBranch $manifest
    $assistantAllowed = @('agent/attestation.json', 'agent/serve.lock')
    $assistantDirectories = @('', 'agent', 'agent/threads', 'tasks', 'codex-home', 'api')
    $gitConfigEntries = [System.Collections.Generic.List[string]]::new()
    & tar.exe -tf $TarPath | ForEach-Object {
        $archiveEntry = $_.TrimEnd("/")
        $entry = ($archiveEntry -replace "^\./", "")
        if ($entry -in @('etc/dwemer/api-keys.key', 'etc/dwemer/shared-keys.env', 'etc/chim4-s5.env', 'etc/chim4-dialogue.env', 'etc/chim4-tts.env') -or
            $entry -eq 'var/lib/dwemerdistro/shared-keys' -or $entry.StartsWith('var/lib/dwemerdistro/shared-keys/', [StringComparison]::Ordinal)) {
            throw "Distro payload contains private global-key configuration or state: $entry"
        }
        if ($entry -eq 'var/lib/dwemerdistro/provider-keys' -or $entry.StartsWith('var/lib/dwemerdistro/provider-keys/', [StringComparison]::Ordinal)) {
            throw "Distro payload contains inherited provider credentials: $entry"
        }
        if ($entry.StartsWith('var/lib/dwemerdistro/assistant/', [StringComparison]::Ordinal)) {
            $relative = $entry.Substring('var/lib/dwemerdistro/assistant/'.Length)
            if ($relative -notin $assistantAllowed -and $relative -notin $assistantDirectories) {
                throw "Distro payload contains inherited Assistant data: $entry"
            }
        }
        if ($entry -match '^(home/[^/]+|root)/\.(codex|claude)(/|$)') {
            throw "Distro payload contains inherited coding-agent account data: $entry"
        }
        if ($entry -eq "var/www/html/Dwemer-Dashboard/index.php") {
            $dashboardFound = $true
        }
        if ($entry -eq "etc/apache2/mods-enabled/php$payloadPhpBranch.load") { $modPhpEnabled = $true }
        if ($entry -eq $manifest.pgvector.library.TrimStart('/')) {
            $pgvectorFound = $true
        }
        if ($entry -eq "usr/local/bin/initialize_fresh_distro") { $identityInitializerFound = $true }
        if ($entry -eq "var/lib/dwemerdistro/fresh-image") { $freshImageMarkerFound = $true }
        if ($entry -match '^etc/ssh/ssh_host_.*_key(\.pub)?$') {
            throw "Distro payload contains an inherited SSH host key: $entry"
        }
        if ($entry -match '^(home/[^/]+|root)/\.gitconfig$') {
            throw "Distro payload contains inherited user Git configuration: $entry"
        }
        if ($entry -eq "etc/gitconfig" -or $entry -match '/\.git/config$') {
            $gitConfigEntries.Add($archiveEntry)
        }
        if ($entry -match '^var/backups/lorkhanserver') {
            throw "Payload contains retained LORKHAN data: $entry"
        }
        foreach ($prefix in $forbiddenPrefixes) {
            if ($entry -eq $prefix -or $entry.StartsWith("$prefix/", [StringComparison]::Ordinal)) {
                throw "Distro payload contains forbidden server content: $entry"
            }
        }
    }
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect the distro tar layout."
    }
    if (-not $dashboardFound) {
        throw "Distro payload is missing Dwemer-Dashboard/index.php."
    }
    if (-not $pgvectorFound) {
        throw "Distro payload is missing its validated pgvector library."
    }
    if (-not $identityInitializerFound -or -not $freshImageMarkerFound) {
        throw "Distro payload is missing fresh-install identity initialization."
    }
    if (-not $modPhpEnabled) {
        throw "Distro payload does not enable the Apache PHP $payloadPhpBranch module."
    }
    $machineId = & tar.exe -xOf $TarPath ./etc/machine-id
    if ($LASTEXITCODE -ne 0 -or -not [string]::IsNullOrWhiteSpace(($machineId -join ""))) {
        throw "Distro payload must contain an empty machine-id."
    }
    Assert-PhpSecurityPayload -TarPath $TarPath -Manifest $manifest
    Assert-AssistantPayload -TarPath $TarPath -Manifest $manifest
    foreach ($gitConfigEntry in $gitConfigEntries) {
        $gitConfig = & tar.exe -xOf $TarPath $gitConfigEntry
        if ($LASTEXITCODE -ne 0) {
            throw "Could not inspect distro Git configuration: $gitConfigEntry"
        }
        $gitAuthConfig = $gitConfig |
            & git.exe config --file - --get-regexp '^(credential(\..*)?\.helper|http(\..*)?\.extraheader)$' 2>$null
        if ($LASTEXITCODE -eq 0) {
            throw "Distro payload contains Git authentication configuration in ${gitConfigEntry}: $($gitAuthConfig -join ', ')"
        }
        if ($LASTEXITCODE -ne 1) {
            throw "Could not validate distro Git configuration: $gitConfigEntry"
        }
    }

    Write-Host "Validated empty distro payload: $actualHash" -ForegroundColor Green
}

function Copy-Resources {
    $resourceRoot = Join-Path $stagingRoot "Distro"

    foreach ($name in @("README.txt", "Manual Start Server.bat", "Manual Update Server.bat")) {
        $source = Join-Path $distroResourceRoot $name
        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination $resourceRoot -Force
        }
    }

    foreach ($name in @("Tools", "Misc")) {
        $source = Join-Path $distroResourceRoot $name
        if (Test-Path -LiteralPath $source) {
            Copy-Item -LiteralPath $source -Destination $resourceRoot -Recurse -Force
        }
    }

    # External resource copies may still contain the old name-only removal tools.
    $toolsRoot = Join-Path $resourceRoot "Tools"
    New-Item -ItemType Directory -Path $toolsRoot -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $installerRoot "assets\Legacy Uninstall Distro.bat") `
        -Destination (Join-Path $toolsRoot "Uninstall Distro.bat") -Force
    Copy-Item -LiteralPath (Join-Path $installerRoot "assets\Compact Distro.bat") `
        -Destination (Join-Path $toolsRoot "Compact Distro.bat") -Force
    $unsafeTools = Get-ChildItem -LiteralPath $resourceRoot -Recurse -File |
        Where-Object { $_.Extension -in @(".bat", ".cmd", ".ps1") } |
        Select-String -Pattern '(?i)--unregister\b'
    if ($unsafeTools) {
        throw "Distro resources contain an unguarded unregister command: $($unsafeTools.Path -join ', ')"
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

$tarSource = if ([string]::IsNullOrWhiteSpace($DistroTarPath)) {
    Join-Path $repoRoot "DwemerAI4Skyrim3\DwemerAI4Skyrim3.tar"
}
else {
    [IO.Path]::GetFullPath($DistroTarPath)
}

$distroResourceRoot = if ([string]::IsNullOrWhiteSpace($DistroResourcePath)) {
    Join-Path $repoRoot "DwemerAI4Skyrim3"
}
else {
    [IO.Path]::GetFullPath($DistroResourcePath)
}

$requiredResource = Join-Path $distroResourceRoot "Misc\ddistro.ico"
if (-not (Test-Path -LiteralPath $requiredResource -PathType Leaf)) {
    throw "DwemerDistro installer resources are missing: $requiredResource. Use -DistroResourcePath when building outside the monorepo layout."
}

if (-not (Test-Path -LiteralPath $tarSource)) {
    throw "WSL tar payload not found: $tarSource"
}
Assert-EmptyDistroPayload -TarPath $tarSource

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

$isccArguments = @("/DAppVersion=$Version", "/DLauncherExeName=$launcherExeName", "/DEnableDiskSpanning=$enableDiskSpanning")
if (Test-SigningEnabled) {
    $SignToolPath = [IO.Path]::GetFullPath($SignToolPath)
    if (-not (Test-Path -LiteralPath $SignToolPath -PathType Leaf)) {
        throw "signtool.exe not found: $SignToolPath"
    }

    Invoke-StagedCodeSign
    # Inno Setup signs the setup program and its uninstaller with the same command; $f is the file.
    $isccArguments += @("/DEnableSigning=1", ('/Sdwemersign=$q' + $SignToolPath + '$q sign ' + (Join-SignToolArguments) + ' $f'))
}
else {
    Write-Host "Code signing is off (no -SignToolPath). The installer and its programs will be unsigned." -ForegroundColor Yellow
}

& $iscc @isccArguments $issPath
if ($LASTEXITCODE -ne 0) {
    throw "Inno Setup build failed."
}

if (Test-SigningEnabled) {
    Get-ChildItem -LiteralPath $distRoot -File -Filter "DwemerDistroInstaller*.exe" | ForEach-Object {
        $signature = Get-AuthenticodeSignature -LiteralPath $_.FullName
        if ($signature.Status -ne 'Valid') {
            throw "The built installer is not validly signed: $($_.FullName) ($($signature.Status))."
        }
        Write-Host "Installer signature verified: $($_.Name)" -ForegroundColor Green
    }
}

Write-Host "Installer build complete. Output folder: $distRoot" -ForegroundColor Green
