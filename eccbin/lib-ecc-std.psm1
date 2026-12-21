Set-StrictMode -Version Latest

function Test-EccStringBlank {
    <#
    .SYNOPSIS
        Tests whether a string is null, empty, or whitespace.

    .DESCRIPTION
        This names the intent directly instead of exposing the .NET static call at each use.
    #>
    param(
        [AllowNull()]
        [string] $Value
    )

    return [string]::IsNullOrWhiteSpace($Value)
}

function Get-EccParentPath {
    <#
    .SYNOPSIS
        Returns one or more parent path levels.

    .DESCRIPTION
        Unlike Split-Path, this accepts a level count without nested command expressions.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path,

        [ValidateRange(1, 100)]
        [int] $Levels = 1
    )

    $result = $Path
    for ($level = 0; $level -lt $Levels; $level++) {
        $result = Split-Path -Path $result -Parent
    }

    return $result
}

function Join-EccPath {
    <#
    .SYNOPSIS
        Joins any number of path segments.

    .DESCRIPTION
        Unlike repeated Join-Path calls, this accepts all segments in one expression.
        Invalid or rooted later segments still follow .NET Path.Combine semantics.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path,

        [Parameter(Position = 1, ValueFromRemainingArguments)]
        [string[]] $ChildPath = @()
    )

    $segments = @($Path) + @($ChildPath)
    return [System.IO.Path]::Combine([string[]] $segments)
}

function Get-EccFullPath {
    <#
    .SYNOPSIS
        Resolves a path to its absolute form.

    .DESCRIPTION
        This hides the .NET call behind the same ECC naming used by path policy helpers.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path
    )

    return [System.IO.Path]::GetFullPath($Path)
}

function Get-EccPathRoot {
    <#
    .SYNOPSIS
        Returns the filesystem root for a path.

    .DESCRIPTION
        This gives the .NET operation a readable ECC-level name and preserves roots as supplied.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path
    )

    return [System.IO.Path]::GetPathRoot($Path)
}

function Test-EccPathEqual {
    <#
    .SYNOPSIS
        Compares two paths with platform-appropriate casing rules.

    .DESCRIPTION
        Unlike string -eq, this explicitly normalizes full paths and ignores case only on Windows.
    #>
    param(
        [AllowNull()]
        [string] $Left,

        [AllowNull()]
        [string] $Right
    )

    $comparison = if ($IsWindows) {
        [StringComparison]::OrdinalIgnoreCase
    }
    else {
        [StringComparison]::Ordinal
    }

    if (Test-EccStringBlank $Left -or Test-EccStringBlank $Right) {
        return [string]::Equals($Left, $Right, $comparison)
    }

    $leftFull = Get-EccFullPath $Left
    $rightFull = Get-EccFullPath $Right
    return [string]::Equals($leftFull, $rightFull, $comparison)
}

function Test-EccPathFullyQualified {
    <#
    .SYNOPSIS
        Tests whether a path is fully qualified.

    .DESCRIPTION
        This names the .NET rooted-path check and keeps callers free of type syntax.
    #>
    param(
        [AllowNull()]
        [string] $Path
    )

    if (Test-EccStringBlank $Path) {
        return $false
    }

    return [System.IO.Path]::IsPathFullyQualified($Path)
}

function Test-EccFilePath {
    <#
    .SYNOPSIS
        Tests whether a literal path names a file.

    .DESCRIPTION
        Unlike a bare Test-Path call, wildcard characters are always treated as literal text.
    #>
    param(
        [AllowNull()]
        [string] $Path
    )

    return -not (Test-EccStringBlank $Path) -and
        (Test-Path -LiteralPath $Path -PathType Leaf)
}

function Test-EccDirectoryPath {
    <#
    .SYNOPSIS
        Tests whether a literal path names a directory.

    .DESCRIPTION
        Unlike a bare Test-Path call, wildcard characters are always treated as literal text.
    #>
    param(
        [AllowNull()]
        [string] $Path
    )

    return -not (Test-EccStringBlank $Path) -and
        (Test-Path -LiteralPath $Path -PathType Container)
}

function New-EccDirectory {
    <#
    .SYNOPSIS
        Creates a directory when it is absent.

    .DESCRIPTION
        This is an idempotent, no-output form of New-Item for directory creation.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path
    )

    if (-not (Test-EccDirectoryPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function New-EccParentDirectory {
    <#
    .SYNOPSIS
        Creates the parent directory required by a file path.

    .DESCRIPTION
        This combines parent resolution and idempotent directory creation into one operation.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path
    )

    $parentPath = Get-EccParentPath $Path
    if (-not (Test-EccStringBlank $parentPath)) {
        New-EccDirectory $parentPath
    }
}

function Remove-EccPathIfExists {
    <#
    .SYNOPSIS
        Removes an existing file, directory, or link.

    .DESCRIPTION
        Missing paths are ignored, while real removal errors still fail for the caller.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path,

        [switch] $Recurse
    )

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) {
        return
    }

    Remove-Item -LiteralPath $Path -Force -Recurse:$Recurse
}

function Get-EccSymbolicLinkTarget {
    <#
    .SYNOPSIS
        Resolves a literal symbolic-link target.

    .DESCRIPTION
        Unlike directly reading LinkTarget, this returns an absolute target for
        symbolic links and directory junctions, and null for ordinary paths.
    #>
    param(
        [AllowNull()]
        [string] $Path
    )

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item -or
        ($item.LinkType -ne 'SymbolicLink' -and $item.LinkType -ne 'Junction')) {
        return $null
    }

    $target = [string] $item.Target
    if (-not [System.IO.Path]::IsPathRooted($target)) {
        $target = Join-EccPath (Get-EccParentPath $Path) $target
    }

    return Get-EccFullPath $target
}

function Read-EccTextFile {
    <#
    .SYNOPSIS
        Reads a literal text file as one string.

    .DESCRIPTION
        Unlike Get-Content's default behavior, this always returns raw text without line splitting.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path
    )

    return [System.IO.File]::ReadAllText($Path)
}

function Write-EccTextFile {
    <#
    .SYNOPSIS
        Writes text exactly to a literal file path.

    .DESCRIPTION
        The supplied string is written without formatting or extra newline; -Atomic uses a temporary file and move.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path,

        [Parameter(Mandatory, Position = 1)]
        [AllowEmptyString()]
        [string] $Content,

        [switch] $Atomic
    )

    New-EccParentDirectory $Path
    if (-not $Atomic) {
        [System.IO.File]::WriteAllText($Path, $Content)
        return
    }

    $temporaryPath = "$Path.tmp-$PID"
    try {
        [System.IO.File]::WriteAllText($temporaryPath, $Content)
        Move-Item -LiteralPath $temporaryPath -Destination $Path -Force
    }
    finally {
        Remove-EccPathIfExists $temporaryPath
    }
}

function Read-EccJsonFile {
    <#
    .SYNOPSIS
        Reads a JSON document from a file.

    .DESCRIPTION
        This combines raw text loading and JSON parsing, with optional hashtable output.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path,

        [switch] $AsHashtable
    )

    return (Read-EccTextFile $Path | ConvertFrom-Json -AsHashtable:$AsHashtable)
}

function Write-EccJsonFile {
    <#
    .SYNOPSIS
        Writes an object as JSON to a file.

    .DESCRIPTION
        This keeps serialization and file output together, with explicit depth and optional atomic replacement.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Path,

        [Parameter(Mandatory, Position = 1)]
        [object] $Value,

        [int] $Depth = 32,

        [switch] $Compress,

        [switch] $Atomic
    )

    $serializeArguments = @{
        InputObject = $Value
        Depth = $Depth
        Compress = $Compress
    }
    $content = ConvertTo-Json @serializeArguments
    Write-EccTextFile -Path $Path -Content $content -Atomic:$Atomic
}

function Find-EccCommand {
    <#
    .SYNOPSIS
        Finds the first matching command without throwing when absent.

    .DESCRIPTION
        Unlike Get-Command, this has predictable single-result-or-null behavior for launcher checks.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Name,

        [switch] $Application
    )

    $commandArguments = @{
        Name = $Name
        ErrorAction = 'SilentlyContinue'
    }
    if ($Application) {
        $commandArguments.CommandType = 'Application'
    }

    return Get-Command @commandArguments | Select-Object -First 1
}

function Test-EccCommandAvailable {
    <#
    .SYNOPSIS
        Tests whether a command can be resolved.

    .DESCRIPTION
        This returns a Boolean directly instead of requiring command objects or exception handling.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Name,

        [switch] $Application
    )

    return $null -ne (Find-EccCommand -Name $Name -Application:$Application)
}

function Import-EccModules {
    <#
    .SYNOPSIS
        Imports one or more PowerShell modules consistently.

    .DESCRIPTION
    This centralizes force reload into the global command scope and propagates import failures to the caller.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string[]] $Path
    )

    Import-Module -Name $Path -Force -Global
}

function Invoke-EccNativeCommand {
    <#
    .SYNOPSIS
        Runs a native command and captures its output and exit code.

    .DESCRIPTION
        This returns one predictable record; Assert-EccExitCode handles failure policy separately.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Command,

        [Parameter(Position = 1)]
        [string[]] $Arguments = @()
    )

    $output = & $Command @Arguments 2>&1
    return [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output = @($output)
        CommandLine = $Command + ' ' + ($Arguments -join ' ')
    }
}

function Assert-EccExitCode {
    <#
    .SYNOPSIS
        Throws when a native exit code is not successful.

    .DESCRIPTION
        This standardizes exit-code checks without making native-command execution itself policy-specific.
    #>
    param(
        [Parameter(Mandatory, Position = 0)]
        [int] $ExitCode,

        [string] $Message = 'Native command failed.',

        [AllowNull()]
        [object[]] $Output = $null
    )

    if ($ExitCode -eq 0) {
        return
    }

    $detail = (($Output | ForEach-Object { [string] $_ }) -join "`n").Trim()
    if (-not (Test-EccStringBlank $detail)) {
        $Message = "$Message $detail"
    }

    throw "$Message Exit code: $ExitCode."
}

function ConvertTo-EccSingleLine {
    <#
    .SYNOPSIS
        Converts text to trimmed, single-spaced content.

    .DESCRIPTION
        Unlike a plain Trim call, this also collapses line breaks and repeated whitespace.
    #>
    param(
        [AllowNull()]
        [object] $Value
    )

    if ($null -eq $Value) {
        return ''
    }

    return ([string] $Value -replace '\s+', ' ').Trim()
}

function Get-EccFirstNonBlankLine {
    <#
    .SYNOPSIS
        Returns the first nonblank trimmed line from text or output lines.

    .DESCRIPTION
        This combines splitting, blank filtering, and first-item selection used in tool output parsing.
    #>
    param(
        [AllowNull()]
        [object[]] $Value
    )

    foreach ($item in $Value) {
        foreach ($line in ([string] $item -split '\r?\n')) {
            $trimmed = $line.Trim()
            if (-not (Test-EccStringBlank $trimmed)) {
                return $trimmed
            }
        }
    }

    return $null
}

function ConvertTo-EccRegexLiteral {
    <#
    .SYNOPSIS
        Escapes text for literal regular-expression matching.

    .DESCRIPTION
        This names the intent at call sites instead of exposing the Regex static method.
    #>
    param(
        [AllowNull()]
        [string] $Value
    )

    return [regex]::Escape([string] $Value)
}

function New-EccTemporaryDirectory {
    <#
    .SYNOPSIS
        Creates a uniquely named temporary directory.

    .DESCRIPTION
        This provides a consistent temp-root location and optional readable prefix for disposable work.
    #>
    param(
        [string] $Prefix = 'ecc-'
    )

    $path = Join-EccPath ([System.IO.Path]::GetTempPath()) ($Prefix + [guid]::NewGuid().ToString('N'))
    New-EccDirectory $path
    return $path
}

Export-ModuleMember -Function @(
    'Test-EccStringBlank',
    'Get-EccParentPath',
    'Join-EccPath',
    'Get-EccFullPath',
    'Get-EccPathRoot',
    'Test-EccPathEqual',
    'Test-EccPathFullyQualified',
    'Test-EccFilePath',
    'Test-EccDirectoryPath',
    'New-EccDirectory',
    'New-EccParentDirectory',
    'Remove-EccPathIfExists',
    'Get-EccSymbolicLinkTarget',
    'Read-EccTextFile',
    'Write-EccTextFile',
    'Read-EccJsonFile',
    'Write-EccJsonFile',
    'Find-EccCommand',
    'Test-EccCommandAvailable',
    'Import-EccModules',
    'Invoke-EccNativeCommand',
    'Assert-EccExitCode',
    'ConvertTo-EccSingleLine',
    'Get-EccFirstNonBlankLine',
    'ConvertTo-EccRegexLiteral',
    'New-EccTemporaryDirectory'
)
