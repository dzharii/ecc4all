#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Lists the git worktrees of the current repository.

.DESCRIPTION
    Thin front-end over lib-ecc-git-worktree.psm1. It first prunes stale worktree
    metadata (safe, non-destructive `git worktree prune`), then prints every
    worktree for the current repository, marking the current one with '*'.

    Read-only: it does not create, move, or delete anything.

.EXAMPLE
    ecc-util-git-worktree-ls
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-git-worktree.psm1') -Force
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-std.psm1') -Force

$root = Get-EccGitRepositoryRoot
if (-not $root) {
    throw 'ecc-util-git-worktree-ls must be run inside a git repository.'
}

$null = Invoke-EccWorktreePrune

$worktrees = @(Get-EccGitWorktrees)

Write-Host "Worktrees for repository: $(Split-Path -Leaf $root)" -ForegroundColor Cyan
Write-EccGitWorktreeList -Worktrees $worktrees
