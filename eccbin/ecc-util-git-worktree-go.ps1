#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Finds the most recently created ECC worktree for the current repository.

.DESCRIPTION
    Thin front-end over lib-ecc-git-worktree.psm1 (Get-EccLatestGitWorktree). It
    selects the newest worktree named  <repo>-wt-<yyyyMMdd-HHmmss>  (optionally
    filtered by a substring matched against the folder name or branch) and prints
    its path plus the cd command to enter it.

    Because a child PowerShell process cannot change the directory of your
    interactive shell, this command prints the `cd` line for you to run. The
    selected absolute path is also written to standard output as the last line so
    it can be captured or piped.

.PARAMETER Match
    Optional substring to filter candidate worktrees by folder name or branch.

.EXAMPLE
    ecc-util-git-worktree-go
    # prints the path of the latest ECC worktree

.EXAMPLE
    ecc-util-git-worktree-go feature-x
#>
param(
    [Parameter(Position = 0)]
    [string] $Match
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-git-worktree.psm1') -Force
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-std.psm1') -Force

$context = Get-EccWorktreeContext
if (-not $context) {
    throw 'ecc-util-git-worktree-go must be run inside a git repository.'
}

$null = Invoke-EccWorktreePrune

$latest = Get-EccLatestGitWorktree -Context $context -Match $Match
if (-not $latest) {
    $suffix = if ($Match) { " matching '$Match'" } else { '' }
    throw "No ECC-created worktree$suffix was found for repository '$($context.RepoName)'. Create one with ecc-util-git-worktree-new."
}

Write-Host "Selected worktree: $($latest.Path)" -ForegroundColor Green
Write-Host "Branch:            $($latest.Branch)"
Write-Host ''
Write-Host 'To enter it in your interactive shell, run:' -ForegroundColor DarkGray
Write-Host "  cd `"$($latest.Path)`"" -ForegroundColor Cyan

Write-Output $latest.Path
