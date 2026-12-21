Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# lib-ecc-cmd-tools.psm1
#
# Reusable helpers for probing whether a command-line development tool is
# installed and, if so, which version it reports. Built for
# `ecc-sys-info-cmd-tools-installed.ps1`, whose top-of-file tool dictionary maps a
# tool name to a check scriptblock; those scriptblocks call the functions here.
#
# Everything is defensive and fast: each external command runs under a hard
# wall-clock budget so a missing, hung, or slow tool never stalls the report. A
# tool that is absent (not on PATH), that is a Microsoft Store "App execution
# alias" stub (e.g. a bare `python`), that overruns the budget, or that prints no
# recognizable version is reported as *not available* rather than throwing.

# Runs an external-command scriptblock in a private runspace under a time budget.
# Returns @{ TimedOut; Output (string); HadErrors }. The scriptblock receives the
# ArgumentList positionally, so it can invoke a tool by name with its arguments.
function Invoke-EccToolProbe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [scriptblock] $ScriptBlock,

        [object[]] $ArgumentList = @(),

        [int] $TimeoutMs = 1000
    )

    $shell = [powershell]::Create()
    try {
        [void] $shell.AddScript($ScriptBlock)
        foreach ($argument in $ArgumentList) {
            [void] $shell.AddArgument($argument)
        }

        $async = $shell.BeginInvoke()
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs)) {
            try { $shell.Stop() } catch { }
            return [pscustomobject]@{ TimedOut = $true; Output = $null; HadErrors = $true }
        }

        $output = $shell.EndInvoke($async)
        $text = ((@($output) | ForEach-Object { [string] $_ }) -join [Environment]::NewLine)
        return [pscustomobject]@{ TimedOut = $false; Output = $text; HadErrors = $shell.HadErrors }
    }
    catch {
        return [pscustomobject]@{ TimedOut = $false; Output = $_.Exception.Message; HadErrors = $true }
    }
    finally {
        $shell.Dispose()
    }
}

# Builds the uniform result record every check returns, so the report renders any
# tool the same way regardless of which check function produced it.
#   Found   - $true only when a version string was successfully extracted
#   Version - the version token (e.g. '10.0.301', 'v25.9.0') or $null
#   Note    - short reason when not found (e.g. 'not on PATH')
#   Detail  - optional extra annotation shown in parentheses (e.g. 'ARM64 build')
function New-EccToolResult {
    [CmdletBinding()]
    param(
        [bool] $Found = $false,
        [string] $Version = $null,
        [string] $Note = $null,
        [string] $Detail = $null
    )

    return [pscustomobject]@{
        Found   = $Found
        Version = $Version
        Note    = $Note
        Detail  = $Detail
    }
}

# The default check: resolve a command on PATH, run it (typically with `--version`)
# under the time budget, and extract a version token from its output. Handles the
# common "not available" shapes gracefully — absent command, Store alias stub, a
# budget overrun, or output with no recognizable version.
function Get-EccCommandToolVersion {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Command,

        [string[]] $Arguments = @('--version'),

        # Matches tokens like 10.0.301, v25.9.0, 2.55.0.windows.2, 7.6.3.
        [string] $VersionPattern = 'v?\d+(?:\.\d+)+(?:[.\-][A-Za-z0-9]+)*',

        [int] $TimeoutMs = 1000
    )

    if (-not (Test-EccCommandAvailable $Command)) {
        return New-EccToolResult -Found $false -Note 'not on PATH'
    }

    $probe = Invoke-EccToolProbe -TimeoutMs $TimeoutMs -ArgumentList @($Command, $Arguments) -ScriptBlock {
        param($tool, $toolArgs)
        & $tool @toolArgs 2>&1
    }

    if ($probe.TimedOut) {
        return New-EccToolResult -Found $false -Note 'timed out'
    }

    $text = if ($null -eq $probe.Output) { '' } else { [string] $probe.Output }

    # A bare `python`/`python3` on Windows without the real interpreter resolves to
    # a Microsoft Store "App execution alias" stub that prints guidance instead of a
    # version. Treat that as not installed rather than reporting a bogus version.
    if ($text -match 'was not found' -or $text -match 'Microsoft Store' -or $text -match 'App execution alias') {
        return New-EccToolResult -Found $false -Note 'not installed (Store alias stub)'
    }

    $match = [regex]::Match($text, $VersionPattern)
    if ($match.Success) {
        return New-EccToolResult -Found $true -Version $match.Value.Trim()
    }

    $firstLine = Get-EccFirstNonBlankLine $text
    if (-not (Test-EccStringBlank $firstLine)) {
        return New-EccToolResult -Found $true -Version $firstLine
    }

    return New-EccToolResult -Found $false -Note 'no version reported'
}

Export-ModuleMember -Function @(
    'Invoke-EccToolProbe',
    'New-EccToolResult',
    'Get-EccCommandToolVersion'
)
