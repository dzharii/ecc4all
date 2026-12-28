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
# JavaScript runtime resolution (Node.js / Bun)
# ---------------------------------------------------------------------------

# Minimum supported runtime versions:
#   * Node.js 20+ (modern LTS floor; Node 18 is end-of-life).
#   * Bun 1.4.0+ (required on Windows for Playwright Chromium launch pipes/sockets;
#     earlier Bun 1.x releases hang when launching Chromium on Windows, fixed in
#     oven-sh/bun#15679 / PR #31829).
$script:PlaywrightMcpMinNodeMajor = 20
$script:PlaywrightMcpMinBunVersion = [version]'1.4.0'

# Locates Bun on PATH first, then checks the standard per-user install location.
# MCP hosts (such as Codex, Antigravity, or Windows launchers) sometimes spawn
# stdio servers with a reduced PATH that omits ~/.bun/bin.
function Find-PlaywrightMcpBunPath {
    param()

    $command = Find-EccCommand -Name bun -Application
    if ($null -ne $command) {
        return $command.Source
    }

    if (-not (Test-EccStringBlank $HOME)) {
        $bunExecutable = if ($IsWindows) { 'bun.exe' } else { 'bun' }
        $fallback = Join-EccPath $HOME '.bun' 'bin' $bunExecutable
        if (Test-EccFilePath $fallback) {
            return $fallback
        }
    }

    return $null
}

# Probes Node.js (and optionally npm/npx) without throwing. On managed Windows
# workstations governed by AppLocker or Windows Defender Application Control
# (WDAC), node.exe may still exist on PATH while OS policy blocks execution;
# catching probe failures lets 'auto' mode fall back cleanly to Bun.
function Test-PlaywrightMcpNodeCandidate {
    param(
        [switch] $RequirePackageManager,
        [switch] $RequireNpx
    )

    $node = Find-EccCommand -Name node -Application
    if ($null -eq $node) {
        return @{
            Available = $false
            Reason = "Node.js was not found on PATH. Playwright MCP requires Node.js $script:PlaywrightMcpMinNodeMajor+ or Bun $script:PlaywrightMcpMinBunVersion+."
        }
    }

    try {
        $nodeProbe = Invoke-EccNativeCommand -Command $node.Source -Arguments @('--version')
    }
    catch {
        return @{
            Available = $false
            Reason = "Node.js at '$($node.Source)' could not be executed (it may be blocked by system policy): $($_.Exception.Message)"
        }
    }

    $nodeVersion = Get-EccFirstNonBlankLine $nodeProbe.Output
    if ($nodeProbe.ExitCode -ne 0) {
        return @{
            Available = $false
            Reason = "Node.js at '$($node.Source)' failed version check (exit $($nodeProbe.ExitCode))."
        }
    }
    if ($nodeVersion -notmatch '^v(\d+)\.' -or [int]$Matches[1] -lt $script:PlaywrightMcpMinNodeMajor) {
        return @{
            Available = $false
            Reason = "Playwright MCP requires Node.js $script:PlaywrightMcpMinNodeMajor or later (found '$nodeVersion')."
        }
    }

    $npm = Find-EccCommand -Name npm
    $npx = Find-EccCommand -Name npx
    if ($RequirePackageManager -and $null -eq $npm) {
        return @{
            Available = $false
            Reason = 'npm was not found on PATH even though Node.js is present. Reinstall Node.js so that npm is available.'
        }
    }
    if ($RequireNpx -and ($null -eq $npx -or $null -eq $npm)) {
        return @{
            Available = $false
            Reason = 'npm or npx was not found on PATH even though Node.js is present. Reinstall Node.js so that npx is available.'
        }
    }

    $npxVersion = $null
    if ($RequireNpx -and $null -ne $npx) {
        try {
            $npxProbe = Invoke-EccNativeCommand -Command 'npx' -Arguments @('--version')
        }
        catch {
            return @{
                Available = $false
                Reason = "npx could not be executed: $($_.Exception.Message)"
            }
        }
        $npxVersion = Get-EccFirstNonBlankLine $npxProbe.Output
        if ($npxProbe.ExitCode -ne 0) {
            return @{
                Available = $false
                Reason = 'npx --version failed.'
            }
        }
    }

    return @{
        Available = $true
        Runtime = 'node'
        ExecutablePath = $node.Source
        Version = $nodeVersion
        PackageManager = 'npm'
        PackageManagerPath = if ($null -ne $npm) { $npm.Source } else { $null }
        NpxPath = if ($null -ne $npx) { $npx.Source } else { $null }
        NpxVersion = $npxVersion
    }
}

# Probes Bun without throwing and enforces the 1.4.0+ floor needed for Windows
# Playwright Chromium support.
function Test-PlaywrightMcpBunCandidate {
    param()

    $bunPath = Find-PlaywrightMcpBunPath
    if (Test-EccStringBlank $bunPath) {
        return @{
            Available = $false
            Reason = "Bun was not found on PATH or under ~/.bun/bin. Install Bun $script:PlaywrightMcpMinBunVersion or later."
        }
    }

    try {
        $bunProbe = Invoke-EccNativeCommand -Command $bunPath -Arguments @('--version')
    }
    catch {
        return @{
            Available = $false
            Reason = "Bun at '$bunPath' could not be executed: $($_.Exception.Message)"
        }
    }

    $bunVersionText = Get-EccFirstNonBlankLine $bunProbe.Output
    if ($bunProbe.ExitCode -ne 0) {
        return @{
            Available = $false
            Reason = "Bun at '$bunPath' failed version check (exit $($bunProbe.ExitCode))."
        }
    }

    if ($bunVersionText -notmatch '^(\d+)\.(\d+)\.(\d+)') {
        return @{
            Available = $false
            Reason = "Could not parse Bun version from '$bunVersionText'."
        }
    }

    $parsedVersion = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
    if ($parsedVersion -lt $script:PlaywrightMcpMinBunVersion) {
        return @{
            Available = $false
            Reason = "Playwright MCP requires Bun $script:PlaywrightMcpMinBunVersion or later for Windows Chromium compatibility (found '$bunVersionText'). Run 'bun upgrade'."
        }
    }

    return @{
        Available = $true
        Runtime = 'bun'
        ExecutablePath = $bunPath
        Version = $bunVersionText
        PackageManager = 'bun'
        PackageManagerPath = $bunPath
    }
}

# Resolves the JavaScript runtime (Node.js or Bun) from ECC_JAVASCRIPT_RUNTIME
# (or an explicit -Preference override). Exists so Playwright MCP continues to
# install, validate, and run on workstations where Node.js is disabled by
# security policy (AppLocker/WDAC) by switching to or falling back to Bun 1.4+.
function Resolve-PlaywrightMcpJsRuntime {
    param(
        [string] $Preference,
        [switch] $RequirePackageManager
    )

    $effectivePreference = $Preference
    if (Test-EccStringBlank $effectivePreference) {
        $effectivePreference = $env:ECC_JAVASCRIPT_RUNTIME
    }
    if (Test-EccStringBlank $effectivePreference) {
        $effectivePreference = 'auto'
    }
    $effectivePreference = $effectivePreference.Trim().ToLowerInvariant()

    if ($effectivePreference -notin @('auto', 'node', 'bun')) {
        throw "Unsupported JavaScript runtime preference '$effectivePreference'. Allowed values: auto, node, bun."
    }

    if ($effectivePreference -eq 'node') {
        $nodeResult = Test-PlaywrightMcpNodeCandidate -RequirePackageManager:$RequirePackageManager
        if (-not $nodeResult.Available) {
            throw $nodeResult.Reason
        }
        return @{
            Runtime = $nodeResult.Runtime
            ExecutablePath = $nodeResult.ExecutablePath
            Version = $nodeResult.Version
            PackageManager = $nodeResult.PackageManager
            PackageManagerPath = $nodeResult.PackageManagerPath
        }
    }

    if ($effectivePreference -eq 'bun') {
        # Strict 'bun' mode intentionally never probes or executes node, npm, or npx.
        $bunResult = Test-PlaywrightMcpBunCandidate
        if (-not $bunResult.Available) {
            throw $bunResult.Reason
        }
        return @{
            Runtime = $bunResult.Runtime
            ExecutablePath = $bunResult.ExecutablePath
            Version = $bunResult.Version
            PackageManager = $bunResult.PackageManager
            PackageManagerPath = $bunResult.PackageManagerPath
        }
    }

    # 'auto': prefer Node.js 20+ when runnable; fall back to Bun 1.4+ when Node.js
    # is absent, outdated, or blocked from executing.
    $nodeCandidate = Test-PlaywrightMcpNodeCandidate -RequirePackageManager:$RequirePackageManager
    if ($nodeCandidate.Available) {
        return @{
            Runtime = $nodeCandidate.Runtime
            ExecutablePath = $nodeCandidate.ExecutablePath
            Version = $nodeCandidate.Version
            PackageManager = $nodeCandidate.PackageManager
            PackageManagerPath = $nodeCandidate.PackageManagerPath
        }
    }

    $bunCandidate = Test-PlaywrightMcpBunCandidate
    if ($bunCandidate.Available) {
        return @{
            Runtime = $bunCandidate.Runtime
            ExecutablePath = $bunCandidate.ExecutablePath
            Version = $bunCandidate.Version
            PackageManager = $bunCandidate.PackageManager
            PackageManagerPath = $bunCandidate.PackageManagerPath
        }
    }

    throw "No supported JavaScript runtime is available. Node.js check: $($nodeCandidate.Reason) Bun check: $($bunCandidate.Reason)"
}

# Confirms Node.js (and its bundled npm/npx) are on PATH. Retained for backward
# compatibility with existing callers and tests; new code should call
# Resolve-PlaywrightMcpJsRuntime so Bun fallback and ECC_JAVASCRIPT_RUNTIME apply.
function Test-PlaywrightMcpNode {
    [CmdletBinding()]
    param()

    $nodeResult = Test-PlaywrightMcpNodeCandidate -RequirePackageManager -RequireNpx
    if (-not $nodeResult.Available) {
        throw $nodeResult.Reason
    }

    return [pscustomobject]@{
        NodePath    = $nodeResult.ExecutablePath
        NodeVersion = $nodeResult.Version
        NpxPath     = $nodeResult.NpxPath
        NpxVersion  = $nodeResult.NpxVersion
    }
}

# ---------------------------------------------------------------------------
# npm feed (registry) check
# ---------------------------------------------------------------------------

# Reports the active npm_config_registry environment variable when set (empty if unset).
function Get-PlaywrightMcpActiveNpmRegistry {
    param()

    if (-not (Test-EccStringBlank $env:npm_config_registry)) {
        return $env:npm_config_registry.Trim()
    }
    if (-not (Test-EccStringBlank $env:NPM_CONFIG_REGISTRY)) {
        return $env:NPM_CONFIG_REGISTRY.Trim()
    }
    return ''
}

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

    $runtime = Resolve-PlaywrightMcpJsRuntime -RequirePackageManager
    $spec = "$script:PlaywrightMcpPackageName@$PackageVersion"
    $activeRegistry = Get-PlaywrightMcpActiveNpmRegistry
    if (-not (Test-EccStringBlank $activeRegistry)) {
        Write-Host "[playwright-mcp] Using npm_config_registry: $activeRegistry"
    }

    # Both npm and Bun honor the standard npm_config_registry environment variable
    # (exported at ECC startup when ecc.javascript.npm.registry is configured) as well
    # as user npm/Bun config, so no custom --registry flag is passed here.
    if ($runtime.Runtime -eq 'bun') {
        $rawJsonResult = Invoke-EccNativeCommand -Command $runtime.ExecutablePath -Arguments @(
            'info', $spec, '--json'
        )
    }
    else {
        $rawJsonResult = Invoke-EccNativeCommand -Command 'npm' -Arguments @(
            'view', $spec, 'author.name', 'author', 'repository.url', 'name', 'version',
            '--loglevel=error', '--json'
        )
    }
    $rawJson = $rawJsonResult.Output | Out-String
    if ($rawJsonResult.ExitCode -ne 0 -or (Test-EccStringBlank $rawJson)) {
        $toolName = if ($runtime.Runtime -eq 'bun') { 'bun info' } else { 'npm view' }
        $registryContext = if (-not (Test-EccStringBlank $activeRegistry)) { " (npm_config_registry='$activeRegistry')" } else { '' }
        throw "Could not read package metadata for '$spec'$registryContext ($toolName failed). Refusing to load Playwright MCP without validating its source. Output: $rawJson"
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

    $runtime = Resolve-PlaywrightMcpJsRuntime
    $discoveryScript = Join-EccPath $PSScriptRoot 'tools' 'discover-playwright-resources.js'
    $result = Invoke-EccNativeCommand -Command $runtime.ExecutablePath -Arguments @($discoveryScript, $InstallDir)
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

# Installs (or reinstalls) the pinned package into the project-local .mcp\ folder
# without modifying global npm/Bun config, then validates the result offline.
# Registry selection is delegated to standard npm_config_registry / user config so
# organizational proxies apply uniformly across npm and Bun.
function Install-PlaywrightMcpPackage {
    [CmdletBinding()]
    param(
        [ValidatePattern('^\d+\.\d+\.\d+$')]
        [string]$PackageVersion = $script:PlaywrightMcpDefaultVersion,
        [switch]$Force
    )

    $runtime = Resolve-PlaywrightMcpJsRuntime -RequirePackageManager

    $state = Test-PlaywrightMcpInstalled
    if ($state.Installed -and $state.Version -eq $PackageVersion -and -not $Force) {
        Write-Host "[playwright-mcp] Already installed: $($script:PlaywrightMcpPackageName)@$($state.Version) (offline-ready)."
        return (Assert-PlaywrightMcpInstalledIsMicrosoft)
    }

    New-EccDirectory $script:PlaywrightMcpInstallDir

    $spec = "$script:PlaywrightMcpPackageName@$PackageVersion"
    $installDir = $script:PlaywrightMcpInstallDir
    $activeRegistry = Get-PlaywrightMcpActiveNpmRegistry
    $registryContext = if (-not (Test-EccStringBlank $activeRegistry)) { " (npm_config_registry='$activeRegistry')" } else { '' }
    Write-Host "[playwright-mcp] Installing $spec via $($runtime.PackageManager)$registryContext ..."

    # Remove any legacy generated .mcp/.npmrc so a stale pinned registry file cannot
    # interfere with the user's npm/Bun configuration or npm_config_registry.
    Remove-EccPathIfExists (Join-EccPath $installDir '.npmrc')

    if ($runtime.Runtime -eq 'bun') {
        # Ensure a minimal local manifest exists in .mcp/ so 'bun add --cwd' installs
        # deterministically into .mcp/node_modules. Bun reads npm_config_registry natively.
        $packageJsonPath = Join-EccPath $installDir 'package.json'
        if (-not (Test-EccFilePath $packageJsonPath)) {
            Write-EccTextFile -Path $packageJsonPath -Content "{`"private`":true}`n"
        }
        $bunExe = $runtime.ExecutablePath
        & $bunExe add --cwd $installDir --exact --ignore-scripts $spec 2>&1 |
            ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) {
            throw "bun add of '$spec'$registryContext failed (exit $LASTEXITCODE). Confirm your configured npm registry is reachable."
        }
    }
    else {
        # Plain locals: npm.ps1 re-parses+Invoke-Expressions the arg text, so $script:-qualified
        # variables would rebind to npm.ps1's scope and be unset. Locals resolve via dynamic scope.
        & npm install --prefix $installDir $spec --ignore-scripts --no-audit --no-fund 2>&1 |
            ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) {
            throw "npm install of '$spec'$registryContext failed (exit $LASTEXITCODE). Confirm your configured npm registry is reachable."
        }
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
# OFFICIAL MICROSOFT Edge through winget (id 'Microsoft.Edge', published by Microsoft) rather
# than a third-party or ad-hoc download. Returns the same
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

    # 1. A supported JavaScript runtime (Node.js 20+ or Bun 1.4+) must be available.
    $runtime = Resolve-PlaywrightMcpJsRuntime

    # 2. Report the npm feed when using Node.js (warn only; never rewrite user config).
    # Under Bun, skip invoking npm so strict Bun mode never touches node/npm.
    if ($runtime.Runtime -eq 'node') {
        [void](Test-PlaywrightMcpNpmFeed)
    }

    # 3. Ensure the pinned package is available.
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
    'Resolve-PlaywrightMcpJsRuntime',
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
