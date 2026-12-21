#requires -Version 7.0

Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force

# PlaywrightMcpLauncher.psm1
#
# Session-facing launcher + validation for the official Playwright MCP server
# (@playwright/mcp, github.com/microsoft/playwright-mcp). This project owns all of the
# "make Playwright MCP safe to load" logic. The core ecc launcher does not import this module.
# The Playwright MCP is a *stdio* server. Rather than resolve+download it from npx at session
# start, this project pre-installs a pinned version into a project-local `.mcp` folder and
# launches the downloaded cli.js. The runtime does not resolve @latest.
#
# Get-PlaywrightMcpLaunchCommand returns the generated wrapper path. A runtime-specific
# adapter can expose that stdio command as an MCP server.
#
# SAFETY (see AGENTS.md in this folder):
#   * Only the official @playwright/mcp package is allowed, pinned to an exact version.
#     Author and source repository are validated online and against installed bytes.
#   * We never point Playwright at the user's REAL Microsoft Edge profile ("User Data").
#     The default is --isolated, which keeps the browser profile in memory and prevents stale
#     disk-profile locks. Persistent profiles are explicit opt-ins, and Assert-PlaywrightMcpProfileSafe
#     refuses any supplied path that resolves to the real Edge profile / a system-critical location.

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

# The one and only allowed package. Do NOT change this to a fork or a re-publish.
$script:PlaywrightMcpPackageName = '@playwright/mcp'

# The official Microsoft source repository the package must point at.
$script:PlaywrightMcpExpectedRepo = 'github.com/microsoft/playwright-mcp'

# The canonical npm publisher. The author field is defense-in-depth behind the repository gate;
# we require the full "Microsoft Corporation" so an impostor like "Totally Not Microsoft" (which
# merely contains the word "Microsoft") is rejected. If Microsoft ever changes this string the
# check fails CLOSED (refuses) - the safe direction - and the error tells you to update it.
$script:PlaywrightMcpExpectedAuthor = 'Microsoft Corporation'

# Pinned, exact package version. The runtime never resolves @latest.
$script:PlaywrightMcpDefaultVersion = '0.0.78'

# Public registry by default. A user can override it for a managed workstation
# without writing that environment-specific value into the repository.
$script:PlaywrightMcpFeed = if (Test-EccStringBlank $env:ECC_MCP_PLAYWRIGHT_NPM_REGISTRY) {
    'https://registry.npmjs.org/'
}
else {
    $env:ECC_MCP_PLAYWRIGHT_NPM_REGISTRY.Trim().TrimEnd('/') + '/'
}

# Project-local install location + the generated single-token launch wrapper.
$script:PlaywrightMcpProjectRoot = $PSScriptRoot
$script:PlaywrightMcpInstallDir  = Join-EccPath $PSScriptRoot '.mcp'
$script:PlaywrightMcpWrapperPath = Join-EccPath $PSScriptRoot $(if ($IsWindows) { 'ecc-playwright-mcp-run.cmd' } else { 'ecc-playwright-mcp-run' })

# Default output directory for everything the MCP writes to disk (screenshots, traces, saved
# sessions, snapshots). We PIN this to a dedicated project-local 'tmp' folder that is covered by
# the project's .gitignore, so transient browser artifacts never land next to source or get
# committed. The MCP is told about it via '--output-dir'. Callers can override with -OutputDir.
$script:PlaywrightMcpOutputDir = Join-EccPath $PSScriptRoot 'tmp'

# Returns the verified init-page hook used by headed ECC-managed MCP browsers.
# The hook reads the local splash template itself; no template body is embedded
# in command-line arguments or stdio messages.
function Get-PlaywrightMcpSplashInitPagePath {
    [CmdletBinding()]
    param()

    $assetsRoot = Join-EccPath $PSScriptRoot 'assets'
    $initPagePath = Join-EccPath $assetsRoot 'ecc-splash-init-page.js'
    $templatePath = Join-EccPath $assetsRoot 'ecc-splash.html'
    $runtimePath = Join-EccPath $assetsRoot 'ecc-splash-runtime.js'
    foreach ($path in @($initPagePath, $templatePath, $runtimePath)) {
        if (-not (Test-EccFilePath $path)) {
            throw "The ECC Playwright splash asset is missing: $path"
        }
    }

    return $initPagePath
}

function Get-PlaywrightMcpSplashTemplatePath {
    [CmdletBinding()]
    param()

    $templatePath = Join-EccPath $PSScriptRoot 'assets' 'ecc-splash.html'
    if (-not (Test-EccFilePath $templatePath)) {
        throw "The ECC Playwright splash asset is missing: $templatePath"
    }

    return $templatePath
}

# Default Microsoft Edge install locations (default-location first).
$script:EdgeDefaultPaths = if ($IsWindows) {
    @(${env:ProgramFiles(x86)}, $env:ProgramFiles) |
        Where-Object { $_ } |
        ForEach-Object { Join-EccPath $_ 'Microsoft' 'Edge' 'Application' 'msedge.exe' }
} else {
    @('/opt/microsoft/msedge/msedge')
}

# ---------------------------------------------------------------------------
# Node.js / npx prerequisites
# ---------------------------------------------------------------------------

# Confirms Node.js (and its bundled npm/npx) are on PATH. The MCP is launched offline by running
# the installed 'cli.js' via 'node'; 'npm' is used to pre-install the pinned package through the
# pinned registry. Returns an object with the resolved versions/paths. Throws when Node.js is missing -
# the classic Playwright-MCP failure "spawn node ENOENT" is exactly a missing-Node situation.
function Test-PlaywrightMcpNode {
    [CmdletBinding()]
    param()

    $node = Find-EccCommand -Name node -Application
    $npx  = Find-EccCommand -Name npx
    $npm  = Find-EccCommand -Name npm

    if (-not $node) {
        throw "Node.js was not found on PATH. Playwright MCP runs the installed 'cli.js' via 'node', which requires Node.js. Install the official Node.js (e.g. 'winget install OpenJS.NodeJS.LTS') and restart the terminal."
    }
    if (-not $npx -or -not $npm) {
        throw "npm or npx was not found on PATH even though Node.js is present. Reinstall Node.js so that npx is available."
    }

    $nodeProbe = Invoke-EccNativeCommand -Command 'node' -Arguments @('--version')
    $nodeVersion = Get-EccFirstNonBlankLine $nodeProbe.Output
    if ($nodeProbe.ExitCode -ne 0 -or $nodeVersion -notmatch '^v(\d+)\.' -or [int]$Matches[1] -lt 18) {
        throw 'Playwright MCP requires Node.js 18 or later.'
    }
    $npxProbe = Invoke-EccNativeCommand -Command 'npx' -Arguments @('--version')
    $npxVersion = Get-EccFirstNonBlankLine $npxProbe.Output
    if ($npxProbe.ExitCode -ne 0) { throw 'npx --version failed.' }

    return [pscustomobject]@{
        NodePath    = $node.Source
        NodeVersion = $nodeVersion
        NpxPath     = $npx.Source
        NpxVersion  = $npxVersion
    }
}

# ---------------------------------------------------------------------------
# npm feed (registry) check
# ---------------------------------------------------------------------------

# Reports the effective npm registry without changing user configuration.
function Test-PlaywrightMcpNpmFeed {
    [CmdletBinding()]
    param()

    $registry = (& npm config get registry) 2>$null
    if ($registry) { $registry = $registry.Trim() }

    if (Test-EccStringBlank $registry) {
        Write-Warning 'npm did not report a registry. The installer will use the public pinned feed explicitly.'
    }

    return [pscustomobject]@{
        Registry = $registry
        Configured = -not (Test-EccStringBlank $registry)
    }
}

# ---------------------------------------------------------------------------
# Source validation - the package MUST be the official Microsoft one
# ---------------------------------------------------------------------------

# Validates that @playwright/mcp as resolved by the current feed is the official
# Microsoft-published package: author is Microsoft AND the source repository is
# github.com/microsoft/playwright-mcp. Throws (refuses) on any mismatch or if the metadata
# cannot be read. This is the core "is this safe Microsoft code, not a fork/typosquat?" gate.
function Assert-PlaywrightMcpPackageIsMicrosoft {
    [CmdletBinding()]
    param(
        [ValidatePattern('^\d+\.\d+\.\d+$')]
        [string]$PackageVersion = $script:PlaywrightMcpDefaultVersion
    )

    $spec = "$script:PlaywrightMcpPackageName@$PackageVersion"

    # NOTE: npm.ps1 re-parses+Invoke-Expressions the arg text, so any $script:-qualified variable
    # would rebind to npm.ps1's own scope and be unset - use a plain local ($feedUrl) instead.
    $feedUrl = $script:PlaywrightMcpFeed
    $rawJsonResult = Invoke-EccNativeCommand -Command 'npm' -Arguments @(
        'view', $spec, 'author.name', 'author', 'repository.url', 'name', 'version',
        '--registry', $feedUrl, '--loglevel=error', '--json'
    )
    $rawJson = $rawJsonResult.Output | Out-String
    if ($rawJsonResult.ExitCode -ne 0 -or (Test-EccStringBlank $rawJson)) {
        throw "Could not read npm metadata for '$spec' (npm view failed). Refusing to load Playwright MCP without validating its source. Output: $rawJson"
    }

    try {
        $meta = ($rawJson | Out-String | ConvertFrom-Json)
    }
    catch {
        throw "Failed to parse npm metadata for '$spec': $($_.Exception.Message)"
    }

    # 'author' may come back as a string or an object depending on the manifest, and both
    # 'author' and 'author.name' may be present - collect distinct non-empty parts.
    $authorParts = [System.Collections.Generic.List[string]]::new()
    if ($meta.PSObject.Properties.Name -contains 'author.name' -and $meta.'author.name') {
        [void]$authorParts.Add([string]$meta.'author.name')
    }
    if ($meta.PSObject.Properties.Name -contains 'author' -and $meta.author) {
        if ($meta.author -is [string]) { [void]$authorParts.Add($meta.author) }
        elseif ($meta.author.PSObject.Properties.Name -contains 'name') { [void]$authorParts.Add([string]$meta.author.name) }
        else { [void]$authorParts.Add(($meta.author | Out-String).Trim()) }
    }
    $authorText = ($authorParts | Where-Object { $_ } | Select-Object -Unique) -join ' '

    $repoUrl = ''
    if ($meta.PSObject.Properties.Name -contains 'repository.url' -and $meta.'repository.url') {
        $repoUrl = [string]$meta.'repository.url'
    }
    elseif ($meta.PSObject.Properties.Name -contains 'repository' -and $meta.repository) {
        if ($meta.repository -is [string]) { $repoUrl = $meta.repository }
        elseif ($meta.repository.PSObject.Properties.Name -contains 'url') { $repoUrl = [string]$meta.repository.url }
    }

    $authorIsMicrosoft = $authorText.Trim() -ieq $script:PlaywrightMcpExpectedAuthor
    $repoPattern = '^(?:git\+)?https://' +
        (ConvertTo-EccRegexLiteral $script:PlaywrightMcpExpectedRepo) +
        '(?:\.git)?/?$'
    $repoIsMicrosoft = $repoUrl -match $repoPattern
    if ($meta.name -cne $script:PlaywrightMcpPackageName -or $meta.version -cne $PackageVersion) {
        throw "SOURCE VALIDATION FAILED: npm returned an unexpected package or version for '$spec'."
    }

    if (-not $repoIsMicrosoft) {
        throw "SOURCE VALIDATION FAILED: '$spec' repository is '$repoUrl', which is not the official Microsoft source '$script:PlaywrightMcpExpectedRepo'. Refusing to load a package that is not the official Microsoft Playwright MCP (possible fork/typosquat)."
    }
    if (-not $authorIsMicrosoft) {
        throw "SOURCE VALIDATION FAILED: '$spec' author is '$authorText', not the canonical publisher '$script:PlaywrightMcpExpectedAuthor'. Refusing to load."
    }

    return [pscustomobject]@{
        Package    = $script:PlaywrightMcpPackageName
        Version    = $PackageVersion
        Author     = $authorText.Trim()
        Repository = $repoUrl
        IsOfficialMicrosoft = $true
    }
}

# ---------------------------------------------------------------------------
# Installed-package helpers (offline)
# ---------------------------------------------------------------------------

# Absolute path to the pre-installed package's entry script (cli.js) inside .mcp\.
function Get-PlaywrightMcpCliPath {
    [CmdletBinding()]
    param()
    return Join-EccPath $script:PlaywrightMcpInstallDir 'node_modules' '@playwright' 'mcp' 'cli.js'
}

# Path to the single-token launch wrapper that vibe.ps1's --mcp string points at.
function Get-PlaywrightMcpWrapperPath {
    [CmdletBinding()]
    param()
    return $script:PlaywrightMcpWrapperPath
}

# The directory the MCP writes all transient artifacts (screenshots, traces, saved sessions)
# into. It is the project-local, git-ignored 'tmp' folder by default, so browser output never
# lands next to source or gets committed. Exposed so callers/tests can discover + clean it.
function Get-PlaywrightMcpOutputDir {
    [CmdletBinding()]
    param()
    return $script:PlaywrightMcpOutputDir
}

# The pinned default package version (exposed so scripts can resolve it without hard-coding).
function Get-PlaywrightMcpDefaultVersion {
    [CmdletBinding()]
    param()
    return $script:PlaywrightMcpDefaultVersion
}

function Get-PlaywrightMcpResources {
    <#
    .SYNOPSIS
        Reports reusable Playwright modules, testing support, and browser binaries.
    #>
    param(
        [string] $InstallDir = $script:PlaywrightMcpInstallDir
    )

    [void](Test-PlaywrightMcpNode)
    $discoveryScript = Join-EccPath $PSScriptRoot 'tools' 'discover-playwright-resources.js'
    $result = Invoke-EccNativeCommand -Command 'node' -Arguments @($discoveryScript, $InstallDir)
    if ($result.ExitCode -ne 0) {
        throw "Playwright resource discovery failed. $($result.Output | Out-String)"
    }
    return $result.Output | Out-String | ConvertFrom-Json -Depth 32 -AsHashtable
}

# Returns whether the pinned package is already installed offline, plus its version. Reads the
# installed package.json only - no network. -InstallDir overrides the default location (used by
# the failure-injection tests to point at a throwaway forged folder without touching the real
# install).
function Test-PlaywrightMcpInstalled {
    [CmdletBinding()]
    param(
        [string]$InstallDir = $script:PlaywrightMcpInstallDir
    )

    $cli = Join-EccPath $InstallDir 'node_modules' '@playwright' 'mcp' 'cli.js'
    $pkgJson = Join-EccPath $InstallDir 'node_modules' '@playwright' 'mcp' 'package.json'
    $installed = (Test-EccFilePath $cli) -and (Test-EccFilePath $pkgJson)

    $version = $null
    if ($installed) {
        try { $version = (Read-EccJsonFile $pkgJson).version } catch { }
    }

    return [pscustomobject]@{
        Installed   = [bool]$installed
        Version     = $version
        CliPath     = $cli
        InstallDir  = $InstallDir
    }
}

# OFFLINE source validation: verify the INSTALLED package.json (the actual bytes we will run)
# is the official Microsoft one - author contains "Microsoft" AND repository.url points at
# github.com/microsoft/playwright-mcp. Used at launch time so no network call is needed.
# -InstallDir overrides the default location (used by the failure-injection tests).
function Assert-PlaywrightMcpInstalledIsMicrosoft {
    [CmdletBinding()]
    param(
        [string]$InstallDir = $script:PlaywrightMcpInstallDir
    )

    $pkgJson = Join-EccPath $InstallDir 'node_modules' '@playwright' 'mcp' 'package.json'
    if (-not (Test-EccFilePath $pkgJson)) {
        throw "Playwright MCP is not installed (missing '$pkgJson'). Run Install-PlaywrightMcp.ps1 first."
    }

    try { $meta = Read-EccJsonFile $pkgJson }
    catch { throw "Failed to parse installed package.json '$pkgJson': $($_.Exception.Message)" }

    $authorText = ''
    if ($meta.PSObject.Properties.Name -contains 'author' -and $meta.author) {
        if ($meta.author -is [string]) { $authorText = $meta.author }
        elseif ($meta.author.PSObject.Properties.Name -contains 'name') { $authorText = [string]$meta.author.name }
    }

    $repoUrl = ''
    if ($meta.PSObject.Properties.Name -contains 'repository' -and $meta.repository) {
        if ($meta.repository -is [string]) { $repoUrl = $meta.repository }
        elseif ($meta.repository.PSObject.Properties.Name -contains 'url') { $repoUrl = [string]$meta.repository.url }
    }

    $repoPattern = '^(?:git\+)?https://' +
        (ConvertTo-EccRegexLiteral $script:PlaywrightMcpExpectedRepo) +
        '(?:\.git)?/?$'
    if ($repoUrl -notmatch $repoPattern) {
        throw "SOURCE VALIDATION FAILED (installed): repository is '$repoUrl', not the official Microsoft source '$script:PlaywrightMcpExpectedRepo'. Refusing to load."
    }
    if ($authorText.Trim() -ine $script:PlaywrightMcpExpectedAuthor -or $meta.name -cne $script:PlaywrightMcpPackageName) {
        throw "SOURCE VALIDATION FAILED (installed): author is '$authorText', not the canonical publisher '$script:PlaywrightMcpExpectedAuthor'. Refusing to load."
    }

    return [pscustomobject]@{
        Package    = $script:PlaywrightMcpPackageName
        Version    = $meta.version
        Author     = $authorText
        Repository = $repoUrl
        IsOfficialMicrosoft = $true
    }
}

# Installs (or reinstalls) the pinned package from the configured public registry.
# feed into the project-local .mcp\ folder. Writes a project-local .mcp\.npmrc pinning the feed
# so the install never touches the blocked public registry, then validates the result offline.
function Install-PlaywrightMcpPackage {
    [CmdletBinding()]
    param(
        [ValidatePattern('^\d+\.\d+\.\d+$')]
        [string]$PackageVersion = $script:PlaywrightMcpDefaultVersion,
        [switch]$Force
    )

    [void](Test-PlaywrightMcpNode)

    $state = Test-PlaywrightMcpInstalled
    if ($state.Installed -and $state.Version -eq $PackageVersion -and -not $Force) {
        Write-Host "[playwright-mcp] Already installed: $($script:PlaywrightMcpPackageName)@$($state.Version) (offline-ready)."
        return (Assert-PlaywrightMcpInstalledIsMicrosoft)
    }

    New-EccDirectory $script:PlaywrightMcpInstallDir

    # Project-local .npmrc so npm resolves through the Microsoft feed regardless of the global
    # prefix/npmrc (which is lost when --prefix relocates globalconfig). This file is generated,
    # not user config, so we are not rewriting the user's ~/.npmrc.
    $npmrc = Join-EccPath $script:PlaywrightMcpInstallDir '.npmrc'
    Write-EccTextFile -Path $npmrc -Content "registry=$script:PlaywrightMcpFeed`n"

    $spec = "$script:PlaywrightMcpPackageName@$PackageVersion"
    Write-Host "[playwright-mcp] Installing $spec through the configured public registry ($script:PlaywrightMcpFeed) ..."
    # Plain locals: npm.ps1 re-parses+Invoke-Expressions the arg text, so $script:-qualified
    # variables would rebind to npm.ps1's scope and be unset. Locals resolve via dynamic scope.
    $feedUrl    = $script:PlaywrightMcpFeed
    $installDir = $script:PlaywrightMcpInstallDir
    & npm install --prefix $installDir $spec --registry $feedUrl --ignore-scripts --no-audit --no-fund 2>&1 |
        ForEach-Object { Write-Host "    $_" }
    if ($LASTEXITCODE -ne 0) {
        throw "npm install of '$spec' failed (exit $LASTEXITCODE). Confirm registry '$script:PlaywrightMcpFeed' is reachable."
    }

    $validated = Assert-PlaywrightMcpInstalledIsMicrosoft
    Write-Host "[playwright-mcp] Installed + validated: $($validated.Package)@$($validated.Version) (author '$($validated.Author)')."
    return $validated
}

# ---------------------------------------------------------------------------
# Microsoft Edge discovery
# ---------------------------------------------------------------------------

# Locates the installed Microsoft Edge executable in its default locations. Returns the path,
# or throws when Edge cannot be found (Playwright's --browser=msedge drives the *installed*
# Edge - it does not download a separate browser).
function Get-PlaywrightMcpEdgePath {
    [CmdletBinding()]
    param()

    foreach ($candidate in $script:EdgeDefaultPaths) {
        if ($candidate -and (Test-EccFilePath $candidate)) {
            return $candidate
        }
    }
    throw "Microsoft Edge (msedge.exe) was not found in its default locations. Playwright MCP is configured to drive Microsoft Edge (--browser=msedge); please ensure Edge is installed."
}

# Non-throwing Edge probe. Returns an object { Found; Path; Version } describing whether the
# installed Microsoft Edge that Playwright's --browser=msedge channel drives is present.
function Test-PlaywrightMcpEdge {
    [CmdletBinding()]
    param()

    foreach ($candidate in $script:EdgeDefaultPaths) {
        if ($candidate -and (Test-EccFilePath $candidate)) {
            $version = $null
            try { $version = (Get-Item -LiteralPath $candidate).VersionInfo.ProductVersion } catch { }
            return [pscustomobject]@{ Found = $true; Path = $candidate; Version = $version }
        }
    }
    return [pscustomobject]@{ Found = $false; Path = $null; Version = $null }
}

# Ensures Microsoft Edge (the browser Playwright's msedge channel drives) is installed. If Edge
# is already present this is a no-op. When missing and -InstallIfMissing is set, it installs the
# OFFICIAL MICROSOFT Edge through winget (id 'Microsoft.Edge', published by Microsoft) - never a
# third-party or ad-hoc download, per this project's Microsoft-only directive. Returns the same
# shape as Test-PlaywrightMcpEdge; throws only when Edge is missing and cannot be installed.
function Install-PlaywrightMcpEdge {
    [CmdletBinding()]
    param(
        [switch]$InstallIfMissing,
        [string]$WingetId = 'Microsoft.Edge'
    )

    $edge = Test-PlaywrightMcpEdge
    if ($edge.Found) { return $edge }

    if (-not $InstallIfMissing) {
        throw "Microsoft Edge (msedge.exe) was not found. Re-run with -InstallEdgeIfMissing (or pass -InstallIfMissing) to install the official Microsoft Edge via winget."
    }

    if (-not $IsWindows) {
        throw 'Automatic Edge installation requires Windows. On Linux, use the Chromium installer or install Edge manually.'
    }

    $winget = Find-EccCommand -Name winget -Application
    if (-not $winget) {
        throw "Microsoft Edge is missing and 'winget' is not available to install it. Install Microsoft Edge manually (official Microsoft download), then re-run."
    }

    Write-Host "Microsoft Edge not found - installing the official '$WingetId' via winget..." -ForegroundColor Yellow
    & winget install --id $WingetId --source winget --accept-source-agreements --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
        throw "winget failed to install '$WingetId' (exit code $LASTEXITCODE). Install Microsoft Edge manually, then re-run."
    }

    $edge = Test-PlaywrightMcpEdge
    if (-not $edge.Found) {
        throw "Microsoft Edge still not found after the winget install of '$WingetId'. A sign-in/restart may be required; verify Edge is installed, then re-run."
    }
    return $edge
}

# ---------------------------------------------------------------------------
# Rubber-duck profile safety guard
# ---------------------------------------------------------------------------

# Returns the absolute path to the user's REAL Microsoft Edge profile root, which must NEVER
# be used as a Playwright user-data-dir (Edge locks it while running and Playwright could
# corrupt it).
function Get-PlaywrightMcpRealEdgeProfileRoot {
    [CmdletBinding()]
    param()
    if ($IsWindows) {
        return (Join-Path $env:LOCALAPPDATA 'Microsoft/Edge/User Data')
    }
    $config = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
    return (Join-Path $config 'microsoft-edge')
}

# Rubber-duck check: refuse any user-data-dir that could damage the user's environment -
# specifically the real Edge profile, an empty/root/system path, the user profile root, or
# a user-configured sensitive root. Only called for a persistent --user-data-dir.
function Assert-PlaywrightMcpProfileSafe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$UserDataDir
    )

    if (Test-EccStringBlank $UserDataDir) {
        throw "PROFILE SAFETY: an empty user-data-dir was supplied. Refusing."
    }

    if (-not (Test-EccPathFullyQualified $UserDataDir)) {
        throw 'PROFILE SAFETY: specify an absolute path for a dedicated browser profile.'
    }
    $separator = [IO.Path]::DirectorySeparatorChar
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $full = (Get-EccFullPath $UserDataDir).TrimEnd($separator)
    $root = (Get-EccPathRoot (Get-EccFullPath $UserDataDir)).TrimEnd($separator)
    if ($full.Equals($root, $comparison) -or $full.Equals($HOME.TrimEnd($separator), $comparison)) {
        throw "PROFILE SAFETY: '$UserDataDir' is a filesystem or home root."
    }

    $config = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
    $browserRoots = if ($IsWindows) {
        @((Join-Path $env:LOCALAPPDATA 'Google/Chrome/User Data'), (Join-Path $env:LOCALAPPDATA 'Chromium/User Data'))
    } else {
        @((Join-Path $config 'chromium'), (Join-Path $config 'google-chrome'), (Join-Path $HOME '.mozilla/firefox'))
    }
    $protected = @(
        Get-PlaywrightMcpRealEdgeProfileRoot
        $browserRoots
        $env:ECC_SENSITIVE_STORAGE_ROOT
        $env:OneDrive
        $env:OneDriveCommercial
        $env:OneDriveConsumer
    )
    foreach ($path in ($protected | Where-Object { $_ })) {
        $safe = (Get-EccFullPath $path).TrimEnd($separator)
        if ($full.Equals($safe, $comparison) -or $full.StartsWith($safe + $separator, $comparison) -or
            $safe.StartsWith($full + $separator, $comparison)) {
            throw "PROFILE SAFETY: '$full' overlaps a protected directory ('$safe')."
        }
    }

    $candidate = $full
    while ($candidate -and $candidate -cne $root) {
        $item = Get-Item -LiteralPath $candidate -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "PROFILE SAFETY: '$candidate' is a symbolic link or reparse point."
        }
        $candidate = [IO.Path]::GetDirectoryName($candidate)
    }

    return $full
}

# ---------------------------------------------------------------------------
# Build the stdio launch wrapper
# ---------------------------------------------------------------------------

# Returns the fully-formed stdio wrapper command for the Playwright MCP server,
# after ensuring the pinned package is installed offline and validating its source offline.
# It writes the selected browser/profile settings and returns the platform launcher.
#
#   -PackageVersion   Pinned npm version for @playwright/mcp (default = pinned constant).
#   -Browser          Playwright browser channel (default 'msedge').
#   -ExecutablePath   Optional explicit browser exe (quoted safely inside the wrapper).
#   -UserDataDir      Optional persistent profile dir. Supplying it opts out of the isolated
#                     default and is checked by Assert-PlaywrightMcpProfileSafe.
#   -Isolated         Explicitly request the default in-memory isolated profile.
#   -UsePersistentManagedProfile
#                     Opt out of isolation and let Playwright create its disk-backed managed
#                     profile. This legacy mode can be locked by another MCP process.
#   -OutputDir        Directory the MCP writes screenshots/traces/sessions to. Defaults to the
#                     project-local, git-ignored 'tmp' folder so transient artifacts never land
#                     next to source or get committed.
#   -SkipSourceValidation  Skip the offline Microsoft-ownership check (NOT recommended).
function Get-PlaywrightMcpArg {
    [CmdletBinding()]
    param(
        [ValidatePattern('^\d+\.\d+\.\d+$')]
        [string]$PackageVersion = $script:PlaywrightMcpDefaultVersion,
        [ValidateSet('msedge', 'chromium', 'chrome', 'firefox', 'webkit')]
        [string]$Browser = $(if ($IsWindows) { 'msedge' } else { 'chromium' }),
        [string]$ExecutablePath,
        [string]$UserDataDir,
        [switch]$Isolated,
        [switch]$Headless,
        [switch]$UsePersistentManagedProfile,
        [string]$OutputDir = $script:PlaywrightMcpOutputDir,
        [switch]$SkipSourceValidation
    )

    # 1. Node.js must be present (runs the installed cli.js).
    [void](Test-PlaywrightMcpNode)

    # 2. Report the npm feed (warn only; never rewrite user config).
    [void](Test-PlaywrightMcpNpmFeed)

    # 3. Ensure the pinned package is available. An administrator may disable
    #    external package access; callers must validate that policy separately.
    $state = Test-PlaywrightMcpInstalled
    if (-not $state.Installed -or $state.Version -ne $PackageVersion) {
        throw "Playwright MCP $PackageVersion is unavailable. Run Install-PlaywrightMcp.ps1 first."
    }

    # 4. Validate the INSTALLED package is the official Microsoft one - offline, no network.
    if (-not $SkipSourceValidation) {
        [void](Assert-PlaywrightMcpInstalledIsMicrosoft)
    }

    # 5. Edge sanity check (only when driving msedge and not overriding the exe).
    if ($Browser -eq 'msedge' -and -not $ExecutablePath) {
        [void](Get-PlaywrightMcpEdgePath)
    }

    # Assemble the cli.js arguments.
    $pkgArgs = @("--browser=$Browser")
    if ($Headless) { $pkgArgs += '--headless' }

    # Resolve + ensure the output directory (screenshots/traces/sessions go here, never next to
    # source). Default is the project-local git-ignored 'tmp' folder.
    if (Test-EccStringBlank $OutputDir) { $OutputDir = $script:PlaywrightMcpOutputDir }
    $outputForWrapper = Get-EccFullPath $OutputDir
    New-EccDirectory $outputForWrapper

    $exeForWrapper = $null
    if ($ExecutablePath) {
        if (-not (Test-EccFilePath $ExecutablePath)) {
            throw "The supplied -ExecutablePath '$ExecutablePath' does not exist."
        }
        $exeForWrapper = (Get-Item -LiteralPath $ExecutablePath).FullName
    }

    $profileModeCount = @(
        [bool]$Isolated
        [bool]$UsePersistentManagedProfile
        -not (Test-EccStringBlank $UserDataDir)
    ).Where({ $_ }).Count
    if ($profileModeCount -gt 1) {
        throw "Choose only one browser profile mode: -Isolated, -UsePersistentManagedProfile, or -UserDataDir."
    }

    $userDataForWrapper = $null
    if (-not $UsePersistentManagedProfile -and (Test-EccStringBlank $UserDataDir)) {
        $pkgArgs += '--isolated'
    }
    elseif ($UserDataDir) {
        $safeDir = Assert-PlaywrightMcpProfileSafe -UserDataDir $UserDataDir
        New-EccDirectory $safeDir
        $userDataForWrapper = $safeDir
    }

    if ($exeForWrapper) { $pkgArgs += "--executable-path=$exeForWrapper" }
    if ($userDataForWrapper) { $pkgArgs += "--user-data-dir=$userDataForWrapper" }
    $pkgArgs += "--output-dir=$outputForWrapper"
    $settings = @{
        PackageVersion = $PackageVersion
        OutputDir = $outputForWrapper
        Arguments = $pkgArgs
    }
    $settingsPath = Join-EccPath $script:PlaywrightMcpInstallDir 'launcher.json'
    Write-EccJsonFile -Path $settingsPath -Value $settings -Atomic

    return $script:PlaywrightMcpWrapperPath
}

Export-ModuleMember -Function @(
    'Test-PlaywrightMcpNode',
    'Test-PlaywrightMcpNpmFeed',
    'Assert-PlaywrightMcpPackageIsMicrosoft',
    'Assert-PlaywrightMcpInstalledIsMicrosoft',
    'Test-PlaywrightMcpInstalled',
    'Install-PlaywrightMcpPackage',
    'Get-PlaywrightMcpCliPath',
    'Get-PlaywrightMcpWrapperPath',
    'Get-PlaywrightMcpSplashInitPagePath',
    'Get-PlaywrightMcpSplashTemplatePath',
    'Get-PlaywrightMcpOutputDir',
    'Get-PlaywrightMcpDefaultVersion',
    'Get-PlaywrightMcpResources',
    'Get-PlaywrightMcpEdgePath',
    'Test-PlaywrightMcpEdge',
    'Install-PlaywrightMcpEdge',
    'Get-PlaywrightMcpRealEdgeProfileRoot',
    'Assert-PlaywrightMcpProfileSafe',
    'Get-PlaywrightMcpArg'
)
