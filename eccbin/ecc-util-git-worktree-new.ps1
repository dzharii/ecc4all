#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Creates a new git worktree as a sibling of the current repository.

.DESCRIPTION
    Thin front-end over lib-ecc-git-worktree.psm1 (New-EccGitWorktree). It creates
    a sibling worktree named  <repo>-wt-<yyyyMMdd-HHmmss>  next to the repository
    and prints where it landed. It is additive only -- it never commits, never
    pushes, and never rewrites history.

    Behaviour:
      * No branch            -> detached worktree from the current branch/HEAD.
      * <branch> (local)     -> checks out the existing local branch.
      * <branch> (origin/x)  -> creates a local tracking branch from origin/<branch>.
      * <branch> (new)       -> creates a new local branch from -StartPoint or HEAD.

    The created worktree's absolute path is written to standard output as the last
    line, so it can be captured or piped.

.PARAMETER Branch
    Optional branch to check out (or create) in the new worktree.

.PARAMETER StartPoint
    Optional ref the worktree/branch should start from (defaults to HEAD or the
    current branch).

.PARAMETER Path
    Optional explicit target folder. Defaults to the timestamped sibling path.

.EXAMPLE
    ecc-util-git-worktree-new
    # detached worktree from the current HEAD

.EXAMPLE
    ecc-util-git-worktree-new users/alice/feature-x
    # checks out (or creates a tracking branch for) users/alice/feature-x
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string] $Branch,

    [string] $StartPoint,

    [string] $Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-git-worktree.psm1') -Force
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-std.psm1') -Force

$created = New-EccGitWorktree -Branch $Branch -StartPoint $StartPoint -Path $Path -LogCommand

Write-Host ''
Write-Host "Created worktree:  $($created.Path)" -ForegroundColor Green
Write-Host "Repository:        $($created.RepoName)"
Write-Host "Mode:              $($created.Mode)"
Write-Host ''
Write-Host 'To enter it in your interactive shell, run:' -ForegroundColor DarkGray
Write-Host "  cd `"$($created.Path)`"" -ForegroundColor Cyan

Write-Output $created.Path
