#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-settings.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpLauncher.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpPool.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force

function Get-PlaywrightMcpEccConfiguration {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [ValidateSet('copilot', 'codex', 'antigravity')]
        [string] $Provider
    )

    $settings = Get-EccSettings -UserProfilePath $UserProfilePath
    if (-not $settings['ecc.mcp.playwright.enabled']) {
        return @{
            enabled = $false
            supported = $true
            reason = 'disabled-by-user-setting'
        }
    }

    $browser = [string] $settings['ecc.mcp.playwright.browser.default']
    if ($browser -ieq 'auto') {
        $browser = if ($IsWindows) {
            [string] $settings['ecc.mcp.playwright.browser.windows']
        }
        elseif ($IsLinux) {
            [string] $settings['ecc.mcp.playwright.browser.linux']
        }
        else {
            return @{
                enabled = $false
                supported = $false
                reason = 'unsupported-platform'
            }
        }
    }

    $profileMode = [string] $settings['ecc.mcp.playwright.profile.mode']
    if ($profileMode -ieq 'existing-user') {
        return @{
            enabled = $false
            supported = $false
            reason = 'existing-user-profile-unsupported'
            diagnostic = 'Playwright cannot safely attach its patched Firefox automation build to an ordinary everyday Firefox profile. The live profile is refused; use persistent mode for a dedicated automation profile or isolated mode for disposable work.'
        }
    }

    $runtimeParameters = @{
        ConfiguredRoot = [string] $settings['ecc.mcp.playwright.runtime.root']
        RepositoryRoot = $RepositoryRoot
    }
    $runtimeRoot = Resolve-PlaywrightMcpRuntimeRoot @runtimeParameters
    New-EccDirectory $runtimeRoot

    $profileDirectory = ''
    if ($profileMode -ieq 'persistent') {
        # Persistent means isolated from the user's everyday browser and durable across ECC
        # sessions. It never means direct access to an ordinary Firefox profile.
        $configuredDirectory = [string] $settings['ecc.mcp.playwright.profile.directory']
        $profileDirectory = if ($configuredDirectory -ieq 'auto') {
            Join-EccPath $runtimeRoot 'profiles' $browser 'default'
        }
        else {
            Get-EccFullPath $configuredDirectory
        }
        $profileDirectory = Assert-PlaywrightMcpProfileSafe -UserDataDir $profileDirectory
        New-EccDirectory $profileDirectory
    }

    # Preserve an explicit process-level ECC_JAVASCRIPT_RUNTIME override when valid;
    # otherwise fall back to ecc.javascript.runtime from ecc.user.settings.ps1.
    $jsRuntime = [string] $settings['ecc.javascript.runtime']
    if (-not (Test-EccStringBlank $env:ECC_JAVASCRIPT_RUNTIME)) {
        $envRuntime = $env:ECC_JAVASCRIPT_RUNTIME.Trim().ToLowerInvariant()
        if ($envRuntime -in @('auto', 'node', 'bun')) {
            $jsRuntime = $envRuntime
        }
    }

    return @{
        enabled = $true
        supported = $true
        reason = 'configured'
        provider = $Provider
        packageVersion = Get-PlaywrightMcpDefaultVersion
        jsRuntime = $jsRuntime
        browser = $browser
        profileMode = $profileMode
        profileDirectory = $profileDirectory
        headless = [bool] $settings['ecc.mcp.playwright.headless']
        privateEnabled = [bool] $settings['ecc.mcp.playwright.private.enabled']
        runtimeRoot = $runtimeRoot
        maxBrowserInstances = [int] $settings['ecc.mcp.playwright.pool.max-instances']
        heartbeatIntervalSeconds = [int] $settings['ecc.mcp.playwright.pool.heartbeat-interval-seconds']
        suspectAfterSeconds = [int] $settings['ecc.mcp.playwright.pool.suspect-after-seconds']
        abandonmentCheckAfterSeconds = [int] $settings['ecc.mcp.playwright.pool.abandonment-check-after-seconds']
        cleanupIntervalSeconds = [int] $settings['ecc.mcp.playwright.pool.cleanup-interval-seconds']
        shutdownTimeoutSeconds = [int] $settings['ecc.mcp.playwright.pool.shutdown-timeout-seconds']
        idleTimeoutSeconds = [int] $settings['ecc.mcp.playwright.pool.idle-timeout-seconds']
        acquireTimeoutSeconds = [int] $settings['ecc.mcp.playwright.pool.acquire-timeout-seconds']
    }
}

function Set-PlaywrightMcpEccEnvironment {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Configuration,

        [Parameter(Mandatory)]
        [string] $Provider,

        [Parameter(Mandatory)]
        [string] $SessionId,

        [Parameter(Mandatory)]
        [int] $OwnerProcessId
    )

    $jsRuntime = if ($Configuration.ContainsKey('jsRuntime') -and -not (Test-EccStringBlank ([string] $Configuration.jsRuntime))) {
        [string] $Configuration.jsRuntime
    }
    else {
        'auto'
    }

    # Include ECC_JAVASCRIPT_RUNTIME in the managed environment so all coding agents
    # receive the same runtime preference: Copilot inherits process env, Codex forwards
    # it through env_vars, and Antigravity embeds it in .agents/plugins/ecc-playwright/mcp_config.json.
    $environment = @{
        ECC_JAVASCRIPT_RUNTIME = $jsRuntime
        ECC_MCP_PLAYWRIGHT_MANAGED = 'true'
        ECC_MCP_PLAYWRIGHT_ROUTE = 'default'
        ECC_AGENT_SESSION_ID = $SessionId
        ECC_AGENT_PROVIDER = $Provider
        ECC_AGENT_OWNER_PROCESS_ID = [string] $OwnerProcessId
        ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT = [string] $Configuration.runtimeRoot
        ECC_MCP_PLAYWRIGHT_BROWSER = [string] $Configuration.browser
        ECC_MCP_PLAYWRIGHT_PROFILE_MODE = [string] $Configuration.profileMode
        ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY = [string] $Configuration.profileDirectory
        ECC_MCP_PLAYWRIGHT_HEADLESS = ([string] [bool] $Configuration.headless).ToLowerInvariant()
        ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED = ([string] [bool] $Configuration.privateEnabled).ToLowerInvariant()
        ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID = if ($Configuration.privateEnabled) { "$SessionId-private" } else { '' }
        ECC_MCP_PLAYWRIGHT_MAX_BROWSER_INSTANCES = [string] $Configuration.maxBrowserInstances
        ECC_MCP_PLAYWRIGHT_HEARTBEAT_INTERVAL_SECONDS = [string] $Configuration.heartbeatIntervalSeconds
        ECC_MCP_PLAYWRIGHT_SUSPECT_AFTER_SECONDS = [string] $Configuration.suspectAfterSeconds
        ECC_MCP_PLAYWRIGHT_ABANDONMENT_CHECK_AFTER_SECONDS = [string] $Configuration.abandonmentCheckAfterSeconds
        ECC_MCP_PLAYWRIGHT_CLEANUP_INTERVAL_SECONDS = [string] $Configuration.cleanupIntervalSeconds
        ECC_MCP_PLAYWRIGHT_SHUTDOWN_TIMEOUT_SECONDS = [string] $Configuration.shutdownTimeoutSeconds
        ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS = [string] $Configuration.idleTimeoutSeconds
        ECC_MCP_PLAYWRIGHT_ACQUIRE_TIMEOUT_SECONDS = [string] $Configuration.acquireTimeoutSeconds
    }
    foreach ($entry in $environment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable([string] $entry.Key, [string] $entry.Value, 'Process')
    }

    return $environment
}

function Get-PlaywrightMcpProviderLaunchArguments {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('copilot', 'codex', 'antigravity')]
        [string] $Provider,

        [Parameter(Mandatory)]
        [hashtable] $Configuration,

        [string] $SessionId = $env:ECC_AGENT_SESSION_ID,

        [string[]] $ManagedEnvironmentNames = @()
    )

    # Antigravity (agy) has no CLI flag for injecting MCP servers per launch.
    # Instead, ECC publishes a workspace-scoped plugin under .agents/plugins/ecc-playwright/
    # via Publish-PlaywrightMcpAntigravityPlugin, so no extra CLI arguments are emitted.
    if ($Provider -eq 'antigravity') {
        return @()
    }

    $command = Get-PlaywrightMcpWrapperPath
    $servers = @{
        'ecc-playwright' = @{
            type = 'local'
            command = $command
            args = @()
            tools = @('*')
        }
    }
    if ($Configuration.ContainsKey('privateEnabled') -and $Configuration.privateEnabled) {
        if (Test-EccStringBlank $SessionId) {
            throw 'A session identity is required to register the private Playwright route.'
        }
        $servers['ecc-playwright-private'] = @{
            type = 'local'
            command = $command
            args = @()
            tools = @('*')
            env = @{
                ECC_AGENT_SESSION_ID = "$SessionId-private"
                ECC_MCP_PLAYWRIGHT_ROUTE = 'private'
                ECC_MCP_PLAYWRIGHT_PROFILE_MODE = 'isolated'
                ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY = ''
                ECC_MCP_PLAYWRIGHT_HEADLESS = 'false'
            }
        }
    }
    if ($Provider -eq 'copilot') {
        $mcpConfiguration = @{ mcpServers = $servers }
        $json = $mcpConfiguration | ConvertTo-Json -Depth 12 -Compress
        return @('--additional-mcp-config', $json)
    }

    # Codex filters the environment of stdio servers. Forward only the names
    # generated for this launch and the browser's desktop and storage settings.
    $forwardNames = $ManagedEnvironmentNames + @('PLAYWRIGHT_BROWSERS_PATH', 'ECC_SENSITIVE_STORAGE_ROOT')
    if ($IsLinux) {
        $forwardNames += @('DISPLAY', 'XAUTHORITY', 'WAYLAND_DISPLAY', 'XDG_RUNTIME_DIR', 'XDG_CONFIG_HOME', 'XDG_CACHE_HOME')
    }
    if ($IsWindows) {
        $forwardNames += @('LOCALAPPDATA', 'OneDrive', 'OneDriveCommercial', 'OneDriveConsumer')
    }
    $commandValue = $command | ConvertTo-Json -Compress
    $arguments = @()
    foreach ($name in @('ecc-playwright', 'ecc-playwright-private')) {
        if (-not $servers.ContainsKey($name)) { continue }
        $serverName = $name.Replace('-', '_')
        $serverEnvNames = $forwardNames
        if ($servers[$name].ContainsKey('env')) {
            # Never inherit a normal profile or identity over a private override.
            $serverEnvNames = @($forwardNames | Where-Object { -not $servers[$name].env.ContainsKey($_) })
        }
        $envVars = ConvertTo-Json -InputObject $serverEnvNames -Compress
        $arguments += @(
            '-c', "mcp_servers.$serverName.command=$commandValue",
            '-c', "mcp_servers.$serverName.args=[]",
            '-c', "mcp_servers.$serverName.env_vars=$envVars"
        )
        if ($servers[$name].ContainsKey('env')) {
            foreach ($entry in $servers[$name].env.GetEnumerator()) {
                $value = [string] $entry.Value | ConvertTo-Json -Compress
                $arguments += @('-c', "mcp_servers.$serverName.env.$($entry.Key)=$value")
            }
        }
    }
    return $arguments
}

function Publish-PlaywrightMcpAntigravityPlugin {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [hashtable] $Configuration,

        [hashtable] $Environment,

        [string] $SessionId = '',

        [switch] $Remove
    )

    # Why a workspace-scoped plugin instead of global ~/.gemini/config/mcp_config.json or CLI flags:
    # 1. Antigravity (agy) does not accept per-invocation MCP CLI flags like Copilot
    #    (--additional-mcp-config) or Codex (-c mcp_servers.*).
    # 2. Writing to ~/.gemini/config/mcp_config.json would pollute non-ECC Antigravity sessions
    #    with ECC-managed Playwright state.
    # 3. Antigravity auto-discovers workspace plugins under .agents/plugins/<name>/ containing
    #    plugin.json and mcp_config.json. Because $UserProfilePath/.agents/ is already an
    #    ECC-generated discovery projection (gitignored), generating ecc-playwright there keeps
    #    Playwright MCP scoped to ECC and synchronized with ecc.user.settings.ps1 on every launch.
    $pluginDirectory = Join-EccPath $UserProfilePath '.agents' 'plugins' 'ecc-playwright'

    if ($Remove -or $null -eq $Configuration -or -not $Configuration.enabled) {
        # Remove any stale generated plugin so disabling ecc.mcp.playwright.enabled (or a refused
        # profile configuration) immediately prevents Antigravity from loading an old mcp_config.json.
        $wasRemoved = $false
        if (Test-EccDirectoryPath $pluginDirectory) {
            Remove-Item -LiteralPath $pluginDirectory -Recurse -Force
            $wasRemoved = $true
        }
        return @{
            published = $false
            removed = $wasRemoved
            pluginDirectory = $pluginDirectory
        }
    }

    New-EccDirectory $pluginDirectory

    $command = Get-PlaywrightMcpWrapperPath

    # Embed all ECC_MCP_PLAYWRIGHT_* and ECC_AGENT_* variables directly inside each server's
    # "env" block in mcp_config.json. By default, agy attaches to a shared local CLI server that
    # spawns MCP server subprocesses independently of the launcher shell, so relying on process
    # environment inheritance alone would drop ECC's managed Playwright configuration.
    $normalEnv = @{}
    if ($null -ne $Environment) {
        foreach ($entry in $Environment.GetEnumerator()) {
            $normalEnv[[string] $entry.Key] = [string] $entry.Value
        }
    }

    $servers = @{
        'ecc-playwright' = @{
            command = $command
            args = @()
            env = $normalEnv
        }
    }

    if ($Configuration.ContainsKey('privateEnabled') -and $Configuration.privateEnabled) {
        if (Test-EccStringBlank $SessionId) {
            throw 'A session identity is required to register the private Playwright route.'
        }

        $privateEnv = @{}
        foreach ($entry in $normalEnv.GetEnumerator()) {
            $privateEnv[[string] $entry.Key] = [string] $entry.Value
        }
        $privateEnv['ECC_AGENT_SESSION_ID'] = "$SessionId-private"
        $privateEnv['ECC_MCP_PLAYWRIGHT_ROUTE'] = 'private'
        $privateEnv['ECC_MCP_PLAYWRIGHT_PROFILE_MODE'] = 'isolated'
        $privateEnv['ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY'] = ''
        $privateEnv['ECC_MCP_PLAYWRIGHT_HEADLESS'] = 'false'

        $servers['ecc-playwright-private'] = @{
            command = $command
            args = @()
            env = $privateEnv
        }
    }

    $manifestPath = Join-EccPath $pluginDirectory 'plugin.json'
    $mcpConfigPath = Join-EccPath $pluginDirectory 'mcp_config.json'

    $manifestJson = @{ name = 'ecc-playwright' } | ConvertTo-Json -Depth 4
    $mcpConfigJson = @{ mcpServers = $servers } | ConvertTo-Json -Depth 12

    Set-Content -LiteralPath $manifestPath -Value $manifestJson -Encoding utf8
    Set-Content -LiteralPath $mcpConfigPath -Value $mcpConfigJson -Encoding utf8

    return @{
        published = $true
        removed = $false
        pluginDirectory = $pluginDirectory
        manifestPath = $manifestPath
        mcpConfigPath = $mcpConfigPath
    }
}

function Initialize-PlaywrightMcpEccLaunch {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [ValidateSet('copilot', 'codex', 'antigravity')]
        [string] $Provider,

        [Parameter(Mandatory)]
        [int] $OwnerProcessId
    )

    $configurationParameters = @{
        UserProfilePath = $UserProfilePath
        RepositoryRoot = $RepositoryRoot
        Provider = $Provider
    }
    $configuration = Get-PlaywrightMcpEccConfiguration @configurationParameters
    if (-not $configuration.enabled) {
        $pluginResult = $null
        if ($Provider -eq 'antigravity') {
            $removeParameters = @{
                UserProfilePath = $UserProfilePath
                Remove = $true
            }
            $pluginResult = Publish-PlaywrightMcpAntigravityPlugin @removeParameters
        }
        return @{
            enabled = $false
            arguments = @()
            configuration = $configuration
            plugin = $pluginResult
        }
    }

    $sessionId = [guid]::NewGuid().ToString('N')
    # Session identity is generated here; the stdio supervisor reuses the one healthy lease
    # for all related browser calls instead of allocating on every MCP tool invocation.
    $environmentParameters = @{
        Configuration = $configuration
        Provider = $Provider
        SessionId = $sessionId
        OwnerProcessId = $OwnerProcessId
    }
    $environment = Set-PlaywrightMcpEccEnvironment @environmentParameters
    $pluginResult = $null
    if ($Provider -eq 'antigravity') {
        $publishParameters = @{
            UserProfilePath = $UserProfilePath
            Configuration = $configuration
            Environment = $environment
            SessionId = $sessionId
        }
        $pluginResult = Publish-PlaywrightMcpAntigravityPlugin @publishParameters
    }
    $argumentParameters = @{
        Provider = $Provider
        Configuration = $configuration
        SessionId = $sessionId
        ManagedEnvironmentNames = @($environment.Keys | Sort-Object)
    }
    $arguments = Get-PlaywrightMcpProviderLaunchArguments @argumentParameters
    return @{
        enabled = $true
        arguments = $arguments
        configuration = $configuration
        sessionId = $sessionId
        privateSessionId = if ($configuration.privateEnabled) { "$sessionId-private" } else { '' }
        plugin = $pluginResult
    }
}

Export-ModuleMember -Function @(
    'Get-PlaywrightMcpEccConfiguration'
    'Set-PlaywrightMcpEccEnvironment'
    'Get-PlaywrightMcpProviderLaunchArguments'
    'Publish-PlaywrightMcpAntigravityPlugin'
    'Initialize-PlaywrightMcpEccLaunch'
)
