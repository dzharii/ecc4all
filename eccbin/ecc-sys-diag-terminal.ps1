#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Diagnoses terminal capabilities for the ECC interactive picker.

.DESCRIPTION
    The topic picker needs to redraw a list in place. Different Windows terminals
    (Windows Terminal, the VS Code integrated terminal, the legacy Windows
    console / conhost) handle cursor control differently. This probe reports the
    facts that decide which rendering strategy works, then runs two short in-place
    redraw demos so you can see with your own eyes which one is correct in THIS
    terminal.

    Run this in every terminal you care about and tell which demo rendered as a
    clean three-line list that counted 1..3 in place (no staircase, no garbage,
    no horizontal run-on).

.EXAMPLE
    ecc-sys-diag-terminal.ps1
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = $PSScriptRoot
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-console.psm1') -Force

function Get-Fact {
    param(
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [scriptblock] $Value
    )
    $text = $null
    try { $text = & $Value }
    catch { $text = "<error: $($_.Exception.Message)>" }
    if ($null -eq $text) { $text = '<null>' }
    Write-EccLine -Kind Info -Message ("{0,-26} : {1}" -f $Name, $text)
}

try {
    Write-EccHeader -Title 'ECC Terminal Diagnostics'

    Write-EccLine -Kind Step -Message 'Host and environment facts.'
    Get-Fact 'Host name'            { $Host.Name }
    Get-Fact 'PSVersion'            { $PSVersionTable.PSVersion.ToString() }
    Get-Fact 'PSEdition'            { $PSVersionTable.PSEdition }
    Get-Fact 'OS'                   { [System.Runtime.InteropServices.RuntimeInformation]::OSDescription }
    Get-Fact 'WT_SESSION'          { if ($env:WT_SESSION) { $env:WT_SESSION } else { '<not set>' } }
    Get-Fact 'TERM_PROGRAM'        { if ($env:TERM_PROGRAM) { $env:TERM_PROGRAM } else { '<not set>' } }
    Get-Fact 'TERM'                { if ($env:TERM) { $env:TERM } else { '<not set>' } }

    Write-EccBlankLine
    Write-EccLine -Kind Step -Message 'Console stream and size facts.'
    Get-Fact 'IsInputRedirected'   { [Console]::IsInputRedirected }
    Get-Fact 'IsOutputRedirected'  { [Console]::IsOutputRedirected }
    Get-Fact 'IsErrorRedirected'   { [Console]::IsErrorRedirected }
    Get-Fact 'WindowWidth'         { [Console]::WindowWidth }
    Get-Fact 'WindowHeight'        { [Console]::WindowHeight }
    Get-Fact 'BufferWidth'         { [Console]::BufferWidth }
    Get-Fact 'BufferHeight'        { [Console]::BufferHeight }
    Get-Fact 'CursorTop (now)'     { [Console]::CursorTop }
    Get-Fact 'CursorVisible'       { try { [Console]::CursorVisible } catch { '<unavailable>' } }
    Get-Fact 'OutputEncoding'      { [Console]::OutputEncoding.WebName }
    Get-Fact 'PSStyle present'     { $null -ne $PSStyle }

    # Literal escape check: if VT is on, this prints colored text; if VT is off,
    # you will see literal escape characters such as <ESC>[32m.
    Write-EccBlankLine
    Write-EccLine -Kind Step -Message 'VT (ANSI) check. The next line should be GREEN with no stray characters.'
    $esc = [char]27
    [Console]::Out.Write("$esc[32mIf this is green and clean, VT/ANSI processing is ON.$esc[0m")
    [Console]::Out.Write("`r`n")

    # ----------------------------------------------------------------------
    # Demo A: ANSI relative cursor movement, single atomic write per frame.
    # ----------------------------------------------------------------------
    Write-EccBlankLine
    Write-EccLine -Kind Step -Message 'Demo A (ANSI): a 3-line list should update in place, counting 1..3.'
    Write-EccLine -Kind Muted -Message 'Watch closely. It should NOT staircase, scroll, or run horizontally.'
    Start-Sleep -Milliseconds 600

    $rows = 3
    for ($n = 1; $n -le 3; $n++) {
        $sb = [System.Text.StringBuilder]::new()
        for ($r = 0; $r -lt $rows; $r++) {
            $marker = if ($r -eq ($n - 1)) { '>' } else { ' ' }
            # ESC[K clears to end of line; CRLF ends the row.
            [void]$sb.Append("$esc[K  $marker Demo A line $($r + 1)  (tick $n)`r`n")
        }
        # Move the cursor back up to the first row of this frame for the next pass.
        if ($n -lt 3) { [void]$sb.Append("$esc[${rows}F") }
        [Console]::Out.Write($sb.ToString())
        [Console]::Out.Flush()
        Start-Sleep -Milliseconds 700
    }
    Write-EccLine -Kind Muted -Message 'End of Demo A.'

    # ----------------------------------------------------------------------
    # Demo B: [Console]::SetCursorPosition into pre-allocated rows.
    # ----------------------------------------------------------------------
    Write-EccBlankLine
    Write-EccLine -Kind Step -Message 'Demo B (SetCursorPosition): same 3-line in-place update.'
    Start-Sleep -Milliseconds 600

    $setCursorOk = $true
    try {
        for ($r = 0; $r -lt $rows; $r++) { [Console]::Out.Write("`r`n") }
        $startRow = [Math]::Max(0, [Console]::CursorTop - $rows)

        for ($n = 1; $n -le 3; $n++) {
            for ($r = 0; $r -lt $rows; $r++) {
                $marker = if ($r -eq ($n - 1)) { '>' } else { ' ' }
                $row = $startRow + $r
                if ($row -ge 0 -and $row -lt [Console]::BufferHeight) {
                    [Console]::SetCursorPosition(0, $row)
                    $line = "  $marker Demo B line $($r + 1)  (tick $n)"
                    [Console]::Out.Write($line.PadRight([Math]::Max(20, [Console]::WindowWidth - 1)))
                }
            }
            Start-Sleep -Milliseconds 700
        }
        if (($startRow + $rows) -lt [Console]::BufferHeight) {
            [Console]::SetCursorPosition(0, $startRow + $rows)
        }
        [Console]::Out.Write("`r`n")
    }
    catch {
        $setCursorOk = $false
        Write-EccLine -Kind Error -Message "Demo B threw: $($_.Exception.Message)"
    }
    Get-Fact 'SetCursorPosition usable' { $setCursorOk }
    Write-EccLine -Kind Muted -Message 'End of Demo B.'

    Write-EccBlankLine
    Write-EccLine -Kind Header -Message 'What to report back'
    Write-EccLine -Kind Info -Message '1. Was the VT check line green and clean?'
    Write-EccLine -Kind Info -Message '2. Did Demo A render as a clean 3-line list updating in place?'
    Write-EccLine -Kind Info -Message '3. Did Demo B render as a clean 3-line list updating in place?'
    Write-EccLine -Kind Info -Message '4. Which terminal is this (Windows Terminal / VS Code / conhost)?'
}
catch {
    Write-EccBlankLine
    Write-EccLine -Kind Error -Message 'Terminal diagnostics failed.'
    Write-EccLine -Kind Error -Message $_.Exception.Message
    throw
}
