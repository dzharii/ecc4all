#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Prints help for the ecc-util-git-worktree-* command family.

.DESCRIPTION
    Thin front-end over lib-ecc-git-worktree.psm1 (Write-EccGitWorktreeHelp). It
    describes the new / ls / go / help commands and the ECC worktree naming
    convention. Read-only.

.EXAMPLE
    ecc-util-git-worktree-help
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-git-worktree.psm1') -Force
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-std.psm1') -Force

Write-EccGitWorktreeHelp
