Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# lib-ecc-sysinfo.psm1
#
# Read-only helpers that enrich the ECC "whoami" output with facts the operating
# system already knows about the current user and machine (corporate identity,
# security groups, locale/timezone). Every probe here is optional and defensive:
# the whoami command must stay fast to initialize, so each individual command is
# run under a hard time budget and any failure (or a command that overruns the
# budget) is reported and skipped rather than allowed to block or crash startup.

# Runs a single scriptblock under a hard wall-clock budget in a private runspace.
# Returns a structured result so the caller can decide whether to render or skip:
#   Ok        - $true only when the command completed within budget with no errors
#   Value     - the command's output (only meaningful when Ok is $true)
#   Error     - a short human-readable reason when Ok is $false
#   ElapsedMs - measured wall-clock time
#   TimedOut  - $true when the command exceeded the budget and was abandoned
#
# The budget matters: we never want a slow or hung command to lengthen ECC
# initialization, so anything over the budget is abandoned and excluded. Each
# command is probed independently, so one slow/failed probe never affects another.
function Invoke-EccFastProbe {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [scriptblock] $ScriptBlock,

        [int] $TimeoutMs = 1000
    )

    $result = [ordered]@{
        Name      = $Name
        Ok        = $false
        Value     = $null
        Error     = $null
        ElapsedMs = 0
        TimedOut  = $false
    }

    $shell = [powershell]::Create()
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    try {
        [void] $shell.AddScript($ScriptBlock)
        $async = $shell.BeginInvoke()

        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs)) {
            $stopwatch.Stop()
            $result.TimedOut = $true
            $result.ElapsedMs = $stopwatch.ElapsedMilliseconds
            $result.Error = "Exceeded ${TimeoutMs}ms budget; skipped."
            try { $shell.Stop() } catch { }
            return [pscustomobject] $result
        }

        $output = $shell.EndInvoke($async)
        $stopwatch.Stop()
        $result.ElapsedMs = $stopwatch.ElapsedMilliseconds

        if ($shell.HadErrors) {
            $errorText = (@($shell.Streams.Error) | ForEach-Object { $_.ToString() }) -join '; '
            if (Test-EccStringBlank $errorText) {
                $errorText = 'Command reported an error.'
            }
            $result.Error = ConvertTo-EccSingleLine $errorText
            return [pscustomobject] $result
        }

        $result.Ok = $true
        $result.Value = $output
        return [pscustomobject] $result
    }
    catch {
        $stopwatch.Stop()
        $result.ElapsedMs = $stopwatch.ElapsedMilliseconds
        $result.Error = $_.Exception.Message
        return [pscustomobject] $result
    }
    finally {
        $shell.Dispose()
    }
}

# Normalizes a probe's output into a single trimmed string (probes return object
# arrays), or $null when there is nothing usable. Keeps the section functions tidy.
function ConvertTo-EccProbeString {
    [CmdletBinding()]
    param(
        [AllowNull()]
        $Value
    )

    if ($null -eq $Value) {
        return $null
    }

    $text = ConvertTo-EccSingleLine ((@($Value) | ForEach-Object { [string] $_ }) -join ' ')

    if (Test-EccStringBlank $text) {
        return $null
    }

    return $text
}

# Section A — corporate identity. The down-level DOMAIN\user is read straight from
# the environment (instant, never fails). The display name comes from the LogonUI
# registry value and the UPN from `whoami`, each probed so a missing value is
# skipped gracefully without hiding the rest.
function Get-EccIdentityDetails {
    [CmdletBinding()]
    param(
        [int] $TimeoutMs = 1000
    )

    if (-not $IsWindows) {
        return [pscustomobject]@{
            DisplayName = $null
            DownLevel   = [Environment]::UserName
            Upn         = $null
            UpnError    = $null
        }
    }

    $downLevel = $null
    if (-not (Test-EccStringBlank $env:USERNAME)) {
        if (Test-EccStringBlank $env:USERDOMAIN) {
            $downLevel = $env:USERNAME
        }
        else {
            $downLevel = "$($env:USERDOMAIN)\$($env:USERNAME)"
        }
    }

    $upnProbe = Invoke-EccFastProbe -Name 'whoami /upn' -TimeoutMs $TimeoutMs -ScriptBlock { whoami /upn }

    # Display name comes from the LogonUI registry value (fast and reliable on
    # Entra-joined machines, where WMI Win32_UserAccount.FullName is typically
    # blank). Missing key / empty value is handled gracefully and skipped.
    $displayNameProbe = Invoke-EccFastProbe -Name 'display name' -TimeoutMs $TimeoutMs -ScriptBlock {
        (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI' -Name 'LastLoggedOnDisplayName' -ErrorAction Stop).LastLoggedOnDisplayName
    }

    return [pscustomobject]@{
        DisplayName = if ($displayNameProbe.Ok) { ConvertTo-EccProbeString -Value $displayNameProbe.Value } else { $null }
        DownLevel   = $downLevel
        Upn         = if ($upnProbe.Ok) { ConvertTo-EccProbeString -Value $upnProbe.Value } else { $null }
        UpnError    = if ($upnProbe.Ok) { $null } else { $upnProbe.Error }
    }
}

# Section D — locale/timezone. Pure in-process .NET lookups (effectively instant),
# still probed for uniform error handling and to honour the same time budget.
function Get-EccEnvironmentDetails {
    [CmdletBinding()]
    param(
        [int] $TimeoutMs = 1000
    )

    $tzProbe = Invoke-EccFastProbe -Name 'timezone' -TimeoutMs $TimeoutMs -ScriptBlock {
        [System.TimeZoneInfo]::Local.DisplayName
    }
    $cultureProbe = Invoke-EccFastProbe -Name 'culture' -TimeoutMs $TimeoutMs -ScriptBlock {
        (Get-Culture).Name
    }
    $uiCultureProbe = Invoke-EccFastProbe -Name 'ui-culture' -TimeoutMs $TimeoutMs -ScriptBlock {
        (Get-UICulture).Name
    }

    # HC_TERMINAL_ID gives the address of the terminal that Herdr manages.
    $herdrTerminalId = if (Test-EccStringBlank $env:HC_TERMINAL_ID) {
        $null
    }
    else {
        $env:HC_TERMINAL_ID.Trim()
    }

    return [pscustomobject]@{
        TimeZone       = if ($tzProbe.Ok) { ConvertTo-EccProbeString -Value $tzProbe.Value } else { $null }
        TimeZoneError  = if ($tzProbe.Ok) { $null } else { $tzProbe.Error }
        Culture        = if ($cultureProbe.Ok) { ConvertTo-EccProbeString -Value $cultureProbe.Value } else { $null }
        CultureError   = if ($cultureProbe.Ok) { $null } else { $cultureProbe.Error }
        UiCulture      = if ($uiCultureProbe.Ok) { ConvertTo-EccProbeString -Value $uiCultureProbe.Value } else { $null }
        UiCultureError = if ($uiCultureProbe.Ok) { $null } else { $uiCultureProbe.Error }
        HerdrTerminalId = $herdrTerminalId
    }
}

function ConvertTo-EccAbsoluteDirectoryPath {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Value
    )

    if (Test-EccStringBlank $Value) {
        return $null
    }

    $candidate = $Value.Trim().Trim('"')
    if (-not (Test-EccPathFullyQualified $candidate)) {
        throw 'The directory is not an absolute path.'
    }

    $fullPath = Get-EccFullPath $candidate
    $rootPath = Get-EccPathRoot $fullPath

    if (-not [string]::Equals($fullPath, $rootPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        $fullPath = $fullPath.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
    }

    return $fullPath
}

function Get-EccDirectoryPathResult {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Value
    )

    try {
        return [pscustomobject]@{
            Path = ConvertTo-EccAbsoluteDirectoryPath -Value $Value
            Error = $null
        }
    }
    catch {
        return [pscustomobject]@{
            Path = $null
            Error = $_.Exception.Message
        }
    }
}

function Resolve-EccLaunchDirectory {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $InvocationDirectory,

        [AllowNull()]
        [AllowEmptyString()]
        [string] $InheritedLaunchDirectory,

        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $invocation = Get-EccDirectoryPathResult -Value $InvocationDirectory
    $inherited = Get-EccDirectoryPathResult -Value $InheritedLaunchDirectory
    $userProfile = Get-EccDirectoryPathResult -Value $UserProfilePath

    $selectedPath = $null
    $source = 'Unavailable'

    if (-not (Test-EccStringBlank $invocation.Path)) {
        $invokedFromUserProfile = (
            -not (Test-EccStringBlank $userProfile.Path) -and
            (Test-EccPathEqual $invocation.Path $userProfile.Path)
        )

        if ($invokedFromUserProfile -and -not (Test-EccStringBlank $inherited.Path)) {
            $selectedPath = $inherited.Path
            $source = 'Inherited'
        }
        else {
            $selectedPath = $invocation.Path
            $source = 'Invocation'
        }
    }
    elseif (-not (Test-EccStringBlank $inherited.Path)) {
        $selectedPath = $inherited.Path
        $source = 'Inherited'
    }

    return [pscustomobject]@{
        Path = $selectedPath
        Source = $source
        InvocationPath = $invocation.Path
        InvocationError = $invocation.Error
        InheritedPath = $inherited.Path
        InheritedError = $inherited.Error
        UserProfilePath = $userProfile.Path
        UserProfileError = $userProfile.Error
    }
}

function Get-EccLaunchContext {
    [CmdletBinding()]
    param()

    # Launch context is informational metadata only. Invalid or stale values
    # must never prevent ECC startup or authorize work in that directory.
    $rawValue = $env:ECC_LAUNCH_DIRECTORY
    if (Test-EccStringBlank $rawValue) {
        return [pscustomobject]@{
            RawValue = $rawValue
            Path = $null
            Exists = $false
            Error = $null
        }
    }

    $normalized = Get-EccDirectoryPathResult -Value $rawValue

    if (-not (Test-EccStringBlank $normalized.Path)) {
        return [pscustomobject]@{
            RawValue = $rawValue
            Path = $normalized.Path
            Exists = Test-EccDirectoryPath $normalized.Path
            Error = $null
        }
    }

    return [pscustomobject]@{
        RawValue = $rawValue
        Path = $null
        Exists = $false
        Error = $normalized.Error
    }
}

Export-ModuleMember -Function @(
    'Invoke-EccFastProbe',
    'ConvertTo-EccProbeString',
    'Get-EccIdentityDetails',
    'Get-EccEnvironmentDetails',
    'Resolve-EccLaunchDirectory',
    'Get-EccLaunchContext'
)
