#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Reports which command-line development tools are installed and their versions.

.DESCRIPTION
    A read-only, parameterless "what can the agent actually invoke?" report. For
    every tool listed in the editable $ToolChecks dictionary below it runs a fast
    check and prints the tool name with either its version (when available) or a
    short "not available" reason — so a human or a large language model can tell,
    at a glance, which toolchains exist on this machine and which to avoid
    assuming.

    HOW TO EDIT — add or remove tools in the $ToolChecks dictionary near the top.
    Each entry is  <name> = { <check scriptblock> }  on its own line (no commas
    between entries). A check scriptblock returns the uniform result produced by
    Get-EccCommandToolVersion; for the common case just call that helper with the
    command and its version arguments. See the `pwsh` entry for how to annotate a
    result with an extra Detail (shown in parentheses).

    All checking logic lives in the sibling module lib-ecc-cmd-tools.psm1; this
    script is a thin, self-contained front-end and is intentionally not wired into
    any bootstrap, whoami, or other ECC flow.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-cmd-tools.psm1') -Force
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-std.psm1') -Force

# ---------------------------------------------------------------------------
# EDIT ME — the tools to check, in the order they should appear in the report.
# One "<name> = { ...check... }" per line, no commas between entries.
# ---------------------------------------------------------------------------
$ToolChecks = [ordered]@{
    git    = { Get-EccCommandToolVersion -Command 'git'    -Arguments @('--version') }
    node   = { Get-EccCommandToolVersion -Command 'node'   -Arguments @('--version') }
    bun    = { Get-EccCommandToolVersion -Command 'bun'    -Arguments @('--version') }
    pwsh   = {
        $result = Get-EccCommandToolVersion -Command 'pwsh' -Arguments @('--version')
        if ($result.Found) { $result.Detail = "$([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture) build" }
        $result
    }
    python = { Get-EccCommandToolVersion -Command 'python' -Arguments @('--version') }
    az     = { Get-EccCommandToolVersion -Command 'az'     -Arguments @('version') }
}
# ---------------------------------------------------------------------------

$results = [System.Collections.Generic.List[object]]::new()
foreach ($name in $ToolChecks.Keys) {
    $result = $null
    try {
        $result = & $ToolChecks[$name]
    }
    catch {
        $result = New-EccToolResult -Found $false -Note "check failed: $($_.Exception.Message)"
    }

    $display =
        if ($result.Found) {
            $text = $result.Version
            if (-not (Test-EccStringBlank $result.Detail)) {
                $text = "$text ($($result.Detail))"
            }
            $text
        }
        elseif (-not (Test-EccStringBlank $result.Note)) {
            $result.Note
        }
        else {
            'not available'
        }

    $results.Add([pscustomobject]@{ Name = $name; Found = $result.Found; Display = $display })
}

$nameWidth = ($results | ForEach-Object { $_.Name.Length } | Measure-Object -Maximum).Maximum

Write-Host ''
Write-Host 'Dev toolchain — "what can the agent actually invoke?"' -ForegroundColor Cyan
Write-Host 'Probe each tool for a version string; treat "not found" as a capability the agent should not assume.'
Write-Host ''

foreach ($row in $results) {
    $label = $row.Name.PadRight($nameWidth)
    $color = if ($row.Found) { 'Green' } else { 'DarkYellow' }
    Write-Host "  $label  " -NoNewline
    Write-Host $row.Display -ForegroundColor $color
}

Write-Host ''
