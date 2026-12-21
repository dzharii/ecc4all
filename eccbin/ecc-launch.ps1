#!/usr/bin/env pwsh
#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

<#
Feature: Terminal-safe interactive ECC startup.

Starts ECC in a usable terminal when it is launched from an editor, desktop
launcher, or another non-terminal host. User settings choose the preferred
terminal; automatic discovery and fallback handle unavailable choices.
--no-interactive preserves automation. --here, -nw, --no-window, and
--no-terminal keep interactive startup in the current terminal.

The caller prints one plain handoff message and exits. The terminal process is
detached from the caller's standard streams and, when supported, its session.

ECC_STARTED_IN_NEW_TERMINAL shows that ECC opened the terminal for this launch.
The launch script (vibe-*) reads the value once while it continues startup.
#>

$binRoot = $PSScriptRoot
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-settings.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-terminal.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $binRoot
$eccMainPath = Join-EccPath $binRoot 'ecc.ps1'

$forwardedArguments = @()
$noInteractive = $false
$noTerminal = $false
foreach ($argument in $args) {
    switch ([string] $argument) {
        '--no-interactive' {
            $noInteractive = $true
            continue
        }
        { $_ -in @('--no-terminal', '--here', '-nw', '--no-window') } {
            $noTerminal = $true
            continue
        }
        default {
            $forwardedArguments += [string] $argument
        }
    }
}

$pwshCommand = Find-EccCommand -Name 'pwsh' -Application
if ($null -eq $pwshCommand) {
    throw "Required command 'pwsh' was not found."
}
$pwshExecutable = $pwshCommand.Source
$forwardedArray = @($forwardedArguments)

if ($noInteractive) {
    $previousNoInteractiveState = $env:ECC_NO_INTERACTIVE
    $hadPreviousNoInteractiveState = Test-Path Env:\ECC_NO_INTERACTIVE
    try {
        Remove-Item Env:\ECC_LAUNCHED_IN_CURRENT_TERMINAL -ErrorAction SilentlyContinue
        $env:ECC_NO_INTERACTIVE = '1'
        & $pwshExecutable -NoLogo -NonInteractive -File $eccMainPath @forwardedArray
        $childExitCode = $LASTEXITCODE
    }
    finally {
        if ($hadPreviousNoInteractiveState) {
            $env:ECC_NO_INTERACTIVE = $previousNoInteractiveState
        }
        else {
            Remove-Item Env:\ECC_NO_INTERACTIVE -ErrorAction SilentlyContinue
        }
    }
    exit $childExitCode
}

# ECC_STARTED_IN_NEW_TERMINAL shows that ECC just opened this terminal; read it once and continue normal startup.
if (-not (Test-EccStringBlank $env:ECC_STARTED_IN_NEW_TERMINAL)) {
    Remove-Item Env:\ECC_STARTED_IN_NEW_TERMINAL -ErrorAction SilentlyContinue
    Remove-Item Env:\ECC_LAUNCHED_IN_CURRENT_TERMINAL -ErrorAction SilentlyContinue
    & $eccMainPath @forwardedArray
    return
}

$userAlias = Get-EccCurrentUserAlias
$profileParameters = @{
    RepositoryRoot = $repositoryRoot
    UserAlias = $userAlias
}
$userProfilePath = Get-EccUserProfilePath @profileParameters

$workingDirectory = $env:ECC_INVOCATION_DIRECTORY
if (Test-EccStringBlank $workingDirectory) {
    $workingDirectory = (Get-Location).Path
}
try {
    $workingDirectory = Get-EccFullPath $workingDirectory
}
catch {
    throw "ECC invocation directory is not a usable absolute path: $workingDirectory"
}

$childCommand = @(
    $pwshExecutable
    '-NoLogo'
    '-NoExit'
    '-ExecutionPolicy'
    'Bypass'
    '-File'
    $PSCommandPath
) + $forwardedArray

$planParameters = @{
    UserProfilePath = $userProfilePath
    WorkingDirectory = $workingDirectory
    Command = $childCommand
    DisableRelaunch = $noTerminal
}
$plan = Get-EccTerminalPlan @planParameters

foreach ($warning in $plan.Warnings) {
    Write-Warning $warning
}

if ($plan.Kind -eq 'Terminal') {
    Write-Output 'Starting a new terminal for ECC...'

    # Keep the terminal labels separate while ECC starts its new terminal, then return this process to its earlier state.
    $previousNewTerminalState = $env:ECC_STARTED_IN_NEW_TERMINAL
    $hadPreviousNewTerminalState = Test-Path Env:\ECC_STARTED_IN_NEW_TERMINAL
    $previousCurrentTerminalMarker = $env:ECC_LAUNCHED_IN_CURRENT_TERMINAL
    $hadPreviousCurrentTerminalMarker = Test-Path Env:\ECC_LAUNCHED_IN_CURRENT_TERMINAL
    $launchError = $null
    try {
        Remove-Item Env:\ECC_LAUNCHED_IN_CURRENT_TERMINAL -ErrorAction SilentlyContinue
        $env:ECC_STARTED_IN_NEW_TERMINAL = '1'
        Start-EccTerminal -Plan $plan
    }
    catch {
        $launchError = $_.Exception
    }
    finally {
        if ($hadPreviousNewTerminalState) {
            $env:ECC_STARTED_IN_NEW_TERMINAL = $previousNewTerminalState
        }
        else {
            Remove-Item Env:\ECC_STARTED_IN_NEW_TERMINAL -ErrorAction SilentlyContinue
        }

        if ($hadPreviousCurrentTerminalMarker) {
            $env:ECC_LAUNCHED_IN_CURRENT_TERMINAL = $previousCurrentTerminalMarker
        }
        else {
            Remove-Item Env:\ECC_LAUNCHED_IN_CURRENT_TERMINAL -ErrorAction SilentlyContinue
        }
    }

    if ($null -ne $launchError) {
        [Console]::Error.WriteLine("ECC could not start a new terminal: $($launchError.Message)")
        exit 1
    }
    exit 0
}

if ($plan.Kind -eq 'Unavailable') {
    $consoleAttached = -not [Console]::IsInputRedirected -and
        -not [Console]::IsOutputRedirected

    if (-not $consoleAttached) {
        [Console]::Error.WriteLine(
            "ECC could not start a new terminal: $($plan.Reason) Set ecc.startup.terminal.<os>, or use --no-interactive."
        )
        exit 1
    }

    Write-Warning "$($plan.Reason) Continuing in the current compatible terminal."
}

# From here, ECC is using the terminal the user already had open; share that with later steps.
$env:ECC_LAUNCHED_IN_CURRENT_TERMINAL = '1'

if (
    -not [Console]::IsInputRedirected -and
    -not [Console]::IsOutputRedirected
) {
    & $pwshExecutable -NoLogo -NoExit -ExecutionPolicy Bypass -File $eccMainPath @forwardedArray
    exit $LASTEXITCODE
}

& $eccMainPath @forwardedArray
