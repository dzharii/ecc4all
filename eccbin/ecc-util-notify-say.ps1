#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Prints a short notification message and speaks it aloud when text-to-speech is available.

.DESCRIPTION
This is a low-friction notification tool. You type words after the command and they become a
spoken notification -- no quoting, no flags required:

    ecc-util-notify-say the build finished successfully

The message is always printed to the console. Windows uses System.Speech; Linux uses
spd-say -w -p 30 -r 30 when installed. If speech synthesis cannot be
initialized (missing speech tool or assembly, unavailable speech service or audio device), the tool silently falls back
to printing only -- it never throws just because audio is unavailable, so it is safe to drop
into any script or agent flow.

Because notifications should be short, the input is cleaned and bounded before it is printed or
spoken:

  * All the words you type are joined together.
  * Control and other non-readable characters are stripped; letters, digits, whitespace and
    ordinary punctuation are kept.
  * Whitespace is collapsed.
  * The message is truncated (on a word boundary) to roughly 15 seconds of speech
    (~220 characters) so a notification stays a notification and never turns into a monologue.

.PARAMETER Words
The words to announce. Everything after the command name is captured here automatically; you do
not need to pass this as a named parameter.

.EXAMPLE
ecc-util-notify-say the deployment pipeline needs your approval

.EXAMPLE
pwsh -File .\ecc-util-notify-say.ps1 tests are green
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Words
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

$ToolName = 'ecc-util-notify-say'
$ToolVersion = '1.0.0'

# A notification should be short. Typical speech is ~150 words/minute, so ~15
# seconds is roughly 220 characters. Longer input is truncated on a word boundary.
$MaxSpokenChars = 220

function Get-CleanNotificationText {
    param([string]$Text)

    if (Test-EccStringBlank $Text) {
        return ''
    }

    # Drop control/format/other non-readable characters; keep letters, numbers,
    # punctuation and separators. Replace stripped characters with a space so
    # words do not get glued together.
    $clean = [System.Text.RegularExpressions.Regex]::Replace($Text, '[^\p{L}\p{N}\p{P}\p{Zs}]', ' ')
    # Collapse any whitespace (including the spaces we just introduced).
    $clean = ConvertTo-EccSingleLine $clean

    if ($clean.Length -le $MaxSpokenChars) {
        return $clean
    }

    $cut = $clean.Substring(0, $MaxSpokenChars)
    $lastSpace = $cut.LastIndexOf(' ')
    if ($lastSpace -gt [int]($MaxSpokenChars / 2)) {
        $cut = $cut.Substring(0, $lastSpace)
    }
    return ($cut.TrimEnd() + '...')
}

$rawPhrase = if ($Words) { ($Words -join ' ') } else { '' }
$phrase = Get-CleanNotificationText -Text $rawPhrase

if (Test-EccStringBlank $phrase) {
    Write-Warning "${ToolName}: nothing to say (no readable text was provided)."
    exit 0
}

# Always print the notification.
Write-Host $phrase

# Speak it too, but only if text-to-speech can be initialized. Never fail the
# command just because audio is unavailable.
if ($IsWindows) {
    $synth = $null
    try {
        Add-Type -AssemblyName System.Speech -ErrorAction Stop
        $synth = [System.Speech.Synthesis.SpeechSynthesizer]::new()
        $synth.Speak($phrase)
    }
    catch {
        Write-Verbose "${ToolName}: text-to-speech unavailable; printed only. ($($_.Exception.Message))"
    }
    finally {
        if ($synth) { $synth.Dispose() }
    }
}
elseif ($IsLinux) {
    try {
        $speech = Find-EccCommand -Name 'spd-say' -Application
        if ($null -eq $speech) {
            Write-Verbose "${ToolName}: spd-say unavailable; printed only."
        }
        else {
            $speechOutput = & $speech.Source -w -p 30 -r 30 -- $phrase 2>&1
            Assert-EccExitCode -ExitCode $LASTEXITCODE -Message 'spd-say failed.' -Output $speechOutput
        }
    }
    catch {
        Write-Verbose "${ToolName}: text-to-speech unavailable; printed only. ($($_.Exception.Message))"
    }
}
else {
    Write-Verbose "${ToolName}: text-to-speech is unsupported on this host; printed only."
}

exit 0
