#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
Lists all Git-tracked agent skills in this ECC checkout.

.DESCRIPTION
Lists every tracked SKILL.md in the ECC checkout containing this command,
including staged additions and skills outside the current user's scope.
Reads working-tree metadata; does not recurse into submodules or directory
links. External and untracked link targets are rejected. Resolved file paths
are deduplicated; distinct files with the same skill name remain visible.

Shows the folder, declared name, owner, repository-relative file, and description.
Owner follows Name: and is (ecc), user/<username>, or topic/<topicname>.
Names are limited to 64 characters and descriptions to 1024 characters.
Uses native host colors, with plain text when redirected or unsupported.
Use ecc-agent-skill-ls for the current user's initialized ECC scope.
No command-line arguments are accepted.

.EXAMPLE
ecc-agent-skill-ls-all

.EXAMPLE
Get-Help ecc-agent-skill-ls-all.ps1 -Full
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -gt 0) {
        throw 'This command takes no arguments. Run ecc-agent-skill-ls for the current initialized scope.'
    }
    Import-Module (Join-Path $PSScriptRoot 'lib-ecc-agent-skill-ls.psm1') -Force
    Show-EccAgentSkillCatalog -RepositoryRoot (Split-Path $PSScriptRoot -Parent) -All
}
catch {
    $message = $_.Exception.Message -replace '[\p{Cc}\p{Cf}]', ' '
    [Console]::Error.WriteLine("ecc-agent-skill-ls-all: $message")
    exit 1
}
