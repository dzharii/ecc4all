#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
    Verifies the installed Playwright MCP package and optionally starts an isolated browser.
.PARAMETER HealthOnly
    Initialize the server and list tools without launching a browser.
.PARAMETER RunBrowser
    Navigate to the specified URLs with a fresh isolated browser profile.
.PARAMETER Headless
    Run the browser without a visible window.
.PARAMETER Url
    URLs to open in the disposable profile during the browser test.
.PARAMETER DisconnectWithoutClose
    Disconnect the MCP client without sending browser_close to verify supervisor cleanup.
#>
[CmdletBinding()]
param(
    [switch]$HealthOnly,
    [switch]$RunBrowser,
    [switch]$DisconnectWithoutClose,
    [switch]$Headless,
    [string[]]$Url = @('https://example.com')
)

$ErrorActionPreference = 'Stop'
if ($HealthOnly -and $RunBrowser) { throw 'Choose either -HealthOnly or -RunBrowser.' }
if ($DisconnectWithoutClose -and -not $RunBrowser) {
    throw '-DisconnectWithoutClose requires -RunBrowser.'
}
Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpLauncher.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force

$jsRuntime = Resolve-PlaywrightMcpJsRuntime
$installed = Test-PlaywrightMcpInstalled
if (-not $installed.Installed) { throw 'Run Install-PlaywrightMcp.ps1 first.' }
[void](Assert-PlaywrightMcpInstalledIsMicrosoft)
$wrapper = Get-PlaywrightMcpWrapperPath
$settingsPath = Join-EccPath $installed.InstallDir 'launcher.json'
if (-not (Test-EccFilePath $settingsPath) -or
    -not (Test-EccFilePath $wrapper)) {
    throw 'Launcher configuration is missing. Run Install-PlaywrightMcp.ps1 first.'
}
$settings = Read-EccJsonFile $settingsPath
if ($settings.PackageVersion -ne $installed.Version) {
    throw 'Launcher configuration and installed package versions differ. Run Install-PlaywrightMcp.ps1 again.'
}
Write-Host "Playwright MCP $($installed.Version) uses $($jsRuntime.Runtime) $($jsRuntime.Version) and launcher $wrapper"
if (-not $HealthOnly -and -not $RunBrowser) { return }

$client = Join-EccPath $PSScriptRoot 'tools' 'mcp-smoke-client.js'
$workDir = New-EccTemporaryDirectory -Prefix 'ecc-pw-smoke-'
Push-Location -LiteralPath $workDir
$oldEnvironment = @{}
foreach ($name in @(
    'ECC_MCP_PLAYWRIGHT_MANAGED',
    'ECC_AGENT_SESSION_ID',
    'ECC_AGENT_PROVIDER',
    'ECC_AGENT_OWNER_PROCESS_ID',
    'ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT',
    'ECC_MCP_PLAYWRIGHT_BROWSER',
    'ECC_MCP_PLAYWRIGHT_PROFILE_MODE',
    'ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY',
    'ECC_MCP_PLAYWRIGHT_HEADLESS',
    'ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS'
)) {
    $oldEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    $browserArg = @($settings.Arguments | Where-Object { $_ -like '--browser=*' }) |
        Select-Object -First 1
    $browser = if ($browserArg) { $browserArg.Substring('--browser='.Length) } else {
        if ($IsWindows) { 'msedge' } else { 'chromium' }
    }
    $environment = @{
        ECC_MCP_PLAYWRIGHT_MANAGED = 'true'
        ECC_AGENT_SESSION_ID = "smoke-$([guid]::NewGuid().ToString('N'))"
        ECC_AGENT_PROVIDER = 'smoke'
        ECC_AGENT_OWNER_PROCESS_ID = [string] $PID
        ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT = Join-EccPath $workDir 'runtime'
        ECC_MCP_PLAYWRIGHT_BROWSER = $browser
        ECC_MCP_PLAYWRIGHT_PROFILE_MODE = 'isolated'
        ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY = ''
        ECC_MCP_PLAYWRIGHT_HEADLESS = ([string] [bool] $Headless).ToLowerInvariant()
        ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS = '3600'
    }
    foreach ($entry in $environment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable([string] $entry.Key, [string] $entry.Value, 'Process')
    }

    $clientArgs = @($client, '--launcher', $wrapper)
    if ($HealthOnly) { $clientArgs += '--health-only' }
    else {
        if ($DisconnectWithoutClose) { $clientArgs += '--skip-browser-close' }
        foreach ($address in $Url) { $clientArgs += @('--url', $address) }
    }
    & $jsRuntime.ExecutablePath @clientArgs
    Assert-EccExitCode -ExitCode $LASTEXITCODE -Message 'Playwright MCP smoke test failed.'

    Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpPool.psm1') -Force -WarningAction SilentlyContinue
    Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force
    $statusParameters = @{
        RuntimeRoot = $environment.ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT
        SessionId = $environment.ECC_AGENT_SESSION_ID
    }
    $status = Get-PlaywrightMcpPoolStatus @statusParameters
    if ($status.running -ne 0) {
        throw "Playwright MCP smoke test left $($status.running) pool allocation(s)."
    }
}
finally {
    foreach ($entry in $oldEnvironment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable([string] $entry.Key, [string] $entry.Value, 'Process')
    }
    Pop-Location
    Remove-EccPathIfExists $workDir -Recurse
}
