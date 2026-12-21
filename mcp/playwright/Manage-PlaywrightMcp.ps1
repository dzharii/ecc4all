#!/usr/bin/env pwsh
#requires -Version 7.0

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('acquire', 'release', 'heartbeat', 'operation-start', 'operation-complete', 'status', 'health', 'recover', 'reconcile', 'resources')]
    [string] $Action,

    [ValidateSet('default', 'private')]
    [string] $Route = 'default',

    [string] $RuntimeRoot = $env:ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT,
    [string] $SessionId = $env:ECC_AGENT_SESSION_ID,
    [string] $Provider = $env:ECC_AGENT_PROVIDER,
    [int] $OwnerProcessId = 0,
    [int] $SupervisorProcessId = 0,
    [int] $McpProcessId = 0,
    [string] $Browser = 'chromium',
    [string] $ProfileMode = 'isolated',
    [string] $ProfileDirectory,
    [string] $LeaseId,
    [long] $Generation = 0,
    [switch] $CleanupResources,
    [int] $MaxBrowserInstances = 5,
    [int] $HeartbeatIntervalSeconds = 15,
    [int] $SuspectAfterSeconds = 60,
    [int] $AbandonmentCheckAfterSeconds = 120,
    [int] $ShutdownTimeoutSeconds = 15,
    [ValidateRange(1, 2147483647)]
    [int] $IdleTimeoutSeconds = 3600,
    [int] $AcquireTimeoutSeconds = 60
)

$ErrorActionPreference = 'Stop'

if (
    -not $PSBoundParameters.ContainsKey('IdleTimeoutSeconds') -and
    -not [string]::IsNullOrWhiteSpace($env:ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS)
) {
    $configuredIdleTimeout = 0
    if (
        -not [int]::TryParse(
            $env:ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS,
            [ref] $configuredIdleTimeout
        ) -or
        $configuredIdleTimeout -lt 1
    ) {
        throw 'ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS must be a positive integer.'
    }
    $IdleTimeoutSeconds = $configuredIdleTimeout
}

Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpPool.psm1') -Force -WarningAction SilentlyContinue
Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force

if ($Route -eq 'private' -and $Action -ne 'resources') {
    $privateSessionId = $env:ECC_MCP_PLAYWRIGHT_PRIVATE_SESSION_ID
    if ($env:ECC_MCP_PLAYWRIGHT_PRIVATE_ENABLED -ine 'true' -or
        (Test-EccStringBlank $privateSessionId)) {
        throw 'The private Playwright route is unavailable in this ECC launch. Relaunch with ecc.mcp.playwright.private.enabled.'
    }
    if ($PSBoundParameters.ContainsKey('SessionId') -and $SessionId -ne $privateSessionId) {
        throw '-Route private cannot target a different session identity.'
    }
    $SessionId = $privateSessionId
    $ProfileMode = 'isolated'
    $ProfileDirectory = ''
}

if ($Action -ne 'resources' -and (Test-EccStringBlank $RuntimeRoot)) {
    throw 'ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT or -RuntimeRoot is required.'
}
if ($Action -ne 'resources' -and (Test-EccStringBlank $SessionId)) {
    throw 'ECC_AGENT_SESSION_ID or -SessionId is required for pool operations.'
}

$result = switch ($Action) {
    'resources' {
        Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpLauncher.psm1') -Force -WarningAction SilentlyContinue
        Get-PlaywrightMcpResources
    }
    'acquire' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            Provider = $Provider
            OwnerProcessId = $OwnerProcessId
            SupervisorProcessId = $SupervisorProcessId
            McpProcessId = $McpProcessId
            Browser = $Browser
            ProfileMode = $ProfileMode
            ProfileDirectory = $ProfileDirectory
            MaxBrowserInstances = $MaxBrowserInstances
            HeartbeatIntervalSeconds = $HeartbeatIntervalSeconds
            SuspectAfterSeconds = $SuspectAfterSeconds
            AbandonmentCheckAfterSeconds = $AbandonmentCheckAfterSeconds
            ShutdownTimeoutSeconds = $ShutdownTimeoutSeconds
            IdleTimeoutSeconds = $IdleTimeoutSeconds
            AcquireTimeoutSeconds = $AcquireTimeoutSeconds
        }
        New-PlaywrightMcpPoolLease @parameters
    }
    'release' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            LeaseId = $LeaseId
            Generation = $Generation
            AcquireTimeoutSeconds = $AcquireTimeoutSeconds
            CleanupResources = $CleanupResources
            ShutdownTimeoutSeconds = $ShutdownTimeoutSeconds
        }
        Remove-PlaywrightMcpPoolLease @parameters
    }
    'heartbeat' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            LeaseId = $LeaseId
            Generation = $Generation
            Activity = 'heartbeat'
            AcquireTimeoutSeconds = $AcquireTimeoutSeconds
        }
        Update-PlaywrightMcpPoolLease @parameters
    }
    'operation-start' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            LeaseId = $LeaseId
            Generation = $Generation
            Activity = 'operation-start'
            AcquireTimeoutSeconds = $AcquireTimeoutSeconds
        }
        Update-PlaywrightMcpPoolLease @parameters
    }
    'operation-complete' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            LeaseId = $LeaseId
            Generation = $Generation
            Activity = 'operation-complete'
            AcquireTimeoutSeconds = $AcquireTimeoutSeconds
        }
        Update-PlaywrightMcpPoolLease @parameters
    }
    'status' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            MaxBrowserInstances = $MaxBrowserInstances
        }
        Get-PlaywrightMcpPoolStatus @parameters
    }
    'health' {
        Import-Module (Join-Path $PSScriptRoot 'PlaywrightMcpLauncher.psm1') -Force -WarningAction SilentlyContinue
        $installed = Test-PlaywrightMcpInstalled
        if (-not $installed.Installed) {
            throw 'Playwright MCP is not installed. Run Install-PlaywrightMcp.ps1.'
        }
        [void](Assert-PlaywrightMcpInstalledIsMicrosoft)
        $statusParameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            MaxBrowserInstances = $MaxBrowserInstances
        }
        $poolStatus = Get-PlaywrightMcpPoolStatus @statusParameters
        $health = 'healthy'
        $reason = 'package-and-pool-ready'
        if ($null -ne $poolStatus.ownAllocation -and
            (-not $poolStatus.ownAllocation.ownerAlive -or
                -not $poolStatus.ownAllocation.supervisorAlive -or
                -not $poolStatus.ownAllocation.mcpAlive)) {
            $health = 'degraded'
            $reason = 'managed-process-unavailable'
        }
        @{
            status = $health
            reason = $reason
            packageVersion = $installed.Version
            pool = $poolStatus
        }
    }
    'recover' {
        $reconcileParameters = @{
            RuntimeRoot = $RuntimeRoot
            SuspectAfterSeconds = $SuspectAfterSeconds
            AbandonmentCheckAfterSeconds = $AbandonmentCheckAfterSeconds
            ShutdownTimeoutSeconds = $ShutdownTimeoutSeconds
            IdleTimeoutSeconds = $IdleTimeoutSeconds
        }
        $reconciled = Sync-PlaywrightMcpPool @reconcileParameters
        $statusParameters = @{
            RuntimeRoot = $RuntimeRoot
            SessionId = $SessionId
            MaxBrowserInstances = $MaxBrowserInstances
        }
        $poolStatus = Get-PlaywrightMcpPoolStatus @statusParameters
        $status = if ($null -eq $poolStatus.ownAllocation) {
            'ready-for-reacquire'
        }
        elseif ($poolStatus.ownAllocation.ownerAlive -and
            $poolStatus.ownAllocation.supervisorAlive -and
            $poolStatus.ownAllocation.mcpAlive) {
            'unchanged-healthy'
        }
        else {
            'degraded'
        }
        @{
            status = $status
            reconciled = $reconciled
            pool = $poolStatus
        }
    }
    'reconcile' {
        $parameters = @{
            RuntimeRoot = $RuntimeRoot
            SuspectAfterSeconds = $SuspectAfterSeconds
            AbandonmentCheckAfterSeconds = $AbandonmentCheckAfterSeconds
            ShutdownTimeoutSeconds = $ShutdownTimeoutSeconds
            IdleTimeoutSeconds = $IdleTimeoutSeconds
        }
        Sync-PlaywrightMcpPool @parameters
    }
}

$result | ConvertTo-Json -Depth 32 -Compress
