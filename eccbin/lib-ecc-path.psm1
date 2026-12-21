Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

function ConvertTo-EccNormalizedDirectoryPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if (Test-EccStringBlank $Path) {
        throw 'A blank PATH entry was requested.'
    }

    $candidate = $Path.Trim().Trim('"')
    if ($candidate.Contains(';')) {
        throw 'The ECC repository path cannot contain a semicolon.'
    }

    $fullPath = Get-EccFullPath $candidate
    $root = Get-EccPathRoot $fullPath

    if (-not [string]::Equals($fullPath, $root, [System.StringComparison]::OrdinalIgnoreCase)) {
        $fullPath = $fullPath.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
    }

    return $fullPath
}

function ConvertTo-EccComparablePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    $candidate = $Value.Trim().Trim('"')
    if (Test-EccStringBlank $candidate) {
        return ''
    }

    $candidate = [Environment]::ExpandEnvironmentVariables($candidate)

    try {
        if (Test-EccPathFullyQualified $candidate) {
            $candidate = Get-EccFullPath $candidate
        }
    }
    catch {
        return $candidate.TrimEnd('\', '/')
    }

    $root = Get-EccPathRoot $candidate
    if (-not [string]::Equals($candidate, $root, [System.StringComparison]::OrdinalIgnoreCase)) {
        $candidate = $candidate.TrimEnd('\', '/')
    }

    return $candidate
}

function Test-EccPathEntryPresent {
    [CmdletBinding()]
    param(
        [AllowEmptyString()]
        [string] $RawPath,

        [Parameter(Mandatory)]
        [string] $TargetPath
    )

    $targetComparable = ConvertTo-EccComparablePath -Value $TargetPath

    foreach ($entry in ($RawPath -split ';')) {
        if (Test-EccStringBlank $entry) {
            continue
        }

        $entryComparable = ConvertTo-EccComparablePath -Value $entry
        if ([string]::Equals(
                $entryComparable,
                $targetComparable,
                [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Get-EccUserPathState {
    [CmdletBinding()]
    param(
        [string] $RegistrySubKey = 'Environment'
    )

    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegistrySubKey, $false)
    if ($null -eq $key) {
        throw "Could not open HKCU\$RegistrySubKey."
    }

    try {
        $options = [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
        $value = $key.GetValue('Path', $null, $options)
        $exists = $null -ne $value
        $kind = if ($exists) {
            $key.GetValueKind('Path')
        }
        else {
            [Microsoft.Win32.RegistryValueKind]::ExpandString
        }

        return [pscustomobject]@{
            Exists = $exists
            RawPath = if ($exists) { [string] $value } else { '' }
            Kind = $kind
        }
    }
    finally {
        $key.Dispose()
    }
}

function Get-EccLauncherDiscoveryClassification {
    [CmdletBinding()]
    param(
        [string[]] $DiscoveredLauncherPaths = @(),

        [Parameter(Mandatory)]
        [string] $TargetLauncherPath,

        [Parameter(Mandatory)]
        [bool] $TargetInUserPath
    )

    # Command discovery is process-scoped, so it is evaluated together with
    # persistent user PATH state rather than treated as proof of installation.
    $targetLauncher = Get-EccFullPath $TargetLauncherPath
    $resolvedPaths = @(
        $DiscoveredLauncherPaths |
            Where-Object { -not (Test-EccStringBlank $_) } |
            ForEach-Object { Get-EccFullPath $_ } |
            Select-Object -Unique
    )
    $targetDiscovered = $false
    $alternatePaths = @()

    foreach ($launcherPath in $resolvedPaths) {
        if (Test-EccPathEqual $launcherPath $targetLauncher) {
            $targetDiscovered = $true
        }
        else {
            $alternatePaths += $launcherPath
        }
    }

    $outcome = if ($alternatePaths.Count -gt 0) {
        'Conflict'
    }
    elseif ($TargetInUserPath) {
        'AlreadyInstalled'
    }
    else {
        'Continue'
    }

    return [pscustomobject]@{
        Outcome = $outcome
        TargetDiscovered = $targetDiscovered
        TargetInUserPath = $TargetInUserPath
        DiscoveredPaths = $resolvedPaths
        AlternatePaths = @($alternatePaths)
    }
}

function Get-EccUserPathConfirmationDecision {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Response
    )

    if (Test-EccStringBlank $Response) {
        return 'Accept'
    }

    switch ($Response.Trim().ToLowerInvariant()) {
        { $_ -in @('y', 'yes') } { return 'Accept' }
        { $_ -in @('n', 'no') } { return 'Decline' }
        default { return 'Invalid' }
    }
}

function Restore-EccUserPathValue {
    param(
        [Parameter(Mandatory)]
        [Microsoft.Win32.RegistryKey] $RegistryKey,

        [Parameter(Mandatory)]
        [bool] $ValueExisted,

        [AllowEmptyString()]
        [string] $RawPath,

        [Parameter(Mandatory)]
        [Microsoft.Win32.RegistryValueKind] $Kind
    )

    if ($ValueExisted) {
        $RegistryKey.SetValue('Path', $RawPath, $Kind)
    }
    else {
        $RegistryKey.DeleteValue('Path', $false)
    }
}

function Add-EccUserPathEntry {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string] $TargetPath,

        [string] $RegistrySubKey = 'Environment',

        [scriptblock] $AfterWriteTestHook
    )

    # Raw registry text is preserved because expanding and rewriting it would
    # destroy user-authored references such as %USERPROFILE%.
    $normalizedTarget = ConvertTo-EccNormalizedDirectoryPath -Path $TargetPath

    if (-not (Test-EccDirectoryPath $normalizedTarget)) {
        throw "The ECC repository directory does not exist: $normalizedTarget"
    }

    $launcherPath = Join-EccPath $normalizedTarget 'ecc.cmd'
    if (-not (Test-EccFilePath $launcherPath)) {
        throw "ecc.cmd was not found in the ECC repository root: $normalizedTarget"
    }

    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegistrySubKey, $true)
    if ($null -eq $key) {
        throw "Could not open HKCU\$RegistrySubKey for writing."
    }

    try {
        $options = [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
        $originalValue = $key.GetValue('Path', $null, $options)
        $pathExisted = $null -ne $originalValue
        $rawPath = if ($pathExisted) { [string] $originalValue } else { '' }
        $valueKind = if ($pathExisted) {
            $key.GetValueKind('Path')
        }
        else {
            [Microsoft.Win32.RegistryValueKind]::ExpandString
        }

        if ($valueKind -notin @(
                [Microsoft.Win32.RegistryValueKind]::String,
                [Microsoft.Win32.RegistryValueKind]::ExpandString)) {
            throw "HKCU\$RegistrySubKey\Path has unsupported registry type: $valueKind."
        }

        if (Test-EccPathEntryPresent -RawPath $rawPath -TargetPath $normalizedTarget) {
            return [pscustomobject]@{
                Changed = $false
                AlreadyPresent = $true
                Before = $rawPath
                After = $rawPath
                Kind = $valueKind
                TargetPath = $normalizedTarget
                Warning = $null
            }
        }

        $newPath = if (Test-EccStringBlank $rawPath) {
            $normalizedTarget
        }
        elseif ($rawPath.EndsWith(';')) {
            "$rawPath$normalizedTarget"
        }
        else {
            "$rawPath;$normalizedTarget"
        }

        if ($newPath.Length -gt 32767) {
            throw 'The requested user PATH would exceed the Windows environment-variable length limit.'
        }

        if (-not $PSCmdlet.ShouldProcess("HKCU\$RegistrySubKey\Path", "Append $normalizedTarget")) {
            return [pscustomobject]@{
                Changed = $false
                AlreadyPresent = $false
                Before = $rawPath
                After = $rawPath
                Kind = $valueKind
                TargetPath = $normalizedTarget
                Warning = 'WhatIf'
            }
        }

        $key.SetValue('Path', $newPath, $valueKind)

        if ($null -ne $AfterWriteTestHook) {
            & $AfterWriteTestHook $key $newPath
        }

        $writtenPath = [string] $key.GetValue('Path', '', $options)
        $writtenKind = $key.GetValueKind('Path')

        if ($writtenPath -cne $newPath -or $writtenKind -ne $valueKind) {
            if ($writtenPath -ceq $newPath) {
                $restoreArguments = @{
                    RegistryKey = $key
                    ValueExisted = $pathExisted
                    RawPath = $rawPath
                    Kind = $valueKind
                }
                Restore-EccUserPathValue @restoreArguments

                $restoredValue = $key.GetValue('Path', $null, $options)
                $restoredExists = $null -ne $restoredValue
                $restoredCorrectly = if ($pathExisted) {
                    $restoredExists -and
                        ([string] $restoredValue) -ceq $rawPath -and
                        $key.GetValueKind('Path') -eq $valueKind
                }
                else {
                    -not $restoredExists
                }

                if (-not $restoredCorrectly) {
                    throw 'User PATH verification failed and the original value could not be restored.'
                }

                throw 'User PATH verification failed; the original value was restored.'
            }

            throw 'User PATH verification failed after another writer changed the value; no rollback was attempted.'
        }

        return [pscustomobject]@{
            Changed = $true
            AlreadyPresent = $false
            Before = $rawPath
            After = $newPath
            Kind = $valueKind
            TargetPath = $normalizedTarget
            Warning = $null
        }
    }
    finally {
        $key.Dispose()
    }
}

function Send-EccEnvironmentChangedMessage {
    [CmdletBinding()]
    param()

    # The broadcast notifies compatible applications about persisted settings;
    # it cannot replace the environment block of an existing parent process.
    if (-not ([System.Management.Automation.PSTypeName]'EccEnvironmentBroadcast').Type) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class EccEnvironmentBroadcast
{
    [DllImport("user32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    public static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
        uint flags, uint timeout, out UIntPtr result);
}
'@ | Out-Null
    }

    $result = [UIntPtr]::Zero
    $sendResult = [EccEnvironmentBroadcast]::SendMessageTimeout(
        [IntPtr] 0xffff,
        0x001A,
        [UIntPtr]::Zero,
        'Environment',
        0x0002,
        5000,
        [ref] $result
    )

    if ($sendResult -eq [IntPtr]::Zero) {
        $errorCode = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw [System.ComponentModel.Win32Exception]::new(
            $errorCode,
            'Windows did not confirm the environment-change broadcast.'
        )
    }
}

Export-ModuleMember -Function @(
    'ConvertTo-EccNormalizedDirectoryPath',
    'ConvertTo-EccComparablePath',
    'Test-EccPathEntryPresent',
    'Get-EccUserPathState',
    'Get-EccLauncherDiscoveryClassification',
    'Get-EccUserPathConfirmationDecision',
    'Add-EccUserPathEntry',
    'Send-EccEnvironmentChangedMessage'
)
