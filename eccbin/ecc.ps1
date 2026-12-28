#!/usr/bin/env pwsh
#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = $PSScriptRoot
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-console.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-sysinfo.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-settings.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-journal-core.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $binRoot

function Set-EccResolvedLaunchContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    $userAlias = Get-EccCurrentUserAlias
    $userProfilePath = Get-EccUserProfilePath -RepositoryRoot $RepositoryRoot -UserAlias $userAlias

    try {
        $resolutionArguments = @{
            InvocationDirectory = $env:ECC_INVOCATION_DIRECTORY
            InheritedLaunchDirectory = $env:ECC_LAUNCH_DIRECTORY
            UserProfilePath = $userProfilePath
        }
        $resolution = Resolve-EccLaunchDirectory @resolutionArguments

        if (Test-EccStringBlank $resolution.Path) {
            Remove-Item Env:\ECC_LAUNCH_DIRECTORY -ErrorAction SilentlyContinue
        }
        else {
            $env:ECC_LAUNCH_DIRECTORY = $resolution.Path
        }
    }
    finally {
        Remove-Item Env:\ECC_INVOCATION_DIRECTORY -ErrorAction SilentlyContinue
    }
}

function Invoke-EccUserAfterInitHook {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    $userAlias = Get-EccCurrentUserAlias
    $userProfilePath = Get-EccUserProfilePath -RepositoryRoot $RepositoryRoot -UserAlias $userAlias
    $hookPath = Join-EccPath $userProfilePath 'on-after-ecc-init.ps1'

    if (-not (Test-EccFilePath $hookPath)) {
        Write-EccLine -Kind Muted -Message ("No user after-init hook found: {0}" -f $hookPath)
        return
    }

    Write-EccLine -Kind Info -Message ("Running user after-init hook: {0}" -f $hookPath)

    try {
        . $hookPath
    }
    catch {
        Write-EccLine -Kind Error -Message ("User after-init hook failed: {0}" -f $hookPath)
        throw
    }

    Write-EccLine -Kind Success -Message 'User after-init hook completed.'
}

function Initialize-EccJournalRoot {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $homePath = Get-EccCurrentHomePath

    if (-not (Test-EccStringBlank $env:ECC_JOURNAL_ROOT)) {
        try {
            $expanded = Expand-EccJournalHomePath -Path $env:ECC_JOURNAL_ROOT -HomePath $homePath
            $resolved = Get-EccFullPath $expanded
            $env:ECC_JOURNAL_ROOT = $resolved
            return @{
                Path = $resolved
                Source = 'environment'
            }
        }
        catch {
            Write-EccLine -Kind Warning -Message ("Invalid ECC_JOURNAL_ROOT: {0}" -f $_.Exception.Message)
            return @{
                Path = ''
                Source = 'unconfigured'
            }
        }
    }

    $configuredRoot = Get-EccSettingValue -Key 'ecc.journal.root' -UserProfilePath $UserProfilePath
    if (-not (Test-EccStringBlank $configuredRoot)) {
        try {
            $expanded = Expand-EccJournalHomePath -Path $configuredRoot -HomePath $homePath
            $resolvedRoot = Get-EccFullPath $expanded
            $env:ECC_JOURNAL_ROOT = $resolvedRoot
            return @{
                Path = $resolvedRoot
                Source = 'settings'
            }
        }
        catch {
            Write-EccLine -Kind Warning -Message ("Invalid ecc.journal.root setting: {0}" -f $_.Exception.Message)
            return @{
                Path = ''
                Source = 'unconfigured'
            }
        }
    }

    if (-not (Test-EccStringBlank $homePath)) {
        $defaultRoot = Get-EccJournalStorageRoot -EnvironmentValues @{ HOME = $homePath }
        $env:ECC_JOURNAL_ROOT = $defaultRoot
        return @{
            Path = $defaultRoot
            Source = 'default'
        }
    }

    return @{
        Path = ''
        Source = 'unconfigured'
    }
}

# Exports ECC_JAVASCRIPT_RUNTIME for the ECC shell and any coding agents or scripts launched
# from it (Copilot, Codex, Antigravity, Playwright MCP). Keeping this preference in one shared
# environment variable allows users to switch to Bun when Node.js is unavailable or blocked by
# workstation security policy without passing runtime flags to every script.
function Initialize-EccJavaScriptRuntime {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $allowedRuntimes = @('auto', 'node', 'bun')
    if (-not (Test-EccStringBlank $env:ECC_JAVASCRIPT_RUNTIME)) {
        $normalized = $env:ECC_JAVASCRIPT_RUNTIME.Trim().ToLowerInvariant()
        if ($allowedRuntimes -contains $normalized) {
            $env:ECC_JAVASCRIPT_RUNTIME = $normalized
            return @{
                Runtime = $normalized
                Source = 'environment'
            }
        }

        Write-EccLine -Kind Warning -Message ("Invalid ECC_JAVASCRIPT_RUNTIME '{0}'. Allowed values: {1}." -f $env:ECC_JAVASCRIPT_RUNTIME, ($allowedRuntimes -join ', '))
    }

    try {
        $configuredRuntime = [string] (Get-EccSettingValue -Key 'ecc.javascript.runtime' -UserProfilePath $UserProfilePath)
        $normalized = if (Test-EccStringBlank $configuredRuntime) { 'auto' } else { $configuredRuntime.Trim().ToLowerInvariant() }
        $env:ECC_JAVASCRIPT_RUNTIME = $normalized
        return @{
            Runtime = $normalized
            Source = 'settings'
        }
    }
    catch {
        Write-EccLine -Kind Warning -Message ("Invalid ecc.javascript.runtime setting: {0}" -f $_.Exception.Message)
        $env:ECC_JAVASCRIPT_RUNTIME = 'auto'
        return @{
            Runtime = 'auto'
            Source = 'default'
        }
    }
}

# Delegates npm/Bun package registry selection to the standard npm_config_registry
# environment variable once at ECC startup so organizational proxies apply consistently
# across all JavaScript tooling without custom per-tool registry plumbing.
#   - If ecc.javascript.npm.registry is configured in ecc.user.settings.ps1, it takes
#     priority and sets npm_config_registry (reporting if it replaced an existing value).
#   - Otherwise, if npm_config_registry is already set externally, preserve it as-is and
#     report its value (without blocking startup if misconfigured).
#   - Otherwise, leave npm_config_registry unset so npm and Bun use their own defaults.
function Initialize-EccNpmRegistry {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $existingRegistry = $env:npm_config_registry
    if (Test-EccStringBlank $existingRegistry) {
        $existingRegistry = $env:NPM_CONFIG_REGISTRY
    }

    try {
        $configuredRegistry = [string] (Get-EccSettingValue -Key 'ecc.javascript.npm.registry' -UserProfilePath $UserProfilePath)
        if (-not (Test-EccStringBlank $configuredRegistry)) {
            $trimmed = $configuredRegistry.Trim()
            $env:npm_config_registry = $trimmed
            if (-not $IsWindows -and -not (Test-EccStringBlank $env:NPM_CONFIG_REGISTRY)) {
                $env:NPM_CONFIG_REGISTRY = $trimmed
            }
            return @{
                Registry = $trimmed
                PreviousRegistry = if (Test-EccStringBlank $existingRegistry) { '' } else { $existingRegistry.Trim() }
                Source = 'settings'
            }
        }
    }
    catch {
        Write-EccLine -Kind Warning -Message ("Invalid ecc.javascript.npm.registry setting: {0}" -f $_.Exception.Message)
    }

    if (-not (Test-EccStringBlank $existingRegistry)) {
        return @{
            Registry = $existingRegistry.Trim()
            PreviousRegistry = ''
            Source = 'environment'
        }
    }

    return @{
        Registry = ''
        PreviousRegistry = ''
        Source = 'default'
    }
}

function Write-EccNpmRegistryHint {
    param(
        [Parameter(Mandatory)]
        [hashtable] $RegistryInfo
    )

    if ($RegistryInfo.Source -eq 'environment') {
        $message = 'npm_config_registry: {0} (already set in environment; preserved).' -f $RegistryInfo.Registry
        Write-EccLine -Kind Info -Message $message
        return
    }

    if ($RegistryInfo.Source -eq 'settings') {
        if (-not (Test-EccStringBlank $RegistryInfo.PreviousRegistry) -and
            $RegistryInfo.PreviousRegistry -ne $RegistryInfo.Registry) {
            $message = 'npm_config_registry: {0} (from ecc.user.settings.ps1; overrode environment value ''{1}'').' -f $RegistryInfo.Registry, $RegistryInfo.PreviousRegistry
        }
        else {
            $message = 'npm_config_registry: {0} (from ecc.user.settings.ps1).' -f $RegistryInfo.Registry
        }
        Write-EccLine -Kind Info -Message $message
    }
}

function Write-EccJournalRootHint {
    param(
        [Parameter(Mandatory)]
        [hashtable] $JournalInfo
    )

    if ($JournalInfo.Source -eq 'unconfigured') {
        Write-EccLine -Kind Warning -Message "Journals: not configured (HOME is not set). Set 'ecc.journal.root' in ecc.user.settings.ps1 or ECC_JOURNAL_ROOT."
        return
    }

    if ($JournalInfo.Source -eq 'default') {
        $message = "Journals: {0} (default). To use a cloud-synced folder (OneDrive, Google Drive, Dropbox), set 'ecc.journal.root' in ecc.user.settings.ps1." -f $JournalInfo.Path
        Write-EccLine -Kind Info -Message $message
        return
    }

    $message = 'Journals: {0} ({1}).' -f $JournalInfo.Path, $JournalInfo.Source
    Write-EccLine -Kind Info -Message $message
}

function Get-EccAvailableVibeCommands {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $otherCommands = @()
    $hasDefaultVibe = $false

    if (Test-EccDirectoryPath $UserProfilePath) {
        $scripts = Get-ChildItem -LiteralPath $UserProfilePath -Filter 'vibe*.ps1' -File -ErrorAction SilentlyContinue
        foreach ($script in $scripts) {
            $commandName = [IO.Path]::GetFileNameWithoutExtension($script.Name)
            if ($commandName -ieq 'vibe') {
                $hasDefaultVibe = $true
            }
            else {
                $otherCommands += $commandName
            }
        }
    }

    $sortedOthers = @($otherCommands | Sort-Object)
    if ($hasDefaultVibe) {
        return @('vibe') + $sortedOthers
    }

    return $sortedOthers
}

function Write-EccNextStepHint {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [Parameter(Mandatory)]
        [hashtable] $JournalInfo
    )

    $vibeCommands = @(Get-EccAvailableVibeCommands -UserProfilePath $UserProfilePath)
    if ($vibeCommands.Count -eq 0) {
        $vibeCommands = @('vibe')
    }

    Write-EccBlankLine
    Write-EccLine -Kind Success -Message 'ECC session is ready.'
    Write-EccJournalRootHint -JournalInfo $JournalInfo
    Write-EccBlankLine
    Write-EccLine -Kind Action -Message 'Start the selected agent CLI when ready. Run command:'
    foreach ($commandName in $vibeCommands) {
        Write-Host ("             {0}" -f $commandName) -ForegroundColor Cyan
    }
    Write-EccBlankLine
    Write-EccLine -Kind Muted -Message 'You can continue using this shell and run the command later.'
}

function Invoke-EccDefaultBootstrapFlow {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $StartupScript
    )

    $initialized = & $StartupScript -RepositoryRoot $RepositoryRoot
    if (-not $initialized) {
        Write-EccLine -Kind Warning -Message 'ECC startup stopped. No workspace files were created.'
        return
    }

    $userAlias = Get-EccCurrentUserAlias
    $userProfilePath = Get-EccUserProfilePath -RepositoryRoot $RepositoryRoot -UserAlias $userAlias
    $journalInfo = Initialize-EccJournalRoot -UserProfilePath $userProfilePath
    [void](Initialize-EccJavaScriptRuntime -UserProfilePath $userProfilePath)
    $npmRegistryInfo = Initialize-EccNpmRegistry -UserProfilePath $userProfilePath
    Write-EccNpmRegistryHint -RegistryInfo $npmRegistryInfo

    Invoke-EccUserAfterInitHook -RepositoryRoot $RepositoryRoot
    Write-EccNextStepHint -UserProfilePath $userProfilePath -JournalInfo $journalInfo
}

function Get-EccEffectiveArguments {
    $effectiveArguments = @($args)

    if ($effectiveArguments.Count -eq 0) {
        return @()
    }

    if ($effectiveArguments.Count -eq 1) {
        $onlyArgument = [string] $effectiveArguments[0]

        if (Test-EccStringBlank $onlyArgument) {
            return @()
        }

        $leafName = Split-Path -Path $onlyArgument -Leaf

        if (
            [string]::Equals($onlyArgument, $MyInvocation.MyCommand.Name, [System.StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals($leafName, $MyInvocation.MyCommand.Name, [System.StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals($leafName, 'ecc.ps1', [System.StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals($leafName, 'ecc.cmd', [System.StringComparison]::OrdinalIgnoreCase) -or
            $leafName -ceq 'ecc'
        ) {
            return @()
        }
    }

    return $effectiveArguments
}

try {
    Set-EccResolvedLaunchContext -RepositoryRoot $repositoryRoot

    $startupScript = Join-EccPath $binRoot 'ecc-sys-user-init-welcome.ps1'

    if (-not (Test-EccFilePath $startupScript)) {
        throw "Startup script was not found: $startupScript"
    }

    $effectiveArguments = @(Get-EccEffectiveArguments @args)

    if ($effectiveArguments.Count -eq 0) {
        Invoke-EccDefaultBootstrapFlow -RepositoryRoot $repositoryRoot -StartupScript $startupScript
        return
    }

    Write-EccHeader -Title 'Environment & Command Center'
    Write-EccLine -Kind Warning -Message 'Command routing is not implemented yet.'
    Write-EccLine -Kind Info -Message ("Received arguments: {0}" -f ($effectiveArguments -join ' '))
    Write-EccLine -Kind Info -Message 'Running the default user bootstrap flow for this session.'

    Invoke-EccDefaultBootstrapFlow -RepositoryRoot $repositoryRoot -StartupScript $startupScript
}
catch {
    Write-EccBlankLine
    Write-EccLine -Kind Error -Message 'Environment & Command Center failed to start.'
    Write-EccLine -Kind Error -Message $_.Exception.Message
    throw
}
