#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
Lists Git-tracked skills in the current user's initialized ECC scope.

.DESCRIPTION
Lists personal, joined-topic, and shared ECC skills in precedence order.
Only Git-tracked files in the ECC checkout containing this command are
considered, including staged additions. Reads current working-tree metadata.
Untracked skills and external provider skills are not included.

Shows the folder, declared name, owner, repository-relative file, and description.
Owner follows Name: and is (ecc), user/<username>, or topic/<topicname>.
Names are limited to 64 characters and descriptions to 1024 characters.
Uses native host colors, with plain text when redirected or unsupported.
Use ecc-agent-skill-ls-all to inspect every tracked skill in this checkout.
No command-line arguments are accepted.

.EXAMPLE
ecc-agent-skill-ls

.EXAMPLE
Get-Help ecc-agent-skill-ls.ps1 -Full
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    if ($args.Count -gt 0) {
        throw 'This command takes no arguments. Run ecc-agent-skill-ls-all to list every tracked skill in this ECC checkout.'
    }
    Import-Module (Join-Path $PSScriptRoot 'lib-ecc-agent-skill-ls.psm1') -Force
    Show-EccAgentSkillCatalog -RepositoryRoot (Split-Path $PSScriptRoot -Parent)
}
catch {
    $message = $_.Exception.Message -replace '[\p{Cc}\p{Cf}]', ' '
    [Console]::Error.WriteLine("ecc-agent-skill-ls: $message")
    exit 1
}
