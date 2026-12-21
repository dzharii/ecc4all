#!/usr/bin/env pwsh
#requires -Version 7.0

[CmdletBinding(SupportsShouldProcess)]
param(
    [switch] $Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = $PSScriptRoot
$failureStage = 'Preflight'
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-console.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-path.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $binRoot

function Test-EccPathInsideDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $Directory
    )

    $pathFull = ConvertTo-EccNormalizedDirectoryPath -Path $Path
    $directoryFull = ConvertTo-EccNormalizedDirectoryPath -Path $Directory

    if (Test-EccPathEqual $pathFull $directoryFull) {
        return $true
    }

    $prefix = $directoryFull
    if (-not $prefix.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $prefix += [System.IO.Path]::DirectorySeparatorChar
    }

    return $pathFull.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-EccNeutralDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    $systemDriveRoot = if (Test-EccStringBlank $env:SystemDrive) {
        $null
    }
    else {
        "$($env:SystemDrive)\"
    }

    $candidates = @(
        $env:SystemRoot,
        $env:TEMP,
        $systemDriveRoot
    )

    foreach ($candidate in $candidates) {
        if (Test-EccStringBlank $candidate) {
            continue
        }

        if (-not (Test-EccDirectoryPath $candidate)) {
            continue
        }

        if (-not (Test-EccPathInsideDirectory -Path $candidate -Directory $RepositoryRoot)) {
            return (ConvertTo-EccNormalizedDirectoryPath -Path $candidate)
        }
    }

    throw 'No safe neutral directory outside the ECC repository could be selected.'
}

function Get-EccDiscoveredLauncherPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $NeutralDirectory
    )

    Push-Location -LiteralPath $NeutralDirectory
    try {
        return @(
            Get-Command ecc.cmd -CommandType Application -All -ErrorAction SilentlyContinue |
                ForEach-Object {
                    $source = if (-not (Test-EccStringBlank $_.Path)) {
                        $_.Path
                    }
                    else {
                        $_.Source
                    }

                    if (-not (Test-EccStringBlank $source)) {
                        Get-EccFullPath $source
                    }
                } |
                Select-Object -Unique
        )
    }
    finally {
        Pop-Location
    }
}

function Read-EccUserPathConfirmation {
    [CmdletBinding()]
    param()

    while ($true) {
        try {
            $answer = Read-Host 'Choice: [Y/n]'
        }
        catch {
            return $false
        }

        switch (Get-EccUserPathConfirmationDecision -Response $answer) {
            'Accept' { return $true }
            'Decline' { return $false }
            'Invalid' {
                Write-EccLine -Kind Warning -Message 'Enter Y or Yes to continue, or N or No to cancel.'
            }
        }
    }
}

function Add-EccProcessPathEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $entries = @()
    if (-not (Test-EccStringBlank $env:PATH)) {
        $entries = @($env:PATH -split (ConvertTo-EccRegexLiteral ([string] [System.IO.Path]::PathSeparator)))
    }

    foreach ($entry in $entries) {
        if (Test-EccStringBlank $entry) {
            continue
        }

        $entryComparable = ConvertTo-EccComparablePath -Value $entry
        $pathComparable = ConvertTo-EccComparablePath -Value $Path
        if (Test-EccPathEqual $entryComparable $pathComparable) {
            return
        }
    }

    $env:PATH = if (Test-EccStringBlank $env:PATH) {
        $Path
    }
    else {
        "$($env:PATH)$([System.IO.Path]::PathSeparator)$Path"
    }
}

try {
    if (-not $IsWindows) {
        throw 'This user PATH utility supports Windows only.'
    }

    $repositoryRoot = ConvertTo-EccNormalizedDirectoryPath -Path $repositoryRoot
    if (-not (Test-EccFilePath (Join-EccPath $repositoryRoot 'ecc.cmd'))) {
        throw "ecc.cmd was not found in the repository root: $repositoryRoot"
    }

    $neutralDirectory = Get-EccNeutralDirectory -RepositoryRoot $repositoryRoot
    $discoveredLaunchers = @(Get-EccDiscoveredLauncherPaths -NeutralDirectory $neutralDirectory)
    $targetLauncher = Get-EccFullPath (Join-EccPath $repositoryRoot 'ecc.cmd')
    $discoveryArguments = @{
        DiscoveredLauncherPaths = $discoveredLaunchers
        TargetLauncherPath = $targetLauncher
        TargetInUserPath = $false
    }
    $discovery = Get-EccLauncherDiscoveryClassification @discoveryArguments

    Write-EccHeader -Title 'ECC user PATH setup'
    Write-EccLine -Kind Info -Message "Directory: $repositoryRoot"

    if ($discovery.Outcome -eq 'Conflict') {
        Write-EccLine -Kind Error -Message 'Another ecc.cmd already owns the command name:'
        foreach ($launcher in $discovery.DiscoveredPaths) {
            Write-EccLine -Kind Error -Message "  $launcher"
        }
        exit 10
    }

    $pathState = Get-EccUserPathState
    if ($pathState.Kind -notin @(
            [Microsoft.Win32.RegistryValueKind]::String,
            [Microsoft.Win32.RegistryValueKind]::ExpandString)) {
        throw "The current-user Path has unsupported registry type: $($pathState.Kind)."
    }

    $targetInUserPath = Test-EccPathEntryPresent -RawPath $pathState.RawPath -TargetPath $repositoryRoot
    $discoveryArguments = @{
        DiscoveredLauncherPaths = $discoveredLaunchers
        TargetLauncherPath = $targetLauncher
        TargetInUserPath = $targetInUserPath
    }
    $discovery = Get-EccLauncherDiscoveryClassification @discoveryArguments

    if ($discovery.Outcome -eq 'AlreadyInstalled') {
        Write-EccLine -Kind Success -Message 'ECC is already installed in the current-user PATH.'
        Write-EccLine -Kind Muted -Message 'Open a new terminal if this shell cannot resolve ecc yet.'
        exit 0
    }

    if (-not $Yes -and -not $WhatIfPreference) {
        Write-EccBlankLine
        Write-Host 'Add the ECC launcher directory to your user PATH?'
        Write-EccBlankLine
        Write-Host "Directory: $repositoryRoot"
        Write-Host 'Scope: Current Windows user only'

        if (-not (Read-EccUserPathConfirmation)) {
            Write-EccLine -Kind Warning -Message 'User PATH was not changed.'
            exit 2
        }
    }

    $failureStage = 'Write'
    $addParameters = @{
        TargetPath = $repositoryRoot
    }
    if ($WhatIfPreference) {
        $addParameters.WhatIf = $true
    }

    $result = Add-EccUserPathEntry @addParameters

    if ($result.Warning -eq 'WhatIf') {
        Write-EccLine -Kind Info -Message 'WhatIf: the ECC launcher directory would be appended to current-user PATH.'
        exit 0
    }

    if ($result.AlreadyPresent) {
        Write-EccLine -Kind Success -Message 'ECC is already installed in the current-user PATH.'
        exit 0
    }

    $broadcastWarning = $null
    try {
        Send-EccEnvironmentChangedMessage
    }
    catch {
        $broadcastWarning = $_.Exception.Message
    }

    Add-EccProcessPathEntry -Path $repositoryRoot
    $resolvedLaunchers = @(Get-EccDiscoveredLauncherPaths -NeutralDirectory $neutralDirectory)
    $targetResolved = $resolvedLaunchers |
        Where-Object {
            Test-EccPathEqual (Get-EccFullPath $_) $targetLauncher
        } |
        Select-Object -First 1

    if ($null -eq $targetResolved) {
        throw 'User PATH was written, but the in-process ecc.cmd resolution check failed. Open a new terminal and verify with Get-Command ecc.cmd.'
    }

    Write-EccLine -Kind Success -Message 'ECC was added to current-user PATH and verified.'
    if (-not (Test-EccStringBlank $broadcastWarning)) {
        Write-EccLine -Kind Warning -Message "User PATH was written, but the environment-change notification failed: $broadcastWarning"
    }
    Write-EccLine -Kind Action -Message 'Open a new terminal to use ecc from every directory.'
    exit 0
}
catch {
    $exitCode = if ($failureStage -eq 'Write') { 40 } else { 20 }
    Write-EccLine -Kind Error -Message "ECC user PATH setup failed: $($_.Exception.Message)"
    exit $exitCode
}
