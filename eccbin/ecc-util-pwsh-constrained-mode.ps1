#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
Runs a PowerShell script or imports a PowerShell module in an isolated Constrained Language child process.

.DESCRIPTION
Starts a separate PowerShell 7 process with profiles disabled, changes only that child process to
ConstrainedLanguage, and then invokes a .ps1 script or imports a .psm1 module.

The caller's language mode is never changed. Output from the child is streamed to the caller, and the utility exits
with the child's exit code.

This command simulates PowerShell language restrictions on the current machine. It does not reproduce every App
Control, Windows Defender Application Control, code-signing, or application-trust decision from a managed workstation.

.PARAMETER File
Existing local .ps1 script or .psm1 module to run in Constrained Language Mode.

.PARAMETER ArgumentList
Optional positional arguments passed to a .ps1 target. Module targets do not accept arguments.

.PARAMETER Parameters
Optional named parameters passed to a .ps1 target. Use Boolean $true for switch parameters. Module targets do not
accept parameters.

.EXAMPLE
ecc-util-pwsh-constrained-mode.ps1 -File .\file-to-test.ps1

.EXAMPLE
ecc-util-pwsh-constrained-mode.ps1 -File .\module-to-test.psm1

.EXAMPLE
$arguments = @{
    File = '.\script.ps1'
    Parameters = @{ WhatIf = $true; Name = 'sample' }
    ArgumentList = @('first-positional-value')
}
ecc-util-pwsh-constrained-mode.ps1 @arguments

.OUTPUTS
Streams output produced by the child PowerShell process.

.NOTES
Exit code 0 means the child completed successfully. A target-supplied nonzero exit code is propagated. Validation,
worker setup, module import, and unhandled target failures return exit code 1.

Do not dot-source this utility because it exits with the child process exit code.
#>
[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(Mandatory, Position = 0, ParameterSetName = 'Run')]
    [ValidateNotNullOrEmpty()]
    [string] $File,

    [Parameter(ParameterSetName = 'Run')]
    [AllowEmptyCollection()]
    [object[]] $ArgumentList = @(),

    [Parameter(ParameterSetName = 'Run')]
    [hashtable] $Parameters = @{},

    [Parameter(Mandatory, ParameterSetName = 'Worker', DontShow = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $WorkerDataPath
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

function Invoke-EccConstrainedWorker {
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $DataPath
    )

    if (-not (Test-EccFilePath $DataPath)) {
        throw "Worker invocation data was not found: $DataPath"
    }

    $invocation = Import-Clixml -LiteralPath $DataPath -ErrorAction Stop
    $targetFile = [string] $invocation['File']
    $targetKind = [string] $invocation['TargetKind']
    $targetParameters = $invocation['Parameters']
    $targetArgumentList = $invocation['ArgumentList']

    if ($null -eq $targetParameters) {
        $targetParameters = @{}
    }
    if ($null -eq $targetArgumentList) {
        $targetArgumentList = @()
    }
    else {
        $targetArgumentList = @($targetArgumentList)
    }

    if (-not (Test-EccFilePath $targetFile)) {
        throw "Target file was not found in the child process: $targetFile"
    }
    if ($targetKind -notin @('Script', 'Module')) {
        throw "Unsupported worker target kind '$targetKind'."
    }

    $ExecutionContext.SessionState.LanguageMode = 'ConstrainedLanguage'
    $languageMode = [string] $ExecutionContext.SessionState.LanguageMode
    if ($languageMode -ne 'ConstrainedLanguage') {
        throw "The child process did not enter ConstrainedLanguage mode. Current mode: '$languageMode'."
    }

    Write-Verbose "Child language mode: $languageMode"
    Write-Verbose "Target kind: $targetKind"
    Write-Verbose "Target file: $targetFile"

    if ($targetKind -eq 'Module') {
        Import-Module -Name $targetFile -Force -ErrorAction Stop
        $script:WorkerTargetExitCode = 0
        return
    }

    $global:LASTEXITCODE = 0
    & $targetFile @targetParameters @targetArgumentList
    $script:WorkerTargetExitCode = $LASTEXITCODE
}

if ($PSCmdlet.ParameterSetName -eq 'Worker') {
    try {
        $script:WorkerTargetExitCode = 0
        Invoke-EccConstrainedWorker -DataPath $WorkerDataPath
        exit $script:WorkerTargetExitCode
    }
    catch {
        Write-Error -ErrorRecord $_
        exit 1
    }
}

$pwshCommand = Find-EccCommand -Name 'pwsh' -Application
if ($null -eq $pwshCommand) {
    throw 'PowerShell 7 executable pwsh was not found. Install PowerShell 7 and retry.'
}

$resolvedPath = Resolve-Path -LiteralPath $File -ErrorAction Stop
if ($resolvedPath.Provider.Name -ne 'FileSystem') {
    throw "File must resolve to the local FileSystem provider: $File"
}

$targetItem = Get-Item -LiteralPath $resolvedPath.Path -ErrorAction Stop
if ($targetItem.PSIsContainer) {
    throw "File must identify a .ps1 script or .psm1 module, not a directory: $($targetItem.FullName)"
}

$targetKind = switch ($targetItem.Extension.ToLowerInvariant()) {
    '.ps1' { 'Script' }
    '.psm1' { 'Module' }
    default { throw "Unsupported target extension '$($targetItem.Extension)'. Expected .ps1 or .psm1." }
}

if (
    $targetKind -eq 'Module' -and
    ($Parameters.Count -gt 0 -or $ArgumentList.Count -gt 0)
) {
    throw 'Parameters and ArgumentList can be used only with .ps1 script targets.'
}

Write-Verbose "Parent language mode: $($ExecutionContext.SessionState.LanguageMode)"
Write-Verbose "Starting isolated child pwsh for $targetKind target '$($targetItem.FullName)'."

$localTempRoot = if ($IsWindows -and $env:LOCALAPPDATA) {
    Join-Path $env:LOCALAPPDATA 'Temp'
} else {
    [IO.Path]::GetTempPath()
}
New-EccDirectory $localTempRoot

$temporaryDirectory = Join-EccPath $localTempRoot ("ecc-pwsh-clm-" + (New-Guid).Guid)
$invocationDataPath = Join-EccPath $temporaryDirectory 'invocation.clixml'
$childExitCode = 1

try {
    New-EccDirectory $temporaryDirectory

    $invocationData = [ordered]@{
        File = $targetItem.FullName
        TargetKind = $targetKind
        Parameters = $Parameters
        ArgumentList = $ArgumentList
    }
    $invocationData | Export-Clixml -LiteralPath $invocationDataPath -ErrorAction Stop

    $childArguments = @(
        '-NoLogo'
        '-NoProfile'
        '-NonInteractive'
        '-File'
        $PSCommandPath
        '-WorkerDataPath'
        $invocationDataPath
    )
    if ($VerbosePreference -ne 'SilentlyContinue') {
        $childArguments += '-Verbose'
    }

    & $pwshCommand.Source @childArguments
    $childExitCode = $LASTEXITCODE
}
finally {
    if (
        -not (Test-EccStringBlank $temporaryDirectory) -and
        (Test-EccDirectoryPath $temporaryDirectory)
    ) {
        Remove-EccPathIfExists $temporaryDirectory -Recurse
    }
}

$global:LASTEXITCODE = $childExitCode
exit $childExitCode
