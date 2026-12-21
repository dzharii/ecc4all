#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Prints a short random lowercase base36 tag to standard output.

.DESCRIPTION
Generates an 11-character random identifier drawn from the lowercase alphabet and digits
(base36: a-z, 0-9) and writes it to stdout as a single line. The 11-character width keeps the
collision probability negligible for everyday tagging (naming a scratch branch, a temp file, a
run, an experiment) while staying short enough to read and type. Unlike the legacy aw-tag tool,
this utility does NOT copy the value to the clipboard; it only emits the tag, so it is
side-effect free and safe to use inside scripts and agent flows.

This is a low-friction ECC utility: it works with no parameters and always produces one
useful value.

.EXAMPLE
pwsh -File .\ecc-util-random-get-tag.ps1

.EXAMPLE
# On PATH via the .cmd shim, bare invocation:
ecc-util-random-get-tag
#>
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ToolName = 'ecc-util-random-get-tag'
$ToolVersion = '1.0.0'

$Alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789'
$Length = 11

$builder = [System.Text.StringBuilder]::new($Length)
for ($i = 0; $i -lt $Length; $i++) {
    $index = Get-Random -Minimum 0 -Maximum $Alphabet.Length
    [void]$builder.Append($Alphabet[$index])
}

Write-Output $builder.ToString()
