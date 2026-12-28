Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

<#
Feature component: Per-user ECC settings.

Provides a validated, sparse override layer over repository defaults.
Terminal-safe startup reads its terminal preference through this API; future ECC tools can
reuse the same dotted-key configuration without duplicating file loading.

A user settings file is a trusted,
per-profile PowerShell script that returns one hashtable containing
only overrides. The module merges those overrides over the defaults below and
validates every key, value type, and allowed value.

The executable settings format deliberately permits PowerShell expressions,
but the script must return exactly one IDictionary and no other pipeline data.
Consumers should not read the user file directly. Use Get-EccSettingValue for a
single effective value, Get-EccSettings for the merged snapshot, or
Get-EccSettingCatalog to discover the supported settings.

Keys use dotted categories. The initial schema is:
  ecc.startup.terminal.default
  ecc.startup.terminal.windows
  ecc.startup.terminal.linux
  ecc.startup.terminal.relaunch
  ecc.mcp.playwright.enabled
  ecc.mcp.playwright.browser.default
  ecc.mcp.playwright.browser.windows
  ecc.mcp.playwright.browser.linux
  ecc.mcp.playwright.profile.mode
  ecc.mcp.playwright.profile.directory
  ecc.mcp.playwright.headless
  ecc.mcp.playwright.private.enabled
  ecc.mcp.playwright.pool.max-instances
  ecc.mcp.playwright.pool.heartbeat-interval-seconds
  ecc.mcp.playwright.pool.suspect-after-seconds
  ecc.mcp.playwright.pool.abandonment-check-after-seconds
  ecc.mcp.playwright.pool.cleanup-interval-seconds
  ecc.mcp.playwright.pool.shutdown-timeout-seconds
  ecc.mcp.playwright.pool.idle-timeout-seconds
  ecc.mcp.playwright.pool.acquire-timeout-seconds
  ecc.mcp.playwright.runtime.root
  ecc.javascript.runtime
  ecc.javascript.npm.registry
  ecc.journal.root
#>

$EccSettingDefinitions = @{
    'ecc.startup.terminal.default' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = @(
            'auto'
            'none'
            'windows-terminal'
            'pwsh-console'
            'ghostty'
            'kitty'
            'wezterm'
            'alacritty'
            'gnome-terminal'
            'konsole'
            'xfce4-terminal'
            'xterm'
            'xdg-terminal-exec'
            'x-terminal-emulator'
        )
        Description = 'Terminal to use when the platform-specific preference is auto, or as fallback when that preference is unavailable.'
    }
    'ecc.startup.terminal.windows' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = @(
            'auto'
            'none'
            'windows-terminal'
            'pwsh-console'
        )
        Description = 'Windows terminal preference. Use auto for discovery or a registered terminal identifier.'
    }
    'ecc.startup.terminal.linux' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = @(
            'auto'
            'none'
            'ghostty'
            'kitty'
            'wezterm'
            'alacritty'
            'gnome-terminal'
            'konsole'
            'xfce4-terminal'
            'xterm'
            'xdg-terminal-exec'
            'x-terminal-emulator'
        )
        Description = 'Linux terminal preference. Use auto for discovery or a registered terminal identifier.'
    }
    'ecc.startup.terminal.relaunch' = @{
        TypeName = 'System.Boolean'
        Default = $true
        AllowedValues = $null
        Description = 'Whether interactive ECC launches should start in a separate terminal window.'
    }

    # Integration
    'ecc.mcp.playwright.enabled' = @{
        TypeName = 'System.Boolean'
        Default = $false
        AllowedValues = $null
        Description = 'Enables the optional Playwright MCP integration for ECC provider launches.'
    }

    # Browser
    'ecc.mcp.playwright.browser.default' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = @('auto', 'msedge', 'chromium', 'chrome', 'firefox', 'webkit')
        Description = 'Browser engine or channel override. Auto selects the platform-specific setting below.'
    }
    'ecc.mcp.playwright.browser.windows' = @{
        TypeName = 'System.String'
        Default = 'msedge'
        AllowedValues = @('msedge', 'chromium', 'chrome', 'firefox', 'webkit')
        Description = 'Browser engine or channel selected on Windows when the default preference is auto.'
    }
    'ecc.mcp.playwright.browser.linux' = @{
        TypeName = 'System.String'
        Default = 'chromium'
        AllowedValues = @('chromium', 'chrome', 'firefox', 'webkit')
        Description = 'Browser engine selected on Linux when the default preference is auto.'
    }

    # Profile
    'ecc.mcp.playwright.profile.mode' = @{
        TypeName = 'System.String'
        Default = 'isolated'
        AllowedValues = @('isolated', 'persistent', 'existing-user')
        Description = 'Browser profile policy. The repository default isolated mode has disposable state. Persistent mode is still isolated from the everyday browser but uses an ECC-dedicated disk profile across sessions. Existing-user is accepted as intent but rejected at runtime.'
    }
    'ecc.mcp.playwright.profile.directory' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = $null
        Description = 'Dedicated persistent profile directory used only when profile.mode is persistent. Auto allocates it below the local Playwright runtime root.'
    }

    # Visibility
    'ecc.mcp.playwright.headless' = @{
        TypeName = 'System.Boolean'
        Default = $false
        AllowedValues = $null
        Description = 'Whether Playwright launches without a visible window. False is the headed default; normal ECC sessions do not add --headless.'
    }

    'ecc.mcp.playwright.private.enabled' = @{
        TypeName = 'System.Boolean'
        Default = $true
        AllowedValues = $null
        Description = 'Registers a separate isolated, headed MCP route for private or ephemeral browser requests when the integration is enabled. It shares the normal browser and pool capacity but never uses the persistent profile.'
    }

    # Pool
    'ecc.mcp.playwright.pool.max-instances' = @{
        TypeName = 'System.Int32'
        Default = 5
        AllowedValues = $null
        Minimum = 1
        Description = 'Maximum number of concurrently leased ECC-managed Playwright resources.'
    }
    'ecc.mcp.playwright.pool.heartbeat-interval-seconds' = @{
        TypeName = 'System.Int32'
        Default = 15
        AllowedValues = $null
        Minimum = 1
        Description = 'Interval used by the supervisor to refresh lease liveness independently of LLM activity. This must be less than suspect-after-seconds.'
    }
    'ecc.mcp.playwright.pool.suspect-after-seconds' = @{
        TypeName = 'System.Int32'
        Default = 60
        AllowedValues = $null
        Minimum = 1
        Description = 'Stale heartbeat age that marks a lease for investigation rather than immediate reclamation. This must exceed heartbeat-interval-seconds and be less than abandonment-check-after-seconds.'
    }
    'ecc.mcp.playwright.pool.abandonment-check-after-seconds' = @{
        TypeName = 'System.Int32'
        Default = 120
        AllowedValues = $null
        Minimum = 1
        Description = 'Minimum stale heartbeat age before stronger owner-process liveness checks may permit recovery. This must exceed suspect-after-seconds.'
    }
    'ecc.mcp.playwright.pool.cleanup-interval-seconds' = @{
        TypeName = 'System.Int32'
        Default = 30
        AllowedValues = $null
        Minimum = 1
        Description = 'Interval between reconciliation attempts made while managed resources exist.'
    }
    'ecc.mcp.playwright.pool.shutdown-timeout-seconds' = @{
        TypeName = 'System.Int32'
        Default = 15
        AllowedValues = $null
        Minimum = 1
        Description = 'Grace period allowed for an owned MCP server to close before targeted forced cleanup.'
    }
    'ecc.mcp.playwright.pool.idle-timeout-seconds' = @{
        TypeName = 'System.Int32'
        Default = 3600
        AllowedValues = $null
        Minimum = 1
        Description = 'Maximum idle period after the latest completed browser tool call before a lease is reclaimed when no operation is in flight.'
    }
    'ecc.mcp.playwright.pool.acquire-timeout-seconds' = @{
        TypeName = 'System.Int32'
        Default = 60
        AllowedValues = $null
        Minimum = 1
        Description = 'Maximum time a browser request waits for the short pool-state transaction. Capacity exhaustion returns a retryable resource-busy result immediately after reconciliation.'
    }

    # Runtime
    'ecc.mcp.playwright.runtime.root' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = $null
        Description = 'Shared per-user runtime state root. Auto uses LOCALAPPDATA, XDG_STATE_HOME, or ~/.ecc and must stay outside the repository.'
    }

    # JavaScript runtime
    # Allows switching ECC JavaScript tooling (such as Playwright MCP) to Bun when Node.js
    # is disabled on managed workstations (for example via AppLocker or Windows Defender
    # Application Control during a Node.js security incident).
    'ecc.javascript.runtime' = @{
        TypeName = 'System.String'
        Default = 'auto'
        AllowedValues = @('auto', 'node', 'bun')
        Description = 'Preferred JavaScript runtime for ECC tooling such as Playwright MCP. Auto uses Node.js 20+ when runnable and falls back to Bun 1.4+.'
    }

    # Global npm registry
    # In organizational or closed environments, JavaScript packages should come from a single
    # trusted registry or corporate proxy rather than mixing multiple feeds. When configured
    # (and npm_config_registry is not already set externally), ECC exports this value once at
    # startup via the standard npm_config_registry environment variable, which both npm and Bun
    # consume natively without per-tool registry plumbing.
    'ecc.javascript.npm.registry' = @{
        TypeName = 'System.String'
        Default = ''
        AllowedValues = $null
        Description = 'Optional default npm registry URL (for example an organizational proxy). When set and npm_config_registry is unset, ECC exports it as npm_config_registry at startup for both npm and Bun.'
    }

    # Journal
    'ecc.journal.root' = @{
        TypeName = 'System.String'
        Default = ''
        AllowedValues = $null
        Description = 'Shared journal root for progress reports and notes. Empty uses ~/.ecc/journals on all platforms. Set to a cloud-synced folder (OneDrive, Google Drive, Dropbox) to share across machines.'
    }
}

function Get-EccSettingDefinitionRecord {
    param(
        [Parameter(Mandatory)]
        [string] $Key
    )

    foreach ($entry in $EccSettingDefinitions.GetEnumerator()) {
        if ($entry.Key -ieq $Key) {
            return @{
                CanonicalKey = [string] $entry.Key
                Definition = $entry.Value
            }
        }
    }

    return $null
}

function Assert-EccSettingValue {
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [object] $Definition,

        [AllowNull()]
        [object] $Value
    )

    $expectedType = [Type]::GetType($Definition.TypeName)
    if ($null -eq $Value -or -not $expectedType.IsInstanceOfType($Value)) {
        $actualType = if ($null -eq $Value) { 'null' } else { $Value.GetType().FullName }
        throw "ECC setting '$Key' must be $($Definition.TypeName); received $actualType."
    }

    if ($Definition.AllowedValues) {
        $normalized = [string] $Value
        if ($Definition.AllowedValues -notcontains $normalized) {
            throw "ECC setting '$Key' has unsupported value '$Value'. Allowed values: $($Definition.AllowedValues -join ', ')."
        }
    }

    if ($Definition.ContainsKey('Minimum') -and [int] $Value -lt [int] $Definition.Minimum) {
        throw "ECC setting '$Key' must be at least $($Definition.Minimum); received $Value."
    }
}

function Get-EccUserSettingOverrides {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $settingsPath = Join-EccPath $UserProfilePath 'ecc.user.settings.ps1'
    $overrides = @{}

    if (-not (Test-EccFilePath $settingsPath)) {
        return $overrides
    }

    $output = @(& $settingsPath)
    if ($output.Count -ne 1 -or $output[0] -isnot [Collections.IDictionary]) {
        throw "ECC user settings must return exactly one IDictionary: $settingsPath"
    }

    foreach ($entry in $output[0].GetEnumerator()) {
        $key = [string] $entry.Key
        $record = Get-EccSettingDefinitionRecord -Key $key
        if ($null -eq $record) {
            throw "Unknown ECC user setting '$key' in $settingsPath."
        }

        $assertArguments = @{
            Key = $record.CanonicalKey
            Definition = $record.Definition
            Value = $entry.Value
        }
        Assert-EccSettingValue @assertArguments

        $overrides[$record.CanonicalKey] = $entry.Value
    }

    return $overrides
}

function Assert-EccSettingRelationships {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Settings
    )

    $heartbeat = [int] $Settings['ecc.mcp.playwright.pool.heartbeat-interval-seconds']
    $suspect = [int] $Settings['ecc.mcp.playwright.pool.suspect-after-seconds']
    $abandonment = [int] $Settings['ecc.mcp.playwright.pool.abandonment-check-after-seconds']
    if ($heartbeat -ge $suspect) {
        throw 'ECC setting ecc.mcp.playwright.pool.heartbeat-interval-seconds must be less than ecc.mcp.playwright.pool.suspect-after-seconds.'
    }
    if ($suspect -ge $abandonment) {
        throw 'ECC setting ecc.mcp.playwright.pool.suspect-after-seconds must be less than ecc.mcp.playwright.pool.abandonment-check-after-seconds.'
    }

    $npmRegistry = [string] $Settings['ecc.javascript.npm.registry']
    if (-not (Test-EccStringBlank $npmRegistry)) {
        $trimmedRegistry = $npmRegistry.Trim()
        $parsedUri = $null
        if (-not [Uri]::TryCreate($trimmedRegistry, [UriKind]::Absolute, [ref] $parsedUri) -or
            $parsedUri.Scheme -notin @('http', 'https')) {
            throw "ECC setting 'ecc.javascript.npm.registry' must be an absolute http:// or https:// URL; received '$npmRegistry'."
        }
    }
}

function Get-EccSettings {
    <#
    .SYNOPSIS
        Returns a validated snapshot of ECC defaults merged with sparse user overrides.
    #>
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $effective = @{}
    foreach ($entry in $EccSettingDefinitions.GetEnumerator()) {
        $effective[$entry.Key] = $entry.Value.Default
    }

    $overrides = Get-EccUserSettingOverrides -UserProfilePath $UserProfilePath
    foreach ($entry in $overrides.GetEnumerator()) {
        $effective[$entry.Key] = $entry.Value
    }

    Assert-EccSettingRelationships -Settings $effective
    return $effective
}

function Get-EccSettingValue {
    <#
    .SYNOPSIS
        Reads one effective ECC setting, with optional fallback or required semantics.

    .DESCRIPTION
        Known settings always include a repository-owned default. Use
        -DefaultValue for a reusable caller that also accepts future/unknown
        optional keys. Use -Required to reject an unavailable unknown key.
    #>
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [AllowNull()]
        [object] $DefaultValue,

        [switch] $Required
    )

    $record = Get-EccSettingDefinitionRecord -Key $Key
    if ($null -eq $record) {
        if ($PSBoundParameters.ContainsKey('DefaultValue')) {
            return $DefaultValue
        }

        if ($Required) {
            throw "Required ECC setting '$Key' is not defined."
        }

        return $null
    }

    $settings = Get-EccSettings -UserProfilePath $UserProfilePath
    return $settings[$record.CanonicalKey]
}

function Find-EccSettingValue {
    <#
    .SYNOPSIS
        Reads an optional ECC setting and reports whether it exists.
    #>
    param(
        [Parameter(Mandatory)]
        [string] $Key,

        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $record = Get-EccSettingDefinitionRecord -Key $Key
    if ($null -eq $record) {
        return @{ Found = $false; Value = $null }
    }

    return @{
        Found = $true
        Value = (Get-EccSettingValue -Key $record.CanonicalKey -UserProfilePath $UserProfilePath)
    }
}

function Get-EccSettingCatalog {
    <#
    .SYNOPSIS
        Lists ECC setting keys, types, defaults, allowed values, and descriptions.
    #>
    param()

    foreach ($entry in $EccSettingDefinitions.GetEnumerator()) {
        @{
            Key = [string] $entry.Key
            Type = $entry.Value.TypeName
            Default = $entry.Value.Default
            AllowedValues = $entry.Value.AllowedValues
            Minimum = $entry.Value['Minimum']
            Description = $entry.Value.Description
        }
    }
}

Export-ModuleMember -Function @(
    'Get-EccSettingCatalog'
    'Get-EccSettings'
    'Get-EccSettingValue'
    'Find-EccSettingValue'
)
