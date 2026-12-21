#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
    Install, validate, and configure the official Playwright MCP server
    (@playwright/mcp), then print the ready-to-use stdio wrapper command.

.DESCRIPTION
    This is the one-shot setup entry point for the my-playwright-mcp project. It performs, in
    order:

      1. Node.js / npx presence check (optionally installs Node.js via winget when missing).
      2. npm registry report (warns only, never rewrites npm).
      3. Online source validation: refuses to proceed unless
         @playwright/mcp is the official Microsoft-published package (author Microsoft + source
         github.com/microsoft/playwright-mcp).
      4. Microsoft Edge support: ensures the browser Playwright's --browser=msedge channel drives
         is installed. BY DEFAULT it installs the official Microsoft Edge via winget (Microsoft.Edge)
         when missing. Use
         -SkipEdgeInstall to only check without installing.
      5. Pre-install the pinned version into .mcp using the configured public registry, then
         validate the INSTALLED bytes are Microsoft (offline). This is what makes session startup
         do zero network I/O (no @latest resolution, no download, no blocked public registry URL).
      6. Prints the generated launch wrapper path for the user's MCP runtime.

    All heavy lifting lives in PlaywrightMcpLauncher.psm1 (imported below) so this script and
    vibe.ps1 share the same validated logic.

.PARAMETER PackageVersion
    Pinned npm version for @playwright/mcp. Session startup never resolves @latest.

.PARAMETER InstallNodeIfMissing
    When Node.js is not found, install it via 'winget install OpenJS.NodeJS.LTS' (official,
    Microsoft-distributed winget package). A terminal restart is then required.

.PARAMETER SkipEdgeInstall
    Only CHECK for Microsoft Edge instead of installing it. By default, when Edge is missing,
    the official Microsoft Edge (winget id 'Microsoft.Edge') is installed automatically.

.PARAMETER Force
    Reinstall the pinned package even if it is already present offline.

.PARAMETER Isolated
    Explicitly request the default in-memory isolated browser profile.

.PARAMETER Browser
    Playwright browser engine or channel to prepare. The platform default is Microsoft Edge on
    Windows and Chromium on Linux.

.PARAMETER UsePersistentManagedProfile
    Opt out of the isolated default and let Playwright use its disk-backed managed profile.
    This legacy mode can be locked when another MCP process remains alive.

.PARAMETER UserDataDir
    Opt in to a persistent, DEDICATED browser profile directory. It is rubber-duck-checked to
    never be the real Edge profile / a system path / OneDrive. Supplying this opts out of the
    isolated default.

.EXAMPLE
    ./Install-PlaywrightMcp.ps1

.EXAMPLE
    ./Install-PlaywrightMcp.ps1 -InstallNodeIfMissing -Force
#>
[CmdletBinding()]
param(
    [string]$PackageVersion,
    [ValidateSet('msedge', 'chromium', 'chrome', 'firefox', 'webkit')]
    [string]$Browser = $(if ($IsWindows) { 'msedge' } else { 'chromium' }),
    [switch]$InstallNodeIfMissing,
    [switch]$SkipEdgeInstall,
    [string]$ExecutablePath,
    [switch]$Headless,
    [switch]$Force,
    [switch]$Isolated,
    [switch]$UsePersistentManagedProfile,
    [string]$UserDataDir
)

$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force
$ThisScriptFolderPath = Get-EccParentPath $MyInvocation.MyCommand.Definition
Import-Module -Name (Join-Path $ThisScriptFolderPath 'PlaywrightMcpLauncher.psm1') -Force
Import-Module -Name (Join-Path $ThisScriptFolderPath '../../eccbin/lib-ecc-std.psm1') -Force

$profileModeCount = @(
    [bool]$Isolated
    [bool]$UsePersistentManagedProfile
    -not (Test-EccStringBlank $UserDataDir)
).Where({ $_ }).Count
if ($profileModeCount -gt 1) {
    throw "Choose only one browser profile mode: -Isolated, -UsePersistentManagedProfile, or -UserDataDir."
}

# Resolve the pinned default version when the caller did not specify one, so every downstream
# call uses the same explicit version (passing an empty string would break the '@version' spec).
if (Test-EccStringBlank $PackageVersion) {
    $PackageVersion = Get-PlaywrightMcpDefaultVersion
}

function Write-Step { param([string]$Text) Write-Host "`n==> $Text" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Text) Write-Host "    [ok] $Text" -ForegroundColor Green }
function Write-Info { param([string]$Text) Write-Host "    $Text" -ForegroundColor Gray }

Write-Host "Playwright MCP setup (official Microsoft @playwright/mcp)" -ForegroundColor White -BackgroundColor DarkBlue

# --- 1. Node.js / npx ------------------------------------------------------
Write-Step "Checking Node.js and npx"
try {
    $node = Test-PlaywrightMcpNode
    Write-Ok "Node.js $($node.NodeVersion) at $($node.NodePath)"
    Write-Ok "npx $($node.NpxVersion) at $($node.NpxPath)"
}
catch {
    if ($IsWindows -and $InstallNodeIfMissing -and (Test-EccCommandAvailable -Name winget -Application)) {
        Write-Info "Node.js missing - installing official OpenJS.NodeJS.LTS via winget..."
        & winget install --id OpenJS.NodeJS.LTS --source winget --accept-source-agreements --accept-package-agreements
        Assert-EccExitCode -ExitCode $LASTEXITCODE -Message 'winget could not install Node.js.'
        Write-Host "Node.js was installed. RESTART this terminal, then re-run this script." -ForegroundColor Yellow
        exit 0
    }
    throw
}

# --- 2. npm feed -----------------------------------------------------------
Write-Step "Checking npm registry (feed)"
$feed = Test-PlaywrightMcpNpmFeed
if ($feed.Configured) {
    Write-Info "npm registry: $($feed.Registry)"
}

# --- 3. SOURCE VALIDATION --------------------------------------------------
Write-Step "Validating @playwright/mcp is the official Microsoft package"
$src = Assert-PlaywrightMcpPackageIsMicrosoft -PackageVersion $PackageVersion
Write-Ok "Author: $($src.Author)"
Write-Ok "Source repo: $($src.Repository)"
Write-Ok "Confirmed official Microsoft package (not a fork / typosquat)."

# --- 4. Microsoft Edge -----------------------------------------------------
if ($IsWindows -and -not $ExecutablePath -and $SkipEdgeInstall) {
    $edge = Get-PlaywrightMcpEdgePath
    Write-Ok "Edge: $edge"
}
elseif ($IsWindows -and -not $ExecutablePath) {
    # Edge support is ensured BY DEFAULT: if the browser Playwright's --browser=msedge channel
    # drives is missing, install the OFFICIAL Microsoft Edge via winget (Microsoft.Edge). On
    # managed devices Edge is normally already present, so this is a fast no-op.
    $edgeInfo = Install-PlaywrightMcpEdge -InstallIfMissing
    Write-Ok "Edge: $($edgeInfo.Path)$(if ($edgeInfo.Version) { " (v$($edgeInfo.Version))" })"
}

# --- 5. Pre-install the pinned package ------------------------------------
Write-Step "Pre-installing pinned $($src.Package)@$PackageVersion"
$installed = Install-PlaywrightMcpPackage -PackageVersion $PackageVersion -Force:$Force
Write-Ok "Installed + offline-validated: $($installed.Package)@$($installed.Version)"
Write-Info "Location: $((Test-PlaywrightMcpInstalled).InstallDir)"
Write-Info "Session startup now performs ZERO network I/O (no @latest resolution, no download)."

if ($IsLinux -and -not $ExecutablePath -and $Browser -in @('chromium', 'firefox', 'webkit')) {
    Write-Step "Installing Playwright $Browser"
    $playwrightCli = Join-EccPath $ThisScriptFolderPath '.mcp' 'node_modules' 'playwright' 'cli.js'
    & node $playwrightCli install $Browser
    Assert-EccExitCode -ExitCode $LASTEXITCODE -Message "$Browser installation failed."
}

# --- 6. Emit the launch command -------------------------------------------
Write-Step "Composing the Playwright MCP stdio wrapper"
$argParams = @{
    PackageVersion = $PackageVersion
    Browser = $Browser
    Headless = $Headless
}
if ($ExecutablePath) { $argParams.ExecutablePath = $ExecutablePath }
if ($Isolated)                    { $argParams['Isolated'] = $true }
elseif ($UsePersistentManagedProfile) { $argParams['UsePersistentManagedProfile'] = $true }
elseif ($UserDataDir)             { $argParams['UserDataDir'] = $UserDataDir }
$mcpArg = Get-PlaywrightMcpArg @argParams

Write-Host "`nReady. Configure this stdio command in your MCP runtime:" -ForegroundColor White
Write-Host "    $mcpArg" -ForegroundColor Yellow
Write-Host "`nThe real Microsoft Edge profile is never used; Playwright uses an in-memory isolated profile by default." -ForegroundColor Gray

# Return the command on the pipeline for scripted callers.
$mcpArg
