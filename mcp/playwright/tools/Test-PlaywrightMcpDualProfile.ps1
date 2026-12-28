#!/usr/bin/env pwsh
#requires -Version 7.0
param(
    [Parameter(Mandatory)]
    [string] $SandboxRootPath,

    [switch] $RunBrowser,

    [ValidateSet('chromium', 'firefox', 'msedge', 'chrome', 'webkit')]
    [string] $Browser = 'chromium'
)

$ErrorActionPreference = 'Stop'
$componentRoot = Split-Path $PSScriptRoot -Parent
$repositoryRoot = Split-Path (Split-Path $componentRoot -Parent) -Parent
Import-Module (Join-Path $componentRoot 'PlaywrightMcpEcc.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path $componentRoot 'PlaywrightMcpPool.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path $componentRoot '../../eccbin/lib-ecc-std.psm1') -Force
[void](Assert-PlaywrightMcpInstalledIsMicrosoft)
$jsRuntime = Resolve-PlaywrightMcpJsRuntime
$sandbox = Assert-PlaywrightMcpProfileSafe -UserDataDir $SandboxRootPath
if ((Test-EccDirectoryPath $sandbox) -or (Test-EccFilePath $sandbox)) {
    throw 'Dual-profile tests require a fresh, nonexistent -SandboxRootPath.'
}
$runtimeParameters = @{
    ConfiguredRoot = Join-Path $sandbox 'runtime'
    RepositoryRoot = $repositoryRoot
}
$runtime = Resolve-PlaywrightMcpRuntimeRoot @runtimeParameters
$oldEnvironment = @{}
foreach ($entry in Get-ChildItem Env:) {
    if ($entry.Name -like 'ECC_MCP_PLAYWRIGHT_*' -or $entry.Name -like 'ECC_AGENT_*' -or $entry.Name -eq 'ECC_JAVASCRIPT_RUNTIME') {
        $oldEnvironment[$entry.Name] = $entry.Value
    }
}
$launch = $null
try {
    New-EccDirectory $sandbox
    $profile = Join-Path $sandbox 'settings'
    New-EccDirectory $profile
    $settings = @"
@{
    'ecc.mcp.playwright.enabled' = `$true
    'ecc.mcp.playwright.browser.default' = '$Browser'
    'ecc.mcp.playwright.profile.mode' = 'persistent'
    'ecc.mcp.playwright.headless' = `$true
    'ecc.mcp.playwright.private.enabled' = `$true
    'ecc.mcp.playwright.pool.max-instances' = 2
    'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
}
"@
    Write-EccTextFile -Path (Join-Path $profile 'ecc.user.settings.ps1') -Content $settings
    $launchParameters = @{
        UserProfilePath = $profile
        RepositoryRoot = $repositoryRoot
        Provider = 'copilot'
        OwnerProcessId = $PID
    }
    $launch = Initialize-PlaywrightMcpEccLaunch @launchParameters
    $configurationPath = Join-Path $sandbox 'servers.json'
    Write-EccTextFile -Path $configurationPath -Content $launch.arguments[1]
    $arguments = @(
        (Join-Path $PSScriptRoot 'mcp-dual-profile-client.js'),
        '--config', $configurationPath,
        '--manager', (Join-Path $componentRoot 'Manage-PlaywrightMcp.ps1'),
        '--pwsh', (Get-Command pwsh -CommandType Application).Source
    )
    if ($RunBrowser) { $arguments += '--run-browser' }
    & $jsRuntime.ExecutablePath @arguments
    Assert-EccExitCode -ExitCode $LASTEXITCODE -Message 'Dual-profile MCP test failed.'
}
finally {
    $canRemove = $null -eq $launch
    if ($null -ne $launch) {
        $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $runtime -SessionId $launch.sessionId
        $canRemove = $status.running -eq 0 -and $status.quarantinedRecords -eq 0
    }
    foreach ($entry in Get-ChildItem Env:) {
        if ($entry.Name -like 'ECC_MCP_PLAYWRIGHT_*' -or $entry.Name -like 'ECC_AGENT_*' -or $entry.Name -eq 'ECC_JAVASCRIPT_RUNTIME') {
            [Environment]::SetEnvironmentVariable($entry.Name, $null, 'Process')
        }
    }
    foreach ($entry in $oldEnvironment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($entry.Key, $entry.Value, 'Process')
    }
    if ($canRemove) {
        Remove-EccPathIfExists $sandbox -Recurse
    }
    else {
        throw "Dual-profile test resources remain tracked; preserved disposable runtime at $runtime."
    }
}
