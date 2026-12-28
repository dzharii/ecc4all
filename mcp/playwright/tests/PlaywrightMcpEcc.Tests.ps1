#requires -Version 7.0

Describe 'Playwright MCP ECC configuration' {
    BeforeAll {
        $componentRoot = Split-Path -Path $PSScriptRoot -Parent
        $repositoryRoot = Split-Path -Path (Split-Path -Path $componentRoot -Parent) -Parent
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-std.psm1') -Force -Global
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpEcc.psm1') -Force
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-std.psm1') -Force -Global
    }

    BeforeEach {
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-std.psm1') -Force -Global
        $profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $profile
        $oldEnvironment = @{}
        foreach ($entry in Get-ChildItem Env:) {
            if ($entry.Name -like 'ECC_MCP_PLAYWRIGHT_*' -or
                $entry.Name -like 'ECC_AGENT_*' -or
                $entry.Name -eq 'ECC_JAVASCRIPT_RUNTIME' -or
                $entry.Name -in @('LOCALAPPDATA', 'XDG_STATE_HOME')) {
                $oldEnvironment[$entry.Name] = $entry.Value
            }
        }
        $env:LOCALAPPDATA = if ($IsWindows) { Join-Path $TestDrive 'local-app-data' } else { '' }
        $env:XDG_STATE_HOME = Join-Path $TestDrive 'default-state'
    }

    AfterEach {
        foreach ($entry in Get-ChildItem Env:) {
            if ($entry.Name -like 'ECC_MCP_PLAYWRIGHT_*' -or
                $entry.Name -like 'ECC_AGENT_*' -or
                $entry.Name -eq 'ECC_JAVASCRIPT_RUNTIME' -or
                $entry.Name -in @('LOCALAPPDATA', 'XDG_STATE_HOME')) {
                [Environment]::SetEnvironmentVariable($entry.Name, $null, 'Process')
            }
        }
        foreach ($entry in $oldEnvironment.GetEnumerator()) {
            [Environment]::SetEnvironmentVariable($entry.Key, $entry.Value, 'Process')
        }
    }

    It 'keeps the integration disabled by default' {
        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'copilot'
        }
        $configuration = Get-PlaywrightMcpEccConfiguration @parameters

        $configuration.enabled | Should -BeFalse
        $configuration.supported | Should -BeTrue
        $configuration.reason | Should -Be 'disabled-by-user-setting'
    }

    It 'resolves platform browser defaults with isolated profiles' {
        @'
@{
    'ecc.mcp.playwright.enabled' = $true
}
'@ | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8
        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'copilot'
        }
        $configuration = Get-PlaywrightMcpEccConfiguration @parameters

        $expected = if ($IsWindows) { 'msedge' } elseif ($IsLinux) { 'chromium' }
        $configuration.enabled | Should -BeTrue
        $configuration.browser | Should -Be $expected
        $configuration.profileMode | Should -Be 'isolated'
        $configuration.headless | Should -BeFalse
        $configuration.maxBrowserInstances | Should -Be 5
        $configuration.idleTimeoutSeconds | Should -Be 3600
    }

    It 'accepts a visible Firefox current-profile request but refuses unsupported live use' {
        @'
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'firefox'
    'ecc.mcp.playwright.profile.mode' = 'existing-user'
}
'@ | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8
        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'codex'
        }
        $configuration = Get-PlaywrightMcpEccConfiguration @parameters

        $configuration.enabled | Should -BeFalse
        $configuration.supported | Should -BeFalse
        $configuration.reason | Should -Be 'existing-user-profile-unsupported'
        $configuration.diagnostic | Should -Match 'safely attach'
    }

    It 'allocates a dedicated persistent profile below local runtime state' {
        $runtime = Join-Path $TestDrive 'local-runtime'
        "@{
            'ecc.mcp.playwright.enabled' = `$true
            'ecc.mcp.playwright.browser.default' = 'firefox'
            'ecc.mcp.playwright.profile.mode' = 'persistent'
            'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
        }" | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8
        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'codex'
        }
        $configuration = Get-PlaywrightMcpEccConfiguration @parameters

        $configuration.enabled | Should -BeTrue
        $configuration.profileMode | Should -Be 'persistent'
        $configuration.profileDirectory |
            Should -Be (Join-EccPath $runtime 'profiles' 'firefox' 'default')
        Test-EccDirectoryPath $configuration.profileDirectory | Should -BeTrue
    }

    It 'produces launch-time provider configuration without global config files' {
        $configuration = @{
            enabled = $true
            browser = 'chromium'
            profileMode = 'isolated'
            headless = $false
            runtimeRoot = Join-Path $TestDrive 'runtime'
            maxBrowserInstances = 5
        }
        $copilotParameters = @{ Provider = 'copilot'; Configuration = $configuration }
        $codexParameters = @{ Provider = 'codex'; Configuration = $configuration }
        $copilot = Get-PlaywrightMcpProviderLaunchArguments @copilotParameters
        $codex = Get-PlaywrightMcpProviderLaunchArguments @codexParameters

        $copilot[0] | Should -Be '--additional-mcp-config'
        $copilotServer = ($copilot[1] | ConvertFrom-Json).mcpServers.'ecc-playwright'
        $copilotServer.type | Should -Be 'local'
        $wrapperName = if ($IsWindows) { 'ecc-playwright-mcp-run.cmd' } else { 'ecc-playwright-mcp-run' }
        $copilotServer.command | Should -Be (Join-EccPath $componentRoot $wrapperName)
        $codex | Should -Contain '-c'
        $codex | Should -Contain 'mcp_servers.ecc_playwright.args=[]'
        ($codex -join ' ') | Should -Match 'mcp_servers\.ecc_playwright\.command='
    }

    It 'registers distinct private identities for both providers without changing the normal mode' {
        $runtime = Join-Path $TestDrive 'dual-runtime'
        "@{
            'ecc.mcp.playwright.enabled' = `$true
            'ecc.mcp.playwright.browser.default' = 'firefox'
            'ecc.mcp.playwright.profile.mode' = 'persistent'
            'ecc.mcp.playwright.headless' = `$true
            'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
        }" | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8
        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'copilot'
            OwnerProcessId = $PID
        }
        $launch = Initialize-PlaywrightMcpEccLaunch @parameters
        $servers = ($launch.arguments[1] | ConvertFrom-Json -AsHashtable).mcpServers
        $private = $servers['ecc-playwright-private']

        $servers.Count | Should -Be 2
        $servers['ecc-playwright'].ContainsKey('env') | Should -BeFalse
        $launch.configuration.profileMode | Should -Be 'persistent'
        $env:ECC_MCP_PLAYWRIGHT_PROFILE_MODE | Should -Be 'persistent'
        $env:ECC_MCP_PLAYWRIGHT_HEADLESS | Should -Be 'true'
        $env:ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS | Should -Be '3600'
        $env:ECC_MCP_PLAYWRIGHT_ROUTE | Should -Be 'default'
        $private.command | Should -Be $servers['ecc-playwright'].command
        $private.env.ECC_MCP_PLAYWRIGHT_ROUTE | Should -Be 'private'
        $private.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE | Should -Be 'isolated'
        $private.env.ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY | Should -Be ''
        $private.env.ECC_MCP_PLAYWRIGHT_HEADLESS | Should -Be 'false'
        $private.env.ECC_AGENT_SESSION_ID | Should -Be $launch.privateSessionId
        $launch.privateSessionId | Should -Not -Be $launch.sessionId
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID | Should -Be $launch.privateSessionId

        $parameters.Provider = 'codex'
        $codex = Initialize-PlaywrightMcpEccLaunch @parameters
        $codex.arguments | Should -Contain 'mcp_servers.ecc_playwright_private.args=[]'
        $codex.arguments | Should -Contain 'mcp_servers.ecc_playwright_private.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE="isolated"'
        $codex.arguments | Should -Contain 'mcp_servers.ecc_playwright_private.env.ECC_MCP_PLAYWRIGHT_HEADLESS="false"'
        $codex.arguments | Should -Contain "mcp_servers.ecc_playwright_private.env.ECC_AGENT_SESSION_ID=`"$($codex.privateSessionId)`""
        $codex.privateSessionId | Should -Not -Be $launch.privateSessionId
    }

    It 'forwards managed settings through the Codex stdio filter without overriding private isolation' {
        $runtime = Join-Path $TestDrive 'codex-runtime'
        "@{
            'ecc.mcp.playwright.enabled' = `$true
            'ecc.mcp.playwright.browser.default' = 'firefox'
            'ecc.mcp.playwright.profile.mode' = 'persistent'
            'ecc.mcp.playwright.headless' = `$true
            'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
        }" | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8
        $env:ECC_AGENT_UNRELATED = 'unrelated'
        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'codex'
            OwnerProcessId = $PID
        }
        $launch = Initialize-PlaywrightMcpEccLaunch @parameters
        foreach ($server in @('ecc_playwright', 'ecc_playwright_private')) {
            $prefix = "mcp_servers.$server.env_vars="
            $setting = $launch.arguments | Where-Object { $_.StartsWith($prefix) }
            $names = $setting.Substring($prefix.Length) | ConvertFrom-Json
            $names | Should -Not -Contain 'ECC_AGENT_UNRELATED'
            $names | Should -Not -Contain 'PLAYWRIGHT_MCP_STORAGE_STATE'
            foreach ($key in @(
                'ECC_AGENT_PROVIDER', 'ECC_AGENT_OWNER_PROCESS_ID', 'ECC_MCP_PLAYWRIGHT_MANAGED',
                'ECC_MCP_PLAYWRIGHT_BROWSER', 'ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT',
                'ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED', 'ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID',
                'ECC_MCP_PLAYWRIGHT_MAX_BROWSER_INSTANCES', 'ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS'
            )) {
                $names | Should -Contain $key
            }
            if ($IsLinux) {
                foreach ($key in @('DISPLAY', 'XAUTHORITY', 'WAYLAND_DISPLAY', 'XDG_RUNTIME_DIR')) {
                    $names | Should -Contain $key
                }
            }
            foreach ($key in @(
                'ECC_AGENT_SESSION_ID', 'ECC_MCP_PLAYWRIGHT_ROUTE', 'ECC_MCP_PLAYWRIGHT_PROFILE_MODE',
                'ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY', 'ECC_MCP_PLAYWRIGHT_HEADLESS'
            )) {
                if ($server -eq 'ecc_playwright') {
                    $names | Should -Contain $key
                }
                else {
                    $names | Should -Not -Contain $key
                }
            }
        }
        $launch.arguments | Should -Contain 'mcp_servers.ecc_playwright_private.env.ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY=""'
        $launch.arguments | Should -Contain 'mcp_servers.ecc_playwright_private.env.ECC_MCP_PLAYWRIGHT_ROUTE="private"'
    }

    It 'allows opting out of the private route and rejects registration without identity' {
        $configuration = @{ privateEnabled = $false }
        $parameters = @{ Provider = 'copilot'; Configuration = $configuration; SessionId = '' }
        $arguments = Get-PlaywrightMcpProviderLaunchArguments @parameters
        $servers = ($arguments[1] | ConvertFrom-Json -AsHashtable).mcpServers
        $servers.Count | Should -Be 1
        $servers.ContainsKey('ecc-playwright-private') | Should -BeFalse
        $configuration.privateEnabled = $true
        { Get-PlaywrightMcpProviderLaunchArguments @parameters } |
            Should -Throw '*session identity is required*'
    }

    It 'targets private diagnostics without allocating or silently falling back' {
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED = 'true'
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID = 'diagnostic-private'
        $env:ECC_AGENT_SESSION_ID = 'diagnostic-normal'
        $runtime = Join-Path $TestDrive 'diagnostic-runtime'
        $manager = Join-Path $componentRoot 'Manage-PlaywrightMcp.ps1'
        $parameters = @{ Action = 'status'; Route = 'private'; RuntimeRoot = $runtime }
        $status = & $manager @parameters | ConvertFrom-Json
        $status.ownAllocation | Should -BeNullOrEmpty
        $status.running | Should -Be 0
        $parameters.SessionId = 'diagnostic-normal'
        { & $manager @parameters } | Should -Throw '*cannot target a different session*'
        $parameters.Remove('SessionId')
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED = 'false'
        { & $manager @parameters } | Should -Throw '*private Playwright route is unavailable*'
    }

    It 'refuses private launch configuration that could restore or reuse persistent state' {
        if (-not (Test-EccFilePath (Join-Path $componentRoot '.mcp/launcher.json'))) {
            Set-ItResult -Skipped -Because 'The generated local Playwright installation is not present.'
            return
        }
        try {
            [void](Resolve-PlaywrightMcpJsRuntime)
        }
        catch {
            Set-ItResult -Skipped -Because 'Node.js 20+ or Bun 1.4+ is required.'
            return
        }
        $env:ECC_MCP_PLAYWRIGHT_MANAGED = 'true'
        $env:ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT = Join-Path $TestDrive 'private-failure-runtime'
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED = 'true'
        $env:ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID = 'failure-private'
        $env:ECC_AGENT_SESSION_ID = 'failure-private'
        $env:ECC_MCP_PLAYWRIGHT_ROUTE = 'private'
        $env:ECC_MCP_PLAYWRIGHT_BROWSER = 'firefox'
        $env:ECC_MCP_PLAYWRIGHT_PROFILE_MODE = 'persistent'
        $env:ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY = ''
        $env:ECC_MCP_PLAYWRIGHT_HEADLESS = 'false'
        $launcher = Join-Path $componentRoot 'Start-PlaywrightMcp.ps1'
        { & $launcher } | Should -Throw '*own isolated, headed session*'
        $env:ECC_MCP_PLAYWRIGHT_PROFILE_MODE = 'isolated'
        $env:ECC_AGENT_SESSION_ID = 'failure-normal'
        { & $launcher } | Should -Throw '*own isolated, headed session*'
        $env:ECC_AGENT_SESSION_ID = 'failure-private'
        $env:ECC_MCP_PLAYWRIGHT_HEADLESS = 'true'
        { & $launcher } | Should -Throw '*own isolated, headed session*'
        $env:ECC_MCP_PLAYWRIGHT_HEADLESS = 'false'
        { & $launcher '--storage-state=unused.json' } | Should -Throw '*refuses persistent profiles*'
        { & $launcher '--user-data-dir=unused-profile' } | Should -Throw '*refuses persistent profiles*'
        { & $launcher '--config=unused.json' } | Should -Throw '*refuses persistent profiles*'
        Test-EccDirectoryPath (Join-Path $env:ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT 'sessions') |
        Should -BeFalse
    }

    It 'discovers installed reusable resources independently of MCP' {
        if (-not (Test-EccFilePath (Join-Path $componentRoot '.mcp/node_modules/playwright/index.js'))) {
            Set-ItResult -Skipped -Because 'The generated local Playwright installation is not present.'
            return
        }
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-std.psm1') -Force -Global
        try {
            [void](Resolve-PlaywrightMcpJsRuntime)
        }
        catch {
            Set-ItResult -Skipped -Because 'Node.js 20+ or Bun 1.4+ is required.'
            return
        }
        $resources = Get-PlaywrightMcpResources
        $playwright = $resources.packages |
            Where-Object name -eq 'playwright' | Select-Object -First 1
        $core = $resources.packages |
            Where-Object name -eq 'playwright-core' | Select-Object -First 1
        $test = $resources.packages |
            Where-Object name -eq '@playwright/test' | Select-Object -First 1

        $installedBrowsers = @($resources.browsers | Where-Object installed).Count
        $resources.reuse.programmaticAutomation | Should -BeTrue
        $resources.reuse.browserBinaries | Should -Be ($installedBrowsers -gt 0)
        $resources.reuse.automatedTesting | Should -BeFalse
        $playwright.version | Should -Be $core.version
        $test.installed | Should -BeFalse
        if ($IsLinux) {
            $installedBrowsers | Should -BeGreaterThan 0
        }
        @(Get-ChildItem -LiteralPath $playwright.packageRoot -Filter '*.js').Count |
            Should -BeGreaterThan 0
    }

    It 'publishes a workspace-scoped Antigravity plugin with embedded env and removes it when disabled' {
        $runtime = Join-Path $TestDrive 'agy-runtime'
        "@{
            'ecc.mcp.playwright.enabled' = `$true
            'ecc.mcp.playwright.browser.default' = 'firefox'
            'ecc.mcp.playwright.profile.mode' = 'persistent'
            'ecc.mcp.playwright.headless' = `$false
            'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
        }" | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8

        $parameters = @{
            UserProfilePath = $profile
            RepositoryRoot = $repositoryRoot
            Provider = 'antigravity'
            OwnerProcessId = $PID
        }
        $launch = Initialize-PlaywrightMcpEccLaunch @parameters

        $launch.enabled | Should -BeTrue
        $launch.arguments.Count | Should -Be 0
        $launch.plugin.published | Should -BeTrue
        Test-EccFilePath $launch.plugin.manifestPath | Should -BeTrue
        Test-EccFilePath $launch.plugin.mcpConfigPath | Should -BeTrue

        $manifest = Get-Content -LiteralPath $launch.plugin.manifestPath -Raw | ConvertFrom-Json -AsHashtable
        $manifest.name | Should -Be 'ecc-playwright'

        $mcpConfig = Get-Content -LiteralPath $launch.plugin.mcpConfigPath -Raw | ConvertFrom-Json -AsHashtable
        $servers = $mcpConfig.mcpServers
        $servers.Count | Should -Be 2

        $wrapperName = if ($IsWindows) { 'ecc-playwright-mcp-run.cmd' } else { 'ecc-playwright-mcp-run' }
        $expectedWrapper = Join-EccPath $componentRoot $wrapperName

        $normal = $servers['ecc-playwright']
        $normal.command | Should -Be $expectedWrapper
        $normal.env.ECC_MCP_PLAYWRIGHT_MANAGED | Should -Be 'true'
        $normal.env.ECC_MCP_PLAYWRIGHT_ROUTE | Should -Be 'default'
        $normal.env.ECC_MCP_PLAYWRIGHT_BROWSER | Should -Be 'firefox'
        $normal.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE | Should -Be 'persistent'
        $normal.env.ECC_AGENT_PROVIDER | Should -Be 'antigravity'
        $normal.env.ECC_AGENT_SESSION_ID | Should -Be $launch.sessionId

        $private = $servers['ecc-playwright-private']
        $private.command | Should -Be $expectedWrapper
        $private.env.ECC_MCP_PLAYWRIGHT_MANAGED | Should -Be 'true'
        $private.env.ECC_MCP_PLAYWRIGHT_ROUTE | Should -Be 'private'
        $private.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE | Should -Be 'isolated'
        $private.env.ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY | Should -Be ''
        $private.env.ECC_MCP_PLAYWRIGHT_HEADLESS | Should -Be 'false'
        $private.env.ECC_AGENT_SESSION_ID | Should -Be $launch.privateSessionId

        # Disabling Playwright MCP removes the generated workspace plugin so stale config never lingers.
        "@{ 'ecc.mcp.playwright.enabled' = `$false }" |
            Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8
        $disabled = Initialize-PlaywrightMcpEccLaunch @parameters
        $disabled.enabled | Should -BeFalse
        $disabled.plugin.published | Should -BeFalse
        $disabled.plugin.removed | Should -BeTrue
        Test-EccDirectoryPath $launch.plugin.pluginDirectory | Should -BeFalse
    }

    It 'propagates ecc.javascript.runtime via ECC_JAVASCRIPT_RUNTIME to Codex and Antigravity' {
        $runtime = Join-Path $TestDrive 'js-runtime-propagation'
        "@{
            'ecc.mcp.playwright.enabled' = `$true
            'ecc.javascript.runtime' = 'bun'
            'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
        }" | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8

        $codexLaunch = Initialize-PlaywrightMcpEccLaunch -UserProfilePath $profile -RepositoryRoot $repositoryRoot -Provider 'codex' -OwnerProcessId $PID
        $codexLaunch.configuration.jsRuntime | Should -Be 'bun'
        $env:ECC_JAVASCRIPT_RUNTIME | Should -Be 'bun'
        ($codexLaunch.arguments -join ' ') | Should -Match 'ECC_JAVASCRIPT_RUNTIME'

        $agyLaunch = Initialize-PlaywrightMcpEccLaunch -UserProfilePath $profile -RepositoryRoot $repositoryRoot -Provider 'antigravity' -OwnerProcessId $PID
        $mcpConfig = Get-Content -LiteralPath $agyLaunch.plugin.mcpConfigPath -Raw | ConvertFrom-Json -AsHashtable
        $mcpConfig.mcpServers['ecc-playwright'].env.ECC_JAVASCRIPT_RUNTIME | Should -Be 'bun'
        $mcpConfig.mcpServers['ecc-playwright-private'].env.ECC_JAVASCRIPT_RUNTIME | Should -Be 'bun'
    }

    It 'resolves Node.js and Bun runtimes with auto fallback when Node is blocked or missing' {
        if (-not $IsLinux) {
            Set-ItResult -Skipped -Because 'POSIX executable shim test runs on Linux.'
            return
        }

        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-std.psm1') -Force -Global
        $binDir = Join-Path $TestDrive 'fake-js-bin'
        $fakeHome = Join-Path $TestDrive 'fake-home'
        New-EccDirectory $binDir
        New-EccDirectory $fakeHome

        $oldPath = $env:PATH
        $oldHome = $env:HOME
        try {
            $env:HOME = $fakeHome
            $env:PATH = "$binDir$([IO.Path]::PathSeparator)/usr/bin$([IO.Path]::PathSeparator)/bin"

            # 1. Node blocked (non-zero exit, simulating AppLocker/WDAC) + Bun 1.4.5 -> auto falls back to bun.
            $nodeShim = Join-Path $binDir 'node'
            $bunShim = Join-Path $binDir 'bun'
            Set-Content -LiteralPath $nodeShim -Value "#!/bin/sh`nexit 126" -Encoding utf8
            Set-Content -LiteralPath $bunShim -Value "#!/bin/sh`necho 1.4.5" -Encoding utf8
            & chmod +x $nodeShim $bunShim

            $resolved = Resolve-PlaywrightMcpJsRuntime -Preference 'auto'
            $resolved.Runtime | Should -Be 'bun'
            $resolved.Version | Should -Be '1.4.5'

            # 2. Strict 'node' refuses when node fails.
            { Resolve-PlaywrightMcpJsRuntime -Preference 'node' } | Should -Throw '*failed version check*'

            # 3. Bun below 1.4.0 is refused in strict 'bun' mode.
            Set-Content -LiteralPath $bunShim -Value "#!/bin/sh`necho 1.3.9" -Encoding utf8
            { Resolve-PlaywrightMcpJsRuntime -Preference 'bun' } | Should -Throw '*Bun 1.4.0 or later*'

            # 4. Node 18 is refused (floor is 20+).
            Set-Content -LiteralPath $nodeShim -Value "#!/bin/sh`necho v18.20.0" -Encoding utf8
            { Resolve-PlaywrightMcpJsRuntime -Preference 'node' } | Should -Throw '*Node.js 20 or later*'

            # 5. Node 22 succeeds in 'auto' and 'node' modes.
            Set-Content -LiteralPath $nodeShim -Value "#!/bin/sh`necho v22.14.0" -Encoding utf8
            $nodeResolved = Resolve-PlaywrightMcpJsRuntime -Preference 'auto'
            $nodeResolved.Runtime | Should -Be 'node'
            $nodeResolved.Version | Should -Be 'v22.14.0'

            # 6. Invalid preference is refused.
            { Resolve-PlaywrightMcpJsRuntime -Preference 'deno' } | Should -Throw '*Unsupported JavaScript runtime preference*'
        }
        finally {
            $env:PATH = $oldPath
            $env:HOME = $oldHome
        }
    }
}
