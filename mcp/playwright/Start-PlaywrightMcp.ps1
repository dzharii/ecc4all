#!/usr/bin/env pwsh
#requires -Version 7.0
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpLauncher.psm1') -WarningAction SilentlyContinue
Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpPool.psm1') -WarningAction SilentlyContinue
Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force
$settingsPath = Join-EccPath $PSScriptRoot '.mcp' 'launcher.json'
if (-not (Test-EccFilePath $settingsPath)) {
    throw 'Run Install-PlaywrightMcp.ps1 before launching Playwright MCP.'
}

$settings = Read-EccJsonFile $settingsPath
$installed = Assert-PlaywrightMcpInstalledIsMicrosoft
if ($installed.Version -ne $settings.PackageVersion) {
    throw 'The installed package has changed. Run Install-PlaywrightMcp.ps1 again.'
}
$cli = Get-PlaywrightMcpCliPath
$serverArgs = @($settings.Arguments)
# Resolve Node.js or Bun from ECC_JAVASCRIPT_RUNTIME (default 'auto'). Because
# playwright-mcp-supervisor.js spawns @playwright/mcp/cli.js via process.execPath,
# launching the supervisor with the resolved runtime executes both processes under
# Node.js or Bun without reinstalling .mcp/.
$jsRuntime = Resolve-PlaywrightMcpJsRuntime

$repositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2
$runtimeParameters = @{
    ConfiguredRoot = $env:ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT
    RepositoryRoot = $repositoryRoot
}
$runtimeRoot = Resolve-PlaywrightMcpRuntimeRoot @runtimeParameters
$sessionId = $env:ECC_AGENT_SESSION_ID
if (Test-EccStringBlank $sessionId) {
    $sessionId = [guid]::NewGuid().ToString('N')
}
$provider = $env:ECC_AGENT_PROVIDER
if (Test-EccStringBlank $provider) {
    $provider = 'manual'
}
$ownerProcessId = $env:ECC_AGENT_OWNER_PROCESS_ID
if (Test-EccStringBlank $ownerProcessId) {
    $ownerProcessId = [string] $PID
}

$managedBrowser = $env:ECC_MCP_PLAYWRIGHT_BROWSER
$managedProfileMode = $env:ECC_MCP_PLAYWRIGHT_PROFILE_MODE
if ($env:ECC_MCP_PLAYWRIGHT_ROUTE -eq 'private' -and
    ($env:ECC_MCP_PLAYWRIGHT_MANAGED -ine 'true' -or
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED -ine 'true' -or
        $sessionId -ne $env:ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID -or
        $managedProfileMode -ne 'isolated' -or
        -not (Test-EccStringBlank $env:ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY) -or
        $env:ECC_MCP_PLAYWRIGHT_HEADLESS -ine 'false')) {
    throw 'The private Playwright route requires its own isolated, headed session with no persistent profile.'
}
if ($env:ECC_MCP_PLAYWRIGHT_MANAGED -ieq 'true') {
    if (Test-EccStringBlank $managedBrowser) {
        throw 'ECC_MCP_PLAYWRIGHT_BROWSER is required for managed Playwright launch.'
    }
    if ($managedProfileMode -notin @('isolated', 'persistent')) {
        throw "Managed Playwright refused profile mode '$managedProfileMode'."
    }

    $serverArgs = @($serverArgs | Where-Object {
        $_ -notmatch '^--(?:browser=|executable-path=|headless$|isolated$|user-data-dir=|output-dir=)'
    })
    $serverArgs += "--browser=$managedBrowser"
    if ($env:ECC_MCP_PLAYWRIGHT_HEADLESS -ieq 'true') {
        $serverArgs += '--headless'
    }
    if ($managedProfileMode -eq 'isolated') {
        $serverArgs += '--isolated'
    }
    else {
        $profileDirectory = Assert-PlaywrightMcpProfileSafe -UserDataDir $env:ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY
        New-EccDirectory $profileDirectory
        $serverArgs += "--user-data-dir=$profileDirectory"
    }
}
else {
    $managedBrowser = @(
        $serverArgs | Where-Object { $_ -like '--browser=*' } |
            ForEach-Object { $_.Substring(10) }
    ) | Select-Object -First 1
    if (Test-EccStringBlank $managedBrowser) {
        $managedBrowser = if ($IsWindows) { 'msedge' } else { 'chromium' }
    }
    $managedProfileMode = 'isolated'
    $configuredUserDataArg = @($serverArgs | Where-Object { $_ -like '--user-data-dir=*' }) |
        Select-Object -First 1
    if ($null -ne $configuredUserDataArg) {
        $managedProfileMode = 'persistent'
        $profileDirectory = $configuredUserDataArg.Substring('--user-data-dir='.Length)
        [Environment]::SetEnvironmentVariable(
            'ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY',
            $profileDirectory,
            'Process'
        )
    }
    elseif ($serverArgs -notcontains '--isolated') {
        $managedProfileMode = 'persistent'
        $profileDirectory = Join-EccPath $runtimeRoot 'profiles' $managedBrowser 'default'
        $profileDirectory = Assert-PlaywrightMcpProfileSafe -UserDataDir $profileDirectory
        New-EccDirectory $profileDirectory
        $serverArgs += "--user-data-dir=$profileDirectory"
        [Environment]::SetEnvironmentVariable(
            'ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY',
            $profileDirectory,
            'Process'
        )
    }
}

$sessionOutput = Join-EccPath $runtimeRoot 'sessions' $sessionId
$serverArgs = @($serverArgs | Where-Object { $_ -notlike '--output-dir=*' })
$serverArgs += "--output-dir=$sessionOutput"
$serverArgs += $args

$isHeadless = $env:ECC_MCP_PLAYWRIGHT_HEADLESS -ieq 'true' -or
    $serverArgs -contains '--headless'
$splashInitPage = if ($isHeadless) {
    ''
}
else {
    Get-PlaywrightMcpSplashInitPagePath
}
$splashTemplatePath = if ($isHeadless) {
    ''
}
else {
    Get-PlaywrightMcpSplashTemplatePath
}
$splashInitScriptPath = if ($isHeadless) {
    ''
}
else {
    Join-EccPath $sessionOutput 'ecc-splash-init-script.js'
}

if ($env:ECC_MCP_PLAYWRIGHT_ROUTE -eq 'private') {
    $unsafePrivateArguments = @($serverArgs | Where-Object {
        $_ -match '^--(?:user-data-dir|storage-state|config|cdp-endpoint|endpoint|extension|headless)(?:=|$)'
    })
    if ($serverArgs -notcontains '--isolated' -or $unsafePrivateArguments.Count -gt 0) {
        throw 'The private Playwright route refuses persistent profiles, restored authentication, external connections, configuration files, and headless mode.'
    }
    foreach ($name in @(
        'PLAYWRIGHT_MCP_CONFIG',
        'PLAYWRIGHT_MCP_USER_DATA_DIR',
        'PLAYWRIGHT_MCP_STORAGE_STATE',
        'PLAYWRIGHT_MCP_CDP_ENDPOINT',
        'PLAYWRIGHT_MCP_ENDPOINT',
        'PLAYWRIGHT_MCP_EXTENSION',
        'PLAYWRIGHT_MCP_HEADLESS',
        'PLAYWRIGHT_MCP_SHARED_BROWSER_CONTEXT'
    )) {
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
}
New-EccDirectory $sessionOutput

$environmentDefaults = @{
    ECC_MCP_PLAYWRIGHT_MANAGED = 'true'
    ECC_AGENT_SESSION_ID = $sessionId
    ECC_AGENT_PROVIDER = $provider
    ECC_AGENT_OWNER_PROCESS_ID = $ownerProcessId
    ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT = $runtimeRoot
    ECC_MCP_PLAYWRIGHT_BROWSER = $managedBrowser
    ECC_MCP_PLAYWRIGHT_PROFILE_MODE = $managedProfileMode
    ECC_MCP_PLAYWRIGHT_MAX_BROWSER_INSTANCES = '5'
    ECC_MCP_PLAYWRIGHT_HEARTBEAT_INTERVAL_SECONDS = '15'
    ECC_MCP_PLAYWRIGHT_SUSPECT_AFTER_SECONDS = '60'
    ECC_MCP_PLAYWRIGHT_ABANDONMENT_CHECK_AFTER_SECONDS = '120'
    ECC_MCP_PLAYWRIGHT_CLEANUP_INTERVAL_SECONDS = '30'
    ECC_MCP_PLAYWRIGHT_SHUTDOWN_TIMEOUT_SECONDS = '15'
    ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS = '3600'
    ECC_MCP_PLAYWRIGHT_ACQUIRE_TIMEOUT_SECONDS = '60'
}
foreach ($entry in $environmentDefaults.GetEnumerator()) {
    if (Test-EccStringBlank ([Environment]::GetEnvironmentVariable([string] $entry.Key))) {
        [Environment]::SetEnvironmentVariable([string] $entry.Key, [string] $entry.Value, 'Process')
    }
}

$pwsh = Find-EccCommand -Name pwsh -Application
if ($null -eq $pwsh) {
    throw "Required command 'pwsh' was not found."
}
$supervisorEnvironment = @{
    ECC_MCP_PLAYWRIGHT_CLI_PATH = $cli
    ECC_MCP_PLAYWRIGHT_MANAGE_PATH = Join-EccPath $PSScriptRoot 'Manage-PlaywrightMcp.ps1'
    ECC_MCP_PLAYWRIGHT_POWERSHELL_PATH = $pwsh.Source
    ECC_MCP_PLAYWRIGHT_SERVER_ARGUMENTS = ConvertTo-Json -InputObject ([object[]] $serverArgs) -Compress
    ECC_MCP_PLAYWRIGHT_SPLASH_INIT_PAGE = $splashInitPage
    ECC_MCP_PLAYWRIGHT_SPLASH_TEMPLATE = $splashTemplatePath
    ECC_MCP_PLAYWRIGHT_SPLASH_INIT_SCRIPT = $splashInitScriptPath
}
foreach ($entry in $supervisorEnvironment.GetEnumerator()) {
    [Environment]::SetEnvironmentVariable([string] $entry.Key, [string] $entry.Value, 'Process')
}

$supervisor = Join-EccPath $PSScriptRoot 'tools' 'playwright-mcp-supervisor.js'
try {
    & $jsRuntime.ExecutablePath $supervisor
}
finally {
    Remove-EccPathIfExists $sessionOutput -Recurse
}
exit $LASTEXITCODE
