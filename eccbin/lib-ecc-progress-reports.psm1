#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

$journalCorePath = Join-Path $PSScriptRoot 'lib-ecc-journal-core.psm1'
Import-Module $journalCorePath -Force

$script:EccProgressReportSchema = 'ecc-progress-report/v1'
$script:EccProgressReportFilePattern = '^(?<date>\d{4}-\d{2}-\d{2})_(?<machine>[0-9A-F]{12})_(?<pid>[1-9]\d*)-progress\.md$'

function Resolve-EccProgressReportRoot {
    [CmdletBinding()]
    param(
        [string] $RootPath,

        [string] $SandboxRootPath,

        [hashtable] $EnvironmentValues
    )

    $parameters = @{
        JournalKind = 'ProgressReport'
        RootPath = $RootPath
        SandboxRootPath = $SandboxRootPath
        EnvironmentValues = $EnvironmentValues
    }
    Resolve-EccJournalRoot @parameters
}

function Get-EccUsablePhysicalAddressCandidates {
    [CmdletBinding()]
    param(
        [System.Net.NetworkInformation.NetworkInterface[]] $NetworkInterfaces
    )

    Get-EccJournalUsablePhysicalAddressCandidates -NetworkInterfaces $NetworkInterfaces
}

function Get-EccProgressMachineToken {
    [CmdletBinding()]
    param(
        [byte[][]] $PhysicalAddresses,

        [string] $MachineName = [Environment]::MachineName,

        [switch] $Detailed
    )

    $parameters = @{ MachineName = $MachineName }
    if ($PSBoundParameters.ContainsKey('PhysicalAddresses')) {
        $parameters.PhysicalAddresses = $PhysicalAddresses
    }
    $result = Get-EccJournalMachineIdentity @parameters
    if ($Detailed) {
        return $result
    }
    return $result.Token
}

function Get-EccCopilotProcessId {
    [CmdletBinding()]
    param(
        [int] $StartingProcessId = $PID,

        [object[]] $ProcessSnapshot,

        [ValidateRange(1, 256)]
        [int] $MaximumDepth = 64
    )

    $parameters = @{
        StartingProcessId = $StartingProcessId
        MaximumDepth = $MaximumDepth
    }
    if ($PSBoundParameters.ContainsKey('ProcessSnapshot')) {
        $parameters.ProcessSnapshot = $ProcessSnapshot
    }
    Get-EccJournalCopilotProcessId @parameters
}

function Get-EccProgressAgentIdentity {
    [CmdletBinding()]
    param(
        [DateTimeOffset] $Now = [DateTimeOffset]::Now,

        [string] $MachineToken,

        [int] $CopilotProcessId,

        [object[]] $ProcessSnapshot,

        [int] $StartingProcessId = $PID
    )

    $parameters = @{
        FileSuffix = 'progress'
        Now = $Now
        StartingProcessId = $StartingProcessId
    }
    if (-not (Test-EccStringBlank $MachineToken)) {
        $parameters.MachineToken = $MachineToken
    }
    if ($CopilotProcessId -gt 0) {
        $parameters.CopilotProcessId = $CopilotProcessId
    }
    if ($PSBoundParameters.ContainsKey('ProcessSnapshot')) {
        $parameters.ProcessSnapshot = $ProcessSnapshot
    }
    Get-EccJournalAgentIdentity @parameters
}

function Assert-EccProgressReportFileName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $FileName
    )

    $match = [regex]::Match(
        $FileName,
        $script:EccProgressReportFilePattern,
        [Text.RegularExpressions.RegexOptions]::CultureInvariant
    )
    if (-not $match.Success) {
        throw [ArgumentException]::new(
            "Progress-report filename '$FileName' does not match the required format."
        )
    }

    return $match
}

function Get-EccProgressReportHeader {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $AgentId
    )

    @(
        '# ECC Progress Report'
        ''
        "Schema: $script:EccProgressReportSchema"
        "Agent-ID: $AgentId"
    ) -join [Environment]::NewLine
}

function Assert-EccProgressReportHeader {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $ExpectedAgentId
    )

    $fileName = [IO.Path]::GetFileName($Path)
    Assert-EccProgressReportFileName -FileName $fileName | Out-Null
    if (-not $fileName.Equals("$ExpectedAgentId-progress.md", [StringComparison]::Ordinal)) {
        throw [System.IO.InvalidDataException]::new(
            "Progress-report filename '$fileName' does not match Agent-ID '$ExpectedAgentId'."
        )
    }

    $content = Read-EccTextFile $Path
    $match = [regex]::Match(
        $content,
        '\A# ECC Progress Report\r?\n\r?\nSchema: (?<schema>[^\r\n]+)\r?\nAgent-ID: (?<agent>[^\r\n]+)(?:\r?\n|\z)'
    )
    if (-not $match.Success) {
        throw [System.IO.InvalidDataException]::new(
            "Progress-report file '$Path' does not contain a valid header."
        )
    }

    if ($match.Groups['schema'].Value -ne $script:EccProgressReportSchema) {
        throw [System.IO.InvalidDataException]::new(
            "Progress-report file '$Path' uses unsupported schema '$($match.Groups['schema'].Value)'."
        )
    }

    if ($match.Groups['agent'].Value -ne $ExpectedAgentId) {
        throw [InvalidDataException]::new(
            "Progress-report file '$Path' has Agent-ID '$($match.Groups['agent'].Value)', expected '$ExpectedAgentId'."
        )
    }
}

function ConvertTo-EccProgressText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Value,

        [Parameter(Mandatory)]
        [string] $Name
    )

    $normalized = $Value.Replace("`r`n", "`n").Replace("`r", "`n").Trim()
    if (Test-EccStringBlank $normalized) {
        throw [ArgumentException]::new("$Name must not be empty.")
    }

    return $normalized.Replace("`n", [Environment]::NewLine)
}

function ConvertTo-EccProgressReferenceResource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $ReferenceResource
    )

    $values = @{}
    foreach ($name in @('Title', 'Url', 'Description')) {
        if ($ReferenceResource -is [Collections.IDictionary]) {
            $values[$name] = [string] $ReferenceResource[$name]
            continue
        }

        $property = $ReferenceResource.PSObject.Properties[$name]
        $values[$name] = if ($null -eq $property) {
            ''
        }
        else {
            [string] $property.Value
        }
    }

    foreach ($field in @(
        @{ Name = 'Reference resource title'; Value = $values.Title },
        @{ Name = 'Reference resource URL'; Value = $values.Url },
        @{ Name = 'Reference resource description'; Value = $values.Description }
    )) {
        if (Test-EccStringBlank $field.Value) {
            throw [ArgumentException]::new("$($field.Name) must not be empty.")
        }
        if ($field.Value -match '[\r\n]') {
            throw [ArgumentException]::new("$($field.Name) must fit on one line.")
        }
    }

    $title = ($values.Title -replace '\s+', ' ').Trim()
    $url = $values.Url.Trim()
    $description = ($values.Description -replace '\s+', ' ').Trim()
    $uri = $null
    if (
        -not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref] $uri) -or
        $uri.Scheme -notin @('http', 'https') -or
        -not $uri.IsWellFormedOriginalString()
    ) {
        throw [ArgumentException]::new(
            "Reference resource URL '$url' must be an absolute HTTP or HTTPS URL."
        )
    }

    [pscustomobject]@{
        Title = $title
        MarkdownTitle = $title.
            Replace('\', '\\').
            Replace('[', '\[').
            Replace(']', '\]')
        Url = $url
        Description = $description
    }
}

function New-EccProgressReportEntryBlock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Timestamp,

        [Parameter(Mandatory)]
        [string] $Title,

        [Parameter(Mandatory)]
        [string] $Request,

        [Parameter(Mandatory)]
        [string] $WorkPerformed,

        [string[]] $Identifiers,

        [string[]] $Decisions,

        [string[]] $FailedApproaches,

        [string] $LimitationsAndRisks,

        [string] $RecoveryNextStep,

        [object[]] $ReferenceResources,

        [Guid] $EntryId = [Guid]::Empty
    )

    $normalizedTitle = ($Title -replace '\s+', ' ').Trim()
    if (Test-EccStringBlank $normalizedTitle) {
        throw [ArgumentException]::new('Title must not be empty.')
    }

    $normalizedRequest = ConvertTo-EccProgressText -Value $Request -Name 'Request'
    $normalizedWork = ConvertTo-EccProgressText -Value $WorkPerformed -Name 'WorkPerformed'
    $resolvedEntryId = if ($EntryId -eq [Guid]::Empty) { [Guid]::NewGuid() } else { $EntryId }
    $entryIdText = $resolvedEntryId.ToString('D').ToLowerInvariant()

    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('---')
    $lines.Add('')
    $lines.Add("## $Timestamp - $normalizedTitle")
    $lines.Add('')
    $lines.Add("Entry-ID: $entryIdText")

    $normalizedIdentifiers = @(
        $Identifiers |
            Where-Object { -not (Test-EccStringBlank $_) } |
            ForEach-Object {
                $identifier = $_.Trim()
                if ($identifier -match '[\r\n]') {
                    throw [ArgumentException]::new(
                        "Identifier '$identifier' must fit on one line."
                    )
                }
                if ($identifier -match '^(?i:https?://)') {
                    throw [ArgumentException]::new(
                        "URL identifier '$identifier' must be supplied as a reference resource."
                    )
                }
                $identifier
            } |
            Select-Object -Unique
    )
    if ($normalizedIdentifiers.Count -gt 0) {
        $lines.Add("Identifiers: $($normalizedIdentifiers -join ', ')")
    }

    $lines.Add('')
    $lines.Add('Request:')
    $lines.Add($normalizedRequest)
    $lines.Add('')
    $lines.Add('Work-Performed:')
    $lines.Add($normalizedWork)

    $normalizedDecisions = @(
        $Decisions |
            Where-Object { -not (Test-EccStringBlank $_) } |
            ForEach-Object { ConvertTo-EccProgressText -Value $_ -Name 'Decision' }
    )
    if ($normalizedDecisions.Count -gt 0) {
        $lines.Add('')
        $lines.Add('Decisions:')
        if ($normalizedDecisions.Count -eq 1) {
            $lines.Add($normalizedDecisions[0])
        }
        else {
            for ($index = 0; $index -lt $normalizedDecisions.Count; $index++) {
                $lines.Add("$($index + 1). $($normalizedDecisions[$index])")
            }
        }
    }

    $normalizedFailedApproaches = @(
        $FailedApproaches |
            Where-Object { -not (Test-EccStringBlank $_) } |
            ForEach-Object {
                $failedApproach = ConvertTo-EccProgressText -Value $_ -Name 'FailedApproach'
                ($failedApproach -replace '\s+', ' ').Trim()
            }
    )
    if ($normalizedFailedApproaches.Count -gt 0) {
        $lines.Add('')
        $lines.Add('## Failed-Approaches')
        foreach ($failedApproach in $normalizedFailedApproaches) {
            $lines.Add("- $failedApproach")
        }
    }

    if (-not (Test-EccStringBlank $LimitationsAndRisks)) {
        $lines.Add('')
        $lines.Add('Limitations-And-Risks:')
        $lines.Add(
            (ConvertTo-EccProgressText -Value $LimitationsAndRisks -Name 'LimitationsAndRisks')
        )
    }

    if (-not (Test-EccStringBlank $RecoveryNextStep)) {
        $lines.Add('')
        $lines.Add('Recovery-Next-Step:')
        $lines.Add(
            (ConvertTo-EccProgressText -Value $RecoveryNextStep -Name 'RecoveryNextStep')
        )
    }

    $normalizedReferenceResources = [Collections.Generic.List[object]]::new()
    $seenReferenceUrls = [Collections.Generic.HashSet[string]]::new(
        [StringComparer]::Ordinal
    )
    foreach ($referenceResource in @($ReferenceResources)) {
        if ($null -eq $referenceResource) {
            continue
        }

        $normalizedReference = ConvertTo-EccProgressReferenceResource -ReferenceResource $referenceResource
        if ($seenReferenceUrls.Add($normalizedReference.Url)) {
            $normalizedReferenceResources.Add($normalizedReference)
        }
    }
    if ($normalizedReferenceResources.Count -gt 0) {
        $lines.Add('')
        $lines.Add('Reference-Resources:')
        foreach ($referenceResource in $normalizedReferenceResources) {
            $lines.Add(
                "- [$($referenceResource.MarkdownTitle)]($($referenceResource.Url))"
            )
            $lines.Add("  $($referenceResource.Description)")
        }
    }

    [pscustomobject]@{
        EntryId = $entryIdText
        Text = $lines -join [Environment]::NewLine
    }
}

function Get-EccProgressReportMutexName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    Get-EccJournalMutexName -Path $Path -JournalKind ProgressReport
}

function Add-EccProgressReportEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Title,

        [Parameter(Mandatory)]
        [string] $Request,

        [Parameter(Mandatory)]
        [string] $WorkPerformed,

        [string[]] $Identifiers,

        [string[]] $Decisions,

        [string[]] $FailedApproaches,

        [string] $LimitationsAndRisks,

        [string] $RecoveryNextStep,

        [object[]] $ReferenceResources,

        [Guid] $EntryId = [Guid]::Empty,

        [string] $RootPath,

        [string] $SandboxRootPath,

        [hashtable] $EnvironmentValues,

        [DateTimeOffset] $Now = [DateTimeOffset]::Now,

        [string] $MachineToken,

        [int] $CopilotProcessId,

        [object[]] $ProcessSnapshot,

        [int] $StartingProcessId = $PID,

        [ValidateRange(1, 300)]
        [int] $LockTimeoutSeconds = 5
    )

    $entryIdText = if ($EntryId -eq [Guid]::Empty) {
        $null
    }
    else {
        $EntryId.ToString('D')
    }
    $targetPath = $null
    $timestampLocal = $null
    $machineTokenSource = $null

    try {
        $rootParameters = @{
            RootPath = $RootPath
            SandboxRootPath = $SandboxRootPath
            EnvironmentValues = $EnvironmentValues
        }
        $reportRoot = Resolve-EccProgressReportRoot @rootParameters
        $targetPath = $reportRoot
        $identityParameters = @{
            Now = $Now
            StartingProcessId = $StartingProcessId
        }
        if (-not (Test-EccStringBlank $MachineToken)) {
            $identityParameters.MachineToken = $MachineToken
        }
        if ($CopilotProcessId -gt 0) {
            $identityParameters.CopilotProcessId = $CopilotProcessId
        }
        if ($PSBoundParameters.ContainsKey('ProcessSnapshot')) {
            $identityParameters.ProcessSnapshot = $ProcessSnapshot
        }

        $identity = Get-EccProgressAgentIdentity @identityParameters
        $timestampLocal = $identity.Timestamp
        $machineTokenSource = $identity.MachineTokenSource
        Assert-EccProgressReportFileName -FileName $identity.FileName | Out-Null
        $targetPath = Get-EccFullPath (Join-EccPath $reportRoot $identity.FileName)
        $entryParameters = @{
            Timestamp = $identity.Timestamp
            Title = $Title
            Request = $Request
            WorkPerformed = $WorkPerformed
            Identifiers = $Identifiers
            Decisions = $Decisions
            FailedApproaches = $FailedApproaches
            LimitationsAndRisks = $LimitationsAndRisks
            RecoveryNextStep = $RecoveryNextStep
            ReferenceResources = $ReferenceResources
            EntryId = $EntryId
        }
        $entry = New-EccProgressReportEntryBlock @entryParameters
        $validator = {
            param($Path, $ExpectedAgentId)
            Assert-EccProgressReportHeader -Path $Path -ExpectedAgentId $ExpectedAgentId
        }

        $journalParameters = @{
            RootPath = $reportRoot
            FileName = $identity.FileName
            Header = (Get-EccProgressReportHeader -AgentId $identity.AgentId)
            EntryText = $entry.Text
            EntryId = $entry.EntryId
            AgentId = $identity.AgentId
            TimestampLocal = $identity.Timestamp
            MachineTokenSource = $identity.MachineTokenSource
            JournalKind = 'ProgressReport'
            ValidateExistingFile = $validator
            LockTimeoutSeconds = $LockTimeoutSeconds
        }
        Add-EccJournalEntry @journalParameters
    }
    catch {
        [pscustomobject]@{
            Succeeded = $false
            WasDuplicate = $false
            Path = $targetPath
            EntryId = $entryIdText
            AgentId = $null
            TimestampLocal = $timestampLocal
            MachineTokenSource = $machineTokenSource
            Warning = $_.Exception.Message
        }
    }
}

function Get-EccProgressReportEntries {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $content = Read-EccTextFile $Path
    $blocks = [regex]::Split($content, '(?m)^---\s*\r?\n')
    for ($blockIndex = 1; $blockIndex -lt $blocks.Count; $blockIndex++) {
        $block = $blocks[$blockIndex].Trim()
        if (Test-EccStringBlank $block) {
            continue
        }

        $heading = [regex]::Match(
            $block,
            '\A## (?<timestamp>\S+) - (?<title>[^\r\n]+)\r?\n'
        )
        if (-not $heading.Success) {
            continue
        }

        $entryIdMatch = [regex]::Match($block, '(?m)^Entry-ID: (?<id>[0-9a-f-]{36})\r?$')
        if (-not $entryIdMatch.Success) {
            continue
        }

        $identifiersMatch = [regex]::Match($block, '(?m)^Identifiers: (?<values>[^\r\n]+)\r?$')
        $fields = @{}
        $fieldMatches = [regex]::Matches(
            $block,
            '(?m)^(?:(?<colonName>Request|Work-Performed|Decisions|Limitations-And-Risks|Recovery-Next-Step|Reference-Resources):|## (?<headingName>Failed-Approaches))[ \t]*\r?$'
        )
        for ($fieldIndex = 0; $fieldIndex -lt $fieldMatches.Count; $fieldIndex++) {
            $fieldMatch = $fieldMatches[$fieldIndex]
            $fieldName = if ($fieldMatch.Groups['colonName'].Success) {
                $fieldMatch.Groups['colonName'].Value
            }
            else {
                $fieldMatch.Groups['headingName'].Value
            }
            $valueStart = $fieldMatch.Index + $fieldMatch.Length
            $valueEnd = if ($fieldIndex + 1 -lt $fieldMatches.Count) {
                $fieldMatches[$fieldIndex + 1].Index
            }
            else {
                $block.Length
            }
            $fields[$fieldName] =
                $block.Substring($valueStart, $valueEnd - $valueStart).Trim()
        }

        $timestamp = [DateTimeOffset]::MinValue
        [DateTimeOffset]::TryParseExact(
            $heading.Groups['timestamp'].Value,
            'yyyy-MM-ddTHH:mm:sszzz',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref] $timestamp
        ) | Out-Null

        $referenceResources = @(
            if ($fields.ContainsKey('Reference-Resources')) {
                $referenceMatches = [regex]::Matches(
                    [string] $fields['Reference-Resources'],
                    '(?m)^- \[(?<title>(?:\\.|[^\\\]])*)\]\((?<url>https?://[^\r\n]+)\)\r?\n {2,}(?<description>[^\r\n]+)\r?$'
                )
                foreach ($referenceMatch in $referenceMatches) {
                    [pscustomobject]@{
                        Title = $referenceMatch.Groups['title'].Value.
                            Replace('\\', '\').
                            Replace('\[', '[').
                            Replace('\]', ']')
                        Url = $referenceMatch.Groups['url'].Value
                        Description = $referenceMatch.Groups['description'].Value
                    }
                }
            }
        )
        $failedApproaches = @(
            if ($fields.ContainsKey('Failed-Approaches')) {
                $failedApproachMatches = [regex]::Matches(
                    [string] $fields['Failed-Approaches'],
                    '(?m)^- (?<value>[^\r\n]+)\r?$'
                )
                foreach ($failedApproachMatch in $failedApproachMatches) {
                    $failedApproachMatch.Groups['value'].Value
                }
            }
        )

        [pscustomobject]@{
            Path = Get-EccFullPath $Path
            Timestamp = $timestamp
            Title = $heading.Groups['title'].Value
            EntryId = $entryIdMatch.Groups['id'].Value
            Identifiers = if ($identifiersMatch.Success) {
                @($identifiersMatch.Groups['values'].Value -split ', ')
            }
            else {
                @()
            }
            Request = [string] $fields['Request']
            WorkPerformed = [string] $fields['Work-Performed']
            Decisions = [string] $fields['Decisions']
            FailedApproaches = $failedApproaches
            LimitationsAndRisks = [string] $fields['Limitations-And-Risks']
            RecoveryNextStep = [string] $fields['Recovery-Next-Step']
            ReferenceResources = $referenceResources
            RawText = $block
        }
    }
}

function Get-EccProgressReportFiles {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RootPath,

        [ValidateRange(1, 36500)]
        [int] $Days = 7,

        [DateTimeOffset] $Now = [DateTimeOffset]::Now,

        [switch] $IncludeInvalid
    )

    if (-not (Test-EccDirectoryPath $RootPath)) {
        return
    }

    $latestDate = $Now.Date
    $earliestDate = $latestDate.AddDays(-($Days - 1))
    foreach ($file in Get-ChildItem -LiteralPath $RootPath -Filter '*.md' -File) {
        if ($file.Name.IndexOf('progress', [StringComparison]::OrdinalIgnoreCase) -lt 0) {
            continue
        }

        $match = [regex]::Match(
            $file.Name,
            $script:EccProgressReportFilePattern,
            [Text.RegularExpressions.RegexOptions]::CultureInvariant
        )
        if (-not $match.Success) {
            if ($IncludeInvalid) {
                if (Test-EccProgressReportV1Header -Path $file.FullName) {
                    $leadingDate = Get-EccProgressFileLeadingDate -FileName $file.Name
                    $withinWindow = (
                        $null -ne $leadingDate -and
                        $leadingDate -ge $earliestDate -and
                        $leadingDate -le $latestDate
                    )
                    [pscustomobject]@{
                        Path = $file.FullName
                        FileName = $file.Name
                        Date = $leadingDate
                        IsValid = $false
                        Searchable = $withinWindow
                        Reason = 'Filename does not match the progress-report shard contract.'
                    }
                }
            }
            continue
        }

        $fileDate = [DateTime]::MinValue
        $parsed = [DateTime]::TryParseExact(
            $match.Groups['date'].Value,
            'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref] $fileDate
        )
        if (-not $parsed) {
            if ($IncludeInvalid) {
                if (Test-EccProgressReportV1Header -Path $file.FullName) {
                    [pscustomobject]@{
                        Path = $file.FullName
                        FileName = $file.Name
                        Date = $null
                        IsValid = $false
                        Searchable = $false
                        Reason = 'Filename date is not a valid local calendar date.'
                    }
                }
            }
            continue
        }

        if ($fileDate -lt $earliestDate -or $fileDate -gt $latestDate) {
            continue
        }

        [pscustomobject]@{
            Path = $file.FullName
            FileName = $file.Name
            Date = $fileDate
            IsValid = $true
            Searchable = $true
            Reason = $null
        }
    }
}

function Get-EccProgressFileLeadingDate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $FileName
    )

    $match = [regex]::Match($FileName, '^(?<date>\d{4}-\d{2}-\d{2})_')
    if (-not $match.Success) {
        return $null
    }

    $date = [DateTime]::MinValue
    if (
        [DateTime]::TryParseExact(
            $match.Groups['date'].Value,
            'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref] $date
        )
    ) {
        return $date
    }

    return $null
}

function Test-EccProgressReportV1Header {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    try {
        $stream = [IO.FileStream]::new(
            $Path,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            [IO.FileShare]::ReadWrite
        )
        try {
            $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8, $true, 1024, $true)
            try {
                $heading = $reader.ReadLine()
                $blank = $reader.ReadLine()
                $schema = $reader.ReadLine()
                return (
                    $heading -eq '# ECC Progress Report' -and
                    $blank -eq '' -and
                    $schema -eq "Schema: $script:EccProgressReportSchema"
                )
            }
            finally {
                $reader.Dispose()
            }
        }
        finally {
            $stream.Dispose()
        }
    }
    catch {
        return $false
    }
}

function Get-EccProgressQueryTermWeight {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Term
    )

    if (
        $Term -match '^(?i:(?:PR|WI|BUILD|INC)#\d+)$' -or
        $Term -match '^(?i:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$' -or
        $Term -match '^/subscriptions/' -or
        $Term -match '^\d{8}\.[A-Z]+\.[A-Z]\d{2}$'
    ) {
        return 500
    }

    if (
        $Term -match '^(?i:https?)://' -or
        $Term -match '^[^/\s]+/[^/\s]+/[^/\s]+$'
    ) {
        return 300
    }

    if ($Term -match '[\\/]' -or $Term -match '\.') {
        return 200
    }

    return 100
}

function Get-EccProgressReportCandidateScore {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Entry,

        [Parameter(Mandatory)]
        [string[]] $QueryTerms,

        [DateTimeOffset] $Now = [DateTimeOffset]::Now
    )

    $score = 0
    $referenceResourcesProperty = $Entry.PSObject.Properties['ReferenceResources']
    $referenceResources = if ($null -eq $referenceResourcesProperty) {
        @()
    }
    else {
        @($referenceResourcesProperty.Value)
    }
    $referenceUrls = @(
        $referenceResources |
            Where-Object { $null -ne $_ } |
            ForEach-Object { [string] $_.Url }
    )
    $identifierText = @($Entry.Identifiers) -join ', '
    $failedApproachesProperty = $Entry.PSObject.Properties['FailedApproaches']
    $failedApproaches = if ($null -eq $failedApproachesProperty) {
        @()
    }
    else {
        @($failedApproachesProperty.Value)
    }
    $referenceText = @(
        $referenceResources |
            Where-Object { $null -ne $_ } |
            ForEach-Object { "$($_.Title)`n$($_.Description)" }
    ) -join [Environment]::NewLine
    $generalText = @(
        $Entry.Title,
        $Entry.Request,
        $Entry.WorkPerformed,
        $Entry.Decisions,
        ($failedApproaches -join [Environment]::NewLine),
        $Entry.LimitationsAndRisks,
        $Entry.RecoveryNextStep,
        $referenceText
    ) -join [Environment]::NewLine

    foreach ($term in $QueryTerms) {
        if (Test-EccStringBlank $term) {
            continue
        }

        $identifierWeight = Get-EccProgressQueryTermWeight -Term $term
        $hasExactReferenceUrl = @(
            $referenceUrls |
                Where-Object {
                    [string]::Equals($_, $term, [StringComparison]::Ordinal)
                }
        ).Count -gt 0
        if ($hasExactReferenceUrl) {
            $score += $identifierWeight
        }
        elseif ($identifierText.IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $score += $identifierWeight
        }
        elseif ($generalText.IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $score += 20
        }
    }

    if ($Entry.Timestamp -is [DateTimeOffset] -and $Entry.Timestamp -ne [DateTimeOffset]::MinValue) {
        $ageDays = [Math]::Max(0, ($Now - $Entry.Timestamp).TotalDays)
        $score += [Math]::Max(0, [Math]::Floor(9 - ($ageDays / 4)))
    }

    return [int] $score
}

Export-ModuleMember -Function @(
    'Resolve-EccProgressReportRoot',
    'Get-EccUsablePhysicalAddressCandidates',
    'Get-EccProgressMachineToken',
    'Get-EccCopilotProcessId',
    'Get-EccProgressAgentIdentity',
    'Assert-EccProgressReportFileName',
    'Get-EccProgressReportHeader',
    'Assert-EccProgressReportHeader',
    'New-EccProgressReportEntryBlock',
    'Get-EccProgressReportMutexName',
    'Add-EccProgressReportEntry',
    'Get-EccProgressReportFiles',
    'Get-EccProgressReportEntries',
    'Get-EccProgressReportCandidateScore'
)
