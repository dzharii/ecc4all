Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

$script:EccCommandExtensions = @('.ps1', '.cmd', '.bat', '.exe', '.com', '')

function ConvertTo-EccCommandNameTokens {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Value
    )

    [regex]::Matches($Value.ToLowerInvariant(), '[a-z0-9]+') |
        ForEach-Object { $_.Value }
}

function Test-EccCommandNameMatch {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Name,

        [AllowEmptyString()]
        [string] $Filter = ''
    )

    if (Test-EccStringBlank $Filter) {
        return $true
    }

    $trimmedFilter = $Filter.Trim()
    if ([regex]::IsMatch($trimmedFilter, '[*?\[]')) {
        $wildcardText = [regex]::Replace($trimmedFilter, '\s+', '*')

        try {
            $wildcard = [System.Management.Automation.WildcardPattern]::new(
                $wildcardText,
                [System.Management.Automation.WildcardOptions]::IgnoreCase
            )
            return $wildcard.IsMatch($Name)
        }
        catch {
            throw "Invalid command-name wildcard '$Filter': $($_.Exception.Message)"
        }
    }

    $nameTokens = @(ConvertTo-EccCommandNameTokens -Value $Name)
    $filterTokens = @(ConvertTo-EccCommandNameTokens -Value $trimmedFilter)

    if ($filterTokens.Count -eq 0) {
        return $false
    }

    $nameCompact = $nameTokens -join ''
    $filterCompact = $filterTokens -join ''
    if ($nameCompact.Contains($filterCompact, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }

    $nextNameToken = 0
    foreach ($filterToken in $filterTokens) {
        $matched = $false

        for ($index = $nextNameToken; $index -lt $nameTokens.Count; $index++) {
            if ($nameTokens[$index].Contains($filterToken, [System.StringComparison]::OrdinalIgnoreCase)) {
                $matched = $true
                $nextNameToken = $index + 1
                break
            }
        }

        if (-not $matched) {
            return $false
        }
    }

    return $true
}

function Get-EccCommandSynopsis {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if (-not [string]::Equals(
            [System.IO.Path]::GetExtension($Path),
            '.ps1',
            [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }

    $content = Read-EccTextFile $Path
    $pattern = '(?ms)^[ \t]*\.SYNOPSIS[ \t]*\r?\n(?<Text>.*?)(?=^[ \t]*\.[A-Z][A-Z0-9_-]*[ \t]*\r?$|^[ \t]*#>)'
    $match = [regex]::Match($content, $pattern)

    if (-not $match.Success) {
        return $null
    }

    $synopsis = ConvertTo-EccSingleLine $match.Groups['Text'].Value
    if (Test-EccStringBlank $synopsis) {
        return $null
    }

    return $synopsis
}

function ConvertTo-EccCatalogComparablePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    try {
        $fullPath = Get-EccFullPath ([Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"')))
    }
    catch {
        return $null
    }

    $root = Get-EccPathRoot $fullPath
    if (-not [string]::Equals($fullPath, $root, [System.StringComparison]::OrdinalIgnoreCase)) {
        $fullPath = $fullPath.TrimEnd(
            [System.IO.Path]::DirectorySeparatorChar,
            [System.IO.Path]::AltDirectorySeparatorChar
        )
    }

    return $fullPath
}

function Test-EccCommandDirectoryOnPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [AllowNull()]
        [AllowEmptyString()]
        [string] $RawPath = $env:PATH
    )

    $targetPath = ConvertTo-EccCatalogComparablePath -Path $Path
    if ($null -eq $targetPath -or (Test-EccStringBlank $RawPath)) {
        return $false
    }

    $separatorPattern = ConvertTo-EccRegexLiteral ([string] [System.IO.Path]::PathSeparator)
    foreach ($entry in ($RawPath -split $separatorPattern)) {
        if (Test-EccStringBlank $entry) {
            continue
        }

        $candidate = ConvertTo-EccCatalogComparablePath -Path $entry
        if ($null -ne $candidate -and (Test-EccPathEqual $candidate $targetPath)) {
            return $true
        }
    }

    return $false
}

function Get-EccCommandCatalog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]] $Source,

        [AllowEmptyString()]
        [string] $NameFilter = '',

        [AllowNull()]
        [AllowEmptyString()]
        [string] $RawPath = $env:PATH
    )

    $entries = [System.Collections.Generic.List[object]]::new()

    foreach ($commandSource in $Source) {
        if (-not (Test-EccDirectoryPath $commandSource.Path)) {
            continue
        }

        $sourceOrder = if ($null -ne $commandSource.PSObject.Properties['Order']) {
            [int] $commandSource.Order
        }
        else {
            0
        }

        $sourceOnPath = Test-EccCommandDirectoryOnPath -Path $commandSource.Path -RawPath $RawPath
        $commandFiles = @(
            Get-ChildItem -LiteralPath $commandSource.Path -File |
                Where-Object {
                    $_.BaseName -like 'ecc-*' -and
                    ($script:EccCommandExtensions -contains $_.Extension.ToLowerInvariant()) -and
                    ($_.Extension -ne '' -or (-not $IsWindows -and
                        (Find-EccCommand -Name $_.FullName -Application)))
                }
        )

        foreach ($fileGroup in ($commandFiles | Group-Object { $_.BaseName.ToLowerInvariant() })) {
            $entrypoints = @(
                $fileGroup.Group |
                    Sort-Object @{
                        Expression = {
                            $extensionIndex = $script:EccCommandExtensions.IndexOf($_.Extension.ToLowerInvariant())
                            if ($extensionIndex -lt 0) { [int]::MaxValue } else { $extensionIndex }
                        }
                    }, Name
            )

            $name = $entrypoints[0].BaseName
            if (-not (Test-EccCommandNameMatch -Name $name -Filter $NameFilter)) {
                continue
            }

            $definitionFile = $entrypoints |
                Where-Object { $_.Extension -ieq '.ps1' } |
                Select-Object -First 1

            if ($null -eq $definitionFile) {
                $definitionFile = $entrypoints[0]
            }

            $entries.Add([pscustomobject]@{
                Name                 = $name
                Synopsis             = Get-EccCommandSynopsis -Path $definitionFile.FullName
                SourceId             = [string] $commandSource.Id
                SourceKind           = [string] $commandSource.Kind
                SourceLabel          = [string] $commandSource.Label
                SourcePath           = [string] $commandSource.Path
                Priority             = [int] $commandSource.Priority
                SourceOrder          = $sourceOrder
                OnPath               = $sourceOnPath
                DefinitionPath       = $definitionFile.FullName
                Entrypoints          = @($entrypoints.Name)
                HigherPrioritySource = $null
            })
        }
    }

    $orderedEntries = @(
        $entries |
            Sort-Object Priority, SourceOrder, Name
    )

    $preferredByName = @{}
    foreach ($entry in $orderedEntries) {
        $key = $entry.Name.ToLowerInvariant()
        if ($preferredByName.ContainsKey($key)) {
            $entry.HigherPrioritySource = $preferredByName[$key].SourceLabel
        }
        else {
            $preferredByName[$key] = $entry
        }
    }

    return $orderedEntries
}

Export-ModuleMember -Function @(
    'Test-EccCommandNameMatch',
    'Get-EccCommandSynopsis',
    'Test-EccCommandDirectoryOnPath',
    'Get-EccCommandCatalog'
)
