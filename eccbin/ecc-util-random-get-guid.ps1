#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Prints a fresh random GUID to standard output.

.DESCRIPTION
Generates a new Version 4 GUID and writes it to stdout as a single line, so the value can be
captured, piped, or read by an automation agent. Unlike the legacy aw-guid tool, this utility
does NOT copy the value to the clipboard; it only emits the GUID. This keeps the tool quiet and
side-effect free so it can be used freely inside scripts and agent flows without disturbing the
user's clipboard.

This is a low-friction ECC utility: it works with no parameters and always produces one
useful value.

.EXAMPLE
pwsh -File .\ecc-util-random-get-guid.ps1

.EXAMPLE
# On PATH via the .cmd shim, bare invocation:
ecc-util-random-get-guid
#>
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ToolName = 'ecc-util-random-get-guid'
$ToolVersion = '1.0.0'

$guid = [Guid]::NewGuid().ToString()
Write-Output $guid
