#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Creates a new local git branch from free-typed words, with no flags or quotes required.

.DESCRIPTION
This is a low-friction branch creator. You simply type words after the command and they become
the descriptive part of a new local branch name -- no quoting, no flags, no ceremony:

    ecc-util-git-create-local-branch fix the flaky login test

The final branch name is composed automatically as:

    <username>/<yyyy-MM-dd>-<slug>

where <username> is the current OS user, <yyyy-MM-dd> is today's date, and <slug> is your
words joined and sanitized. Sanitization is deliberately forgiving so the common case never hits
friction:

  * All the words you type are joined together.
  * Any character that is not an ASCII letter, digit, '.', '-' or '_' (this includes spaces and
    any non-ASCII character) is replaced with an underscore.
  * Runs of consecutive underscores are compacted to a single underscore.
  * Leading and trailing separators are trimmed.

The tool only fails on genuinely unusable input (no words at all, or the user alias has no usable
characters) or on a real git failure (not inside a repository, branch already exists, etc.).
Overlong descriptions are truncated rather than rejected, so a clumsy paste still produces a
valid branch instead of an error. Error messages explain that the username and date prefix are
added for you and that you only need to supply the descriptive words.

.PARAMETER Words
The descriptive words for the branch. Everything after the command name is captured here
automatically; you do not need to pass this as a named parameter.

.EXAMPLE
ecc-util-git-create-local-branch fix the flaky login test
# -> creates a branch like <username>/2026-07-09-fix_the_flaky_login_test

.EXAMPLE
pwsh -File .\ecc-util-git-create-local-branch.ps1 spike caching layer
#>
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Words
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ToolName = 'ecc-util-git-create-local-branch'
$ToolVersion = '1.0.0'

# Allowed characters in the descriptive slug. Everything else becomes '_'.
$AllowedSlugPattern = '[^A-Za-z0-9._-]+'

# Guardrails. The minimum keeps at least one meaningful character in the slug;
# the maximum stops a runaway paste from producing an absurd branch name.
$MinSlugLength = 1
$MaxSlugLength = 60
$MinBranchLength = 11

function ConvertTo-BranchSlug {
    param([string]$Text)

    if (Test-EccStringBlank $Text) {
        return ''
    }

    $slug = [System.Text.RegularExpressions.Regex]::Replace($Text, $AllowedSlugPattern, '_')
    $slug = [System.Text.RegularExpressions.Regex]::Replace($slug, '_{2,}', '_')
    $slug = $slug.Trim('_', '-', '.')
    return $slug
}

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-users.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force
$username = ConvertTo-BranchSlug (Get-EccCurrentUserAlias)
if (Test-EccStringBlank $username) {
    throw ("${ToolName}: cannot derive a Git branch prefix from the current user alias. The " +
        "branch name is built as <username>/<date>-<your words>, so a username is required.")
}

$rawDescription = if ($Words) { ($Words -join ' ') } else { '' }
$slug = ConvertTo-BranchSlug -Text $rawDescription

if ($slug.Length -lt $MinSlugLength) {
    throw ("${ToolName}: no usable branch words were provided. Just type the words you want in " +
        "the branch name after the command (no quotes, no flags) -- for example: " +
        "'$ToolName fix login bug'. The '<username>/<date>-' prefix is added for you " +
        "automatically.")
}

if ($slug.Length -gt $MaxSlugLength) {
    $slug = $slug.Substring(0, $MaxSlugLength).Trim('_', '-', '.')
    Write-Warning ("${ToolName}: description was longer than $MaxSlugLength characters and was " +
        "truncated to keep the branch name reasonable.")
}

$dateStr = (Get-Date).ToString('yyyy-MM-dd')
$branchName = "$username/$dateStr-$slug"

if ($branchName.Length -lt $MinBranchLength) {
    throw ("${ToolName}: the resulting branch name '$branchName' is too short (minimum " +
        "$MinBranchLength characters). Provide a more descriptive set of words.")
}

# Sanity: make sure we are inside a git work tree before trying to branch,
# so the failure is a clear message instead of a raw git error.
$repositoryCheck = Invoke-EccNativeCommand -Command 'git' -Arguments @('rev-parse', '--is-inside-work-tree')
if ($repositoryCheck.ExitCode -ne 0 -or
    (Get-EccFirstNonBlankLine $repositoryCheck.Output) -ne 'true') {
    throw ("${ToolName}: the current directory is not inside a git repository. Change into a " +
        "git working tree and try again.")
}

Write-Host "Creating new local branch: $branchName"
& git checkout -b $branchName
$gitExit = $LASTEXITCODE
Assert-EccExitCode -ExitCode $gitExit -Message (
    "${ToolName}: 'git checkout -b `"$branchName`"' failed. A branch with that name may " +
    'already exist, or the working tree may block checkout.'
)

Write-Host "Created and checked out branch: $branchName"
Write-Output $branchName
