#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
    Installs the ecc launcher for the current Linux user and configures Bash PATH.
#>
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
if (-not $IsLinux) { throw 'This PATH installer requires Linux.' }

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-users.psm1')
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

$launcher = Join-EccPath (Get-EccParentPath $PSScriptRoot) 'ecc'
if (-not (Test-EccCommandAvailable -Name $launcher -Application)) {
    throw "The ecc launcher is missing or cannot be executed: $launcher"
}

$bin = Join-EccPath $HOME '.local' 'bin'
$link = Join-EccPath $bin 'ecc'
foreach ($command in (Get-Command ecc -CommandType Application -All -ErrorAction SilentlyContinue)) {
    $resolved = & readlink -f -- $command.Source
    if ($resolved -cne $launcher) {
        throw "Another ecc launcher already exists on PATH: $($command.Source)"
    }
}
if (-not $PSCmdlet.ShouldProcess($link, 'Install ecc and configure Bash PATH')) { return }

New-EccDirectory $bin
$item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
if ($null -eq $item) {
    try {
        New-Item -Path $link -ItemType SymbolicLink -Target $launcher -ErrorAction Stop | Out-Null
    }
    catch {
        if ((& readlink -f -- $link) -cne $launcher) { throw }
    }
}
elseif ($item.LinkType -ne 'SymbolicLink' -or (& readlink -f -- $link) -cne $launcher) {
    throw "Refusing to replace an existing launcher: $link"
}

# Bash reads only the first existing login profile, and uses .bashrc for
# interactive non-login sessions. Use .profile if no login profile exists.
$profiles = '.bash_profile', '.bash_login', '.profile'
$loginProfile = $profiles | Where-Object { Test-EccFilePath (Join-EccPath $HOME $_) } |
    Select-Object -First 1
if (-not $loginProfile) { $loginProfile = '.profile' }
$line = 'case ":${PATH-}:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin${PATH:+:$PATH}" ;; esac # ecc PATH'
foreach ($name in @($loginProfile, '.bashrc')) {
    $file = Join-EccPath $HOME $name
    if ((Test-EccFilePath $file) -and
        ((Get-Content -LiteralPath $file -ErrorAction Stop) -ccontains $line)) { continue }
    [IO.File]::AppendAllText($file, "`n$line`n")
}

[void](Add-EccPathEntry -Path $bin)
$resolved = (Find-EccCommand -Name ecc -Application).Source
if ((& readlink -f -- $resolved) -cne $launcher) {
    throw "PATH resolved ecc to an unexpected launcher: $resolved"
}

Write-Host "Verified ecc at $link. Open a new Bash terminal or run:"
Write-Host '  export PATH="$HOME/.local/bin:$PATH"'
