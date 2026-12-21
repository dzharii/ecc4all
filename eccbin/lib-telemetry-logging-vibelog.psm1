Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# lib-telemetry-logging-vibelog.psm1
#
# The session-log ("vibe.log") telemetry used by vibe.ps1. Two jobs live here:
#   1. Initialize-VibeLog - point logging at a log file, (re)create it empty for a
#      fresh session, and write a small header (start marker, script folder,
#      log path, PowerShell/OS version).
#   2. Write-VibeLog - append one timestamped, level-tagged line to that log file
#      and (unless suppressed) echo it to the console in a level-appropriate colour.
#
# The active log-file path is remembered in module scope by Initialize-VibeLog, so
# callers set it once and then just call Write-VibeLog. Logging is deliberately
# best-effort: a failure to write the file never throws, so it cannot break a session.

# The log file every Write-VibeLog call appends to. $null until Initialize-VibeLog
# sets it; while it is $null, Write-VibeLog still echoes to the console.
$script:VibeLogPath = $null

# (Re)creates the log file empty for a fresh session and remembers its path for all
# later Write-VibeLog calls, then writes a short header. Call this once at start-up.
function Initialize-VibeLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$LogPath,
        # Optional: recorded in the header so the log shows which script produced it.
        [string]$ScriptFolderPath
    )

    $script:VibeLogPath = $LogPath

    # Recreate/truncate the log to empty on every start; later writes append.
    try {
        Write-EccTextFile -Path $LogPath -Content ''
    }
    catch {
        Write-Host "WARNING: failed to (re)create vibe.log at ${LogPath}: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    Write-VibeLog "==== Vibe session starting ====" INFO
    if (-not (Test-EccStringBlank $ScriptFolderPath)) {
        Write-VibeLog "Script folder: $ScriptFolderPath" INFO
    }
    Write-VibeLog "Log file: $LogPath" INFO
    Write-VibeLog "PowerShell $($PSVersionTable.PSVersion) on $([System.Environment]::OSVersion.VersionString)" INFO
}

# Appends one timestamped "[time] [LEVEL] message" line to the current log file and,
# unless -NoConsole is given, echoes it to the console (ERROR=red, WARN=yellow, else
# gray). Never throws: a file-write failure is downgraded to a console warning.
function Write-VibeLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [switch]$NoConsole
    )

    $timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff zzz')
    $line = "[$timestamp] [$Level] $Message"

    if (-not (Test-EccStringBlank $script:VibeLogPath)) {
        try {
            Add-Content -LiteralPath $script:VibeLogPath -Value $line -Encoding UTF8
        }
        catch {
            # Never let a logging failure break the session.
            Write-Host "WARNING: failed to append to vibe.log: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }

    if (-not $NoConsole) {
        switch ($Level) {
            'ERROR' { Write-Host $line -ForegroundColor Red }
            'WARN'  { Write-Host $line -ForegroundColor Yellow }
            default { Write-Host $line -ForegroundColor Gray }
        }
    }
}

Export-ModuleMember -Function @(
    'Initialize-VibeLog',
    'Write-VibeLog'
)
