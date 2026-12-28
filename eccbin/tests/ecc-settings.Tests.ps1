#requires -Version 7.0

Describe 'ECC terminal-safe startup settings' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        $repositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2
        $modulePath = Join-Path $repositoryRoot 'eccbin/lib-ecc-settings.psm1'
        Import-Module -Name $modulePath -Force
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    It 'merges sparse user overrides over documented defaults' {
        $profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $profile
        @'
@{
    'ecc.startup.terminal.linux' = 'ghostty'
}
'@ | Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8

        $settings = Get-EccSettings -UserProfilePath $profile

        $settings['ecc.startup.terminal.linux'] | Should -Be 'ghostty'
        $settings['ecc.startup.terminal.windows'] | Should -Be 'auto'
        $settings['ecc.startup.terminal.relaunch'] | Should -BeTrue
        $settings['ecc.mcp.playwright.browser.windows'] | Should -Be 'msedge'
        $settings['ecc.mcp.playwright.browser.linux'] | Should -Be 'chromium'
        $settings['ecc.mcp.playwright.profile.mode'] | Should -Be 'isolated'
        $settings['ecc.mcp.playwright.pool.max-instances'] | Should -Be 5
        $settings['ecc.mcp.playwright.pool.idle-timeout-seconds'] | Should -Be 3600
    }

    It 'uses defaults when the profile or settings file does not exist' {
        $missing = Join-Path $TestDrive 'missing profile'

        $parameters = @{
            Key = 'ecc.startup.terminal.default'
            UserProfilePath = $missing
        }
        Get-EccSettingValue @parameters | Should -Be 'auto'
    }

    It 'rejects unknown keys with a setting name and source path' {
        $profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $profile
        "@{ 'ecc.startup.terminal.ghostty' = 'yes' }" |
            Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8

        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*Unknown ECC user setting*ecc.startup.terminal.ghostty*'
    }

    It 'rejects invalid values and non-dictionary script output' {
        $profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $profile
        $settingsPath = Join-Path $profile 'ecc.user.settings.ps1'

        "@{ 'ecc.startup.terminal.relaunch' = 'yes' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*must be System.Boolean*'

        @'
Write-Output 'extra'
@{}
'@ | Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*exactly one IDictionary*'
    }

    It 'validates Playwright setting types, values, and numeric ranges' {
        $profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $profile
        $settingsPath = Join-Path $profile 'ecc.user.settings.ps1'

        "@{ 'ecc.mcp.playwright.browser.default' = 'edge' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*unsupported value*edge*'

        "@{ 'ecc.mcp.playwright.pool.max-instances' = 0 }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*must be at least 1*'

        "@{ 'ecc.mcp.playwright.private.enabled' = 'true' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*must be System.Boolean*'

        "@{
            'ecc.mcp.playwright.pool.heartbeat-interval-seconds' = 60
            'ecc.mcp.playwright.pool.suspect-after-seconds' = 60
        }" | Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*heartbeat-interval-seconds*less than*'

        "@{
            'ecc.mcp.playwright.enabled' = `$true
            'ecc.mcp.playwright.browser.default' = 'firefox'
            'ecc.mcp.playwright.profile.mode' = 'existing-user'
        }" | Set-Content -LiteralPath $settingsPath -Encoding utf8
        $settings = Get-EccSettings -UserProfilePath $profile
        $settings['ecc.mcp.playwright.enabled'] | Should -BeTrue
        $settings['ecc.mcp.playwright.browser.default'] | Should -Be 'firefox'
        $settings['ecc.mcp.playwright.profile.mode'] | Should -Be 'existing-user'
    }

    It 'supports optional and required consumers' {
        $profile = Join-Path $TestDrive 'profile'

        $optionalParameters = @{
            Key = 'ecc.future.optional'
            UserProfilePath = $profile
        }
        (Find-EccSettingValue @optionalParameters).Found | Should -BeFalse

        $optionalParameters.DefaultValue = 'fallback'
        Get-EccSettingValue @optionalParameters | Should -Be 'fallback'

        {
            $requiredParameters = @{
                Key = 'ecc.future.required'
                UserProfilePath = $profile
                Required = $true
            }
            Get-EccSettingValue @requiredParameters
        } | Should -Throw '*Required ECC setting*'
    }

    It 'publishes the terminal schema through the catalog' {
        $catalog = @(Get-EccSettingCatalog)

        $catalog.Key | Should -Contain 'ecc.startup.terminal.default'
        $catalog.Key | Should -Contain 'ecc.startup.terminal.windows'
        $catalog.Key | Should -Contain 'ecc.startup.terminal.linux'
        $catalog.Key | Should -Contain 'ecc.startup.terminal.relaunch'
        $catalog.Description | Should -Not -Contain $null
        $catalog.Key | Should -Contain 'ecc.mcp.playwright.enabled'
        $catalog.Key | Should -Contain 'ecc.mcp.playwright.profile.mode'
        $catalog.Key | Should -Contain 'ecc.mcp.playwright.pool.max-instances'
    }

    It 'supports every documented configuration scenario' {
        $profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $profile
        $settingsPath = Join-Path $profile 'ecc.user.settings.ps1'
        $scenarios = @(
            @'
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'auto'
    'ecc.mcp.playwright.profile.mode' = 'isolated'
    'ecc.mcp.playwright.headless' = $false
    'ecc.mcp.playwright.private.enabled' = $true
}
'@
            @'
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'firefox'
    'ecc.mcp.playwright.profile.mode' = 'persistent'
    'ecc.mcp.playwright.profile.directory' = 'auto'
    'ecc.mcp.playwright.headless' = $false
}
'@
            @'
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'chromium'
    'ecc.mcp.playwright.profile.mode' = 'isolated'
    'ecc.mcp.playwright.headless' = $true
}
'@
            @'
@{
    'ecc.mcp.playwright.browser.default' = 'auto'
    'ecc.mcp.playwright.browser.windows' = 'msedge'
    'ecc.mcp.playwright.browser.linux' = 'firefox'
}
'@
            @'
@{
    'ecc.mcp.playwright.pool.max-instances' = 2
    'ecc.mcp.playwright.pool.heartbeat-interval-seconds' = 15
    'ecc.mcp.playwright.pool.suspect-after-seconds' = 60
    'ecc.mcp.playwright.pool.abandonment-check-after-seconds' = 120
}
'@
        )

        foreach ($scenario in $scenarios) {
            Set-Content -LiteralPath $settingsPath -Value $scenario -Encoding utf8
            { Get-EccSettings -UserProfilePath $profile } | Should -Not -Throw
        }
    }

    It 'publishes only the MCP-scoped Playwright setting namespace' {
        $playwrightKeys = @(Get-EccSettingCatalog) |
            Where-Object { $_.Key -like 'ecc.*playwright*' }
        $playwrightKeys.Count | Should -Be 17
        $playwrightKeys.Key | Where-Object { $_ -notlike 'ecc.mcp.playwright.*' } |
            Should -BeNullOrEmpty
    }

    It 'publishes ecc.journal.root with an empty default and supports computed paths' {
        $catalog = @(Get-EccSettingCatalog)
        $entry = $catalog | Where-Object { $_.Key -eq 'ecc.journal.root' }
        $entry | Should -Not -BeNullOrEmpty
        $entry.Default | Should -Be ''

        $profile = Join-Path $TestDrive 'journal-profile'
        New-EccDirectory $profile
        $settingsPath = Join-Path $profile 'ecc.user.settings.ps1'
        "@{ 'ecc.journal.root' = Join-Path `$HOME 'ECC_SHARE/ecc-journal' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8

        $value = Get-EccSettingValue -Key 'ecc.journal.root' -UserProfilePath $profile
        $value | Should -Be (Join-Path $HOME 'ECC_SHARE/ecc-journal')
    }

    It 'publishes ecc.javascript.runtime with auto default and validates allowed values' {
        $catalog = @(Get-EccSettingCatalog)
        $entry = $catalog | Where-Object { $_.Key -eq 'ecc.javascript.runtime' }
        $entry | Should -Not -BeNullOrEmpty
        $entry.Default | Should -Be 'auto'
        $entry.AllowedValues | Should -Contain 'auto'
        $entry.AllowedValues | Should -Contain 'node'
        $entry.AllowedValues | Should -Contain 'bun'

        $profile = Join-Path $TestDrive 'js-runtime-profile'
        New-EccDirectory $profile
        $settingsPath = Join-Path $profile 'ecc.user.settings.ps1'

        "@{ 'ecc.javascript.runtime' = 'bun' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        (Get-EccSettingValue -Key 'ecc.javascript.runtime' -UserProfilePath $profile) | Should -Be 'bun'

        "@{ 'ecc.javascript.runtime' = 'deno' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*unsupported value*deno*'
    }

    It 'publishes ecc.javascript.npm.registry with empty default and validates URLs' {
        $catalog = @(Get-EccSettingCatalog)
        $entry = $catalog | Where-Object { $_.Key -eq 'ecc.javascript.npm.registry' }
        $entry | Should -Not -BeNullOrEmpty
        $entry.Default | Should -Be ''

        $profile = Join-Path $TestDrive 'npm-registry-profile'
        New-EccDirectory $profile
        $settingsPath = Join-Path $profile 'ecc.user.settings.ps1'

        "@{ 'ecc.javascript.npm.registry' = 'https://registry.npmjs.org/' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        (Get-EccSettingValue -Key 'ecc.javascript.npm.registry' -UserProfilePath $profile) |
            Should -Be 'https://registry.npmjs.org/'

        "@{ 'ecc.javascript.npm.registry' = 'not-a-url' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*must be an absolute http:// or https:// URL*'

        "@{ 'ecc.javascript.npm.registry' = 'file:///tmp/registry' }" |
            Set-Content -LiteralPath $settingsPath -Encoding utf8
        { Get-EccSettings -UserProfilePath $profile } |
            Should -Throw '*must be an absolute http:// or https:// URL*'
    }

}
