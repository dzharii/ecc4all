Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

function Get-EccCurrentUserAlias {
    [CmdletBinding()]
    param()

    if ($env:ECC_USER_ALIAS) { return $env:ECC_USER_ALIAS }
    return [Environment]::UserName
}

function Get-EccUserRootPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    Join-EccPath $RepositoryRoot 'user'
}

function Get-EccUserProfilePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserAlias
    )

    if ($UserAlias -cne $UserAlias.Trim() -or $UserAlias -notmatch '^[^<>:"/\\|?*\x00-\x1f]+$' -or
        $UserAlias -in '.', '..', 'template-user-home' -or $UserAlias.EndsWith('.') -or
        $UserAlias -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
        throw 'Invalid or reserved ecc user alias.'
    }
    Join-EccPath (Get-EccUserRootPath -RepositoryRoot $RepositoryRoot) $UserAlias
}

function Initialize-EccDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if (Test-EccDirectoryPath $Path) {
        return $false
    }

    New-EccDirectory $Path
    return $true
}

function Initialize-EccFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [AllowEmptyString()]
        [string] $Content = ''
    )

    if (Test-EccFilePath $Path) {
        return $false
    }

    Write-EccTextFile -Path $Path -Content $Content
    return $true
}

function Add-EccPathEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $resolvedPath = Get-EccFullPath $Path

    if (-not (Test-EccDirectoryPath $resolvedPath)) {
        throw "Cannot add missing directory to PATH: $resolvedPath"
    }

    $separator = [System.IO.Path]::PathSeparator
    $currentEntries = @()

    if (-not (Test-EccStringBlank $env:PATH)) {
        $currentEntries = $env:PATH -split (ConvertTo-EccRegexLiteral ([string] $separator))
    }

    $alreadyExists = $false

    foreach ($entry in $currentEntries) {
        if (Test-EccStringBlank $entry) {
            continue
        }

        try {
            $entryFullPath = Get-EccFullPath $entry
        }
        catch {
            continue
        }

        if (Test-EccPathEqual $entryFullPath $resolvedPath) {
            $alreadyExists = $true
            break
        }
    }

    if ($alreadyExists) {
        return $false
    }

    if (Test-EccStringBlank $env:PATH) {
        $env:PATH = $resolvedPath
    }
    else {
        $env:PATH = $resolvedPath + $separator + $env:PATH
    }

    return $true
}

# Defines the ECC-managed session PATH entries in priority order (highest first).
# User-level locations intentionally outrank shared ECC locations: the user's
# folder and the user's eccbin come first so personal entry points (vibe.cmd /
# vibe.ps1) and personal utilities are discovered before the shared, system-wide
# ECC commands. The repository root and repository eccbin follow so project-level
# and shared system commands remain discoverable after the user's own.
function Get-EccSessionPathEntries {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $userFolder = Get-EccFullPath $UserProfilePath
    $userBin = Get-EccFullPath (Join-EccPath $UserProfilePath 'eccbin')
    $repoRoot = Get-EccFullPath $RepositoryRoot
    $repoBin = Get-EccFullPath (Join-EccPath $RepositoryRoot 'eccbin')

    return @($userFolder, $userBin, $repoRoot, $repoBin)
}

function Initialize-EccSessionPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $separator = [System.IO.Path]::PathSeparator

    # Normalizes a path into a case-insensitive comparison key: a full path with any
    # trailing directory separator removed, lowercased. Lets us treat the same
    # directory with and without a trailing slash as one entry on Windows.
    $normalizeKey = {
        param([string] $Value)

        try {
            $full = Get-EccFullPath $Value
        }
        catch {
            return $null
        }

        $trimmed = $full.TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
        if (Test-EccStringBlank $trimmed) {
            $trimmed = $full
        }

        return $trimmed
    }

    # Only add managed directories that actually exist on disk.
    $managedEntries = @(
        Get-EccSessionPathEntries -RepositoryRoot $RepositoryRoot -UserProfilePath $UserProfilePath |
        Where-Object { Test-EccDirectoryPath $_ }
    )

    $comparer = if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
    $managedKeys = [System.Collections.Generic.HashSet[string]]::new($comparer)
    foreach ($entry in $managedEntries) {
        $key = & $normalizeKey $entry
        if ($null -ne $key) {
            [void] $managedKeys.Add($key)
        }
    }

    # Preserve every existing non-managed entry in its original relative order,
    # dropping empties and any stale occurrence of a ECC-managed path so managed
    # paths appear only once, in the canonical prefix.
    $preservedEntries = [System.Collections.Generic.List[string]]::new()
    if (-not (Test-EccStringBlank $env:PATH)) {
        foreach ($entry in ($env:PATH -split (ConvertTo-EccRegexLiteral ([string] $separator)))) {
            if (Test-EccStringBlank $entry) {
                continue
            }

            $key = & $normalizeKey $entry
            if ($null -ne $key -and $managedKeys.Contains($key)) {
                continue
            }

            $preservedEntries.Add($entry)
        }
    }

    $finalEntries = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in $managedEntries) {
        $finalEntries.Add($entry)
    }
    foreach ($entry in $preservedEntries) {
        $finalEntries.Add($entry)
    }

    $env:PATH = [string]::Join($separator, $finalEntries)
}

function Set-EccUserLocation {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    if (-not (Test-EccDirectoryPath $UserProfilePath)) {
        throw "User profile folder does not exist: $UserProfilePath"
    }

    Set-Location -LiteralPath $UserProfilePath
}

Export-ModuleMember -Function @(
    'Get-EccCurrentUserAlias',
    'Get-EccUserRootPath',
    'Get-EccUserProfilePath',
    'Initialize-EccDirectory',
    'Initialize-EccFile',
    'Add-EccPathEntry',
    'Get-EccSessionPathEntries',
    'Initialize-EccSessionPath',
    'Set-EccUserLocation'
)