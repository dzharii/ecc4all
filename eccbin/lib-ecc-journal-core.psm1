#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

function Test-EccJournalPathContainedBy {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $Root
    )

    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $separator = [IO.Path]::DirectorySeparatorChar
    $normalizedPath = (Get-EccFullPath $Path).TrimEnd($separator, [IO.Path]::AltDirectorySeparatorChar)
    $normalizedRoot = (Get-EccFullPath $Root).TrimEnd($separator, [IO.Path]::AltDirectorySeparatorChar)
    return $normalizedPath.Equals($normalizedRoot, $comparison) -or
        $normalizedPath.StartsWith($normalizedRoot + $separator, $comparison)
}

function Get-EccCurrentHomePath {
    if (-not (Test-EccStringBlank $env:HOME)) {
        return $env:HOME
    }
    if (-not (Test-EccStringBlank $HOME)) {
        return $HOME
    }
    return ''
}

function Expand-EccJournalHomePath {
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [string] $HomePath
    )

    if ($Path -eq '~') {
        if (Test-EccStringBlank $HomePath) {
            throw [InvalidOperationException]::new(
                "Cannot expand '~' in journal root because HOME is not set."
            )
        }
        return $HomePath
    }

    if ($Path.StartsWith('~/') -or $Path.StartsWith('~\')) {
        if (Test-EccStringBlank $HomePath) {
            throw [InvalidOperationException]::new(
                "Cannot expand '$Path' in journal root because HOME is not set."
            )
        }
        $relative = $Path.Substring(2)
        if (Test-EccStringBlank $relative) {
            return $HomePath
        }
        return Join-EccPath $HomePath $relative
    }

    return $Path
}

function Get-EccJournalStorageRoot {
    [CmdletBinding()]
    param(
        [string] $RootPath,

        [hashtable] $EnvironmentValues
    )

    $values = if ($null -ne $EnvironmentValues) {
        $EnvironmentValues
    }
    else {
        @{
            ECC_JOURNAL_ROOT = [Environment]::GetEnvironmentVariable('ECC_JOURNAL_ROOT')
            HOME = Get-EccCurrentHomePath
        }
    }

    $configuredJournalRoot = if ($values -is [Collections.IDictionary]) {
        [string] $values['ECC_JOURNAL_ROOT']
    }
    else {
        ''
    }
    $homePath = if ($values -is [Collections.IDictionary]) { [string] $values['HOME'] } else { '' }

    if (-not (Test-EccStringBlank $RootPath)) {
        $expandedRoot = Expand-EccJournalHomePath -Path $RootPath -HomePath $homePath
        return Get-EccFullPath $expandedRoot
    }
    if (-not (Test-EccStringBlank $configuredJournalRoot)) {
        $expandedConfigured = Expand-EccJournalHomePath -Path $configuredJournalRoot -HomePath $homePath
        return Get-EccFullPath $expandedConfigured
    }
    if (-not (Test-EccStringBlank $homePath)) {
        return Get-EccFullPath (Join-EccPath $homePath '.ecc' 'journals')
    }

    throw [InvalidOperationException]::new(
        'No journal root was configured. Set ECC_JOURNAL_ROOT or pass RootPath.'
    )
}

function Resolve-EccJournalRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('ProgressReport', 'NoteJournal')]
        [string] $JournalKind,

        [string] $RootPath,

        [string] $SandboxRootPath,

        [hashtable] $EnvironmentValues
    )

    if (-not (Test-EccStringBlank $SandboxRootPath)) {
        return Get-EccFullPath $SandboxRootPath
    }

    $storageArguments = @{
        RootPath = $RootPath
        EnvironmentValues = $EnvironmentValues
    }
    $storageRoot = Get-EccJournalStorageRoot @storageArguments
    $journalDirectory = if ($JournalKind -eq 'ProgressReport') {
        'progress-reports'
    }
    else {
        'notes'
    }

    return Get-EccFullPath (Join-EccPath $storageRoot $journalDirectory)
}

function Get-EccJournalSha256Token {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [byte[]] $Bytes,

        [ValidateRange(1, 64)]
        [int] $Length = 12
    )

    $hash = [Security.Cryptography.SHA256]::HashData($Bytes)
    return ([Convert]::ToHexString($hash)).Substring(0, $Length)
}

function Test-EccJournalNetworkInterfaceSuitable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Net.NetworkInformation.NetworkInterface] $NetworkInterface
    )

    $excludedTypes = @(
        [Net.NetworkInformation.NetworkInterfaceType]::Loopback,
        [Net.NetworkInformation.NetworkInterfaceType]::Tunnel,
        [Net.NetworkInformation.NetworkInterfaceType]::Ppp,
        [Net.NetworkInformation.NetworkInterfaceType]::Unknown
    )
    return $NetworkInterface.NetworkInterfaceType -notin $excludedTypes
}

function Sort-EccJournalAddressCandidatesOrdinal {
    [CmdletBinding()]
    param(
        [object[]] $Candidates
    )

    $sorted = [Collections.Generic.List[object]]::new()
    foreach ($candidate in @($Candidates)) {
        $insertAt = $sorted.Count
        for ($index = 0; $index -lt $sorted.Count; $index++) {
            if (
                [StringComparer]::Ordinal.Compare(
                    [string] $candidate.SortKey,
                    [string] $sorted[$index].SortKey
                ) -lt 0
            ) {
                $insertAt = $index
                break
            }
        }
        $sorted.Insert($insertAt, $candidate)
    }

    return @($sorted)
}

function Get-EccJournalUsablePhysicalAddressCandidates {
    [CmdletBinding()]
    param(
        [System.Net.NetworkInformation.NetworkInterface[]] $NetworkInterfaces
    )

    $interfaces = if ($null -ne $NetworkInterfaces) {
        $NetworkInterfaces
    }
    else {
        [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
    }

    $addresses = foreach ($networkInterface in $interfaces) {
        if (-not (Test-EccJournalNetworkInterfaceSuitable -NetworkInterface $networkInterface)) {
            continue
        }

        $bytes = $networkInterface.GetPhysicalAddress().GetAddressBytes()
        if (
            $bytes.Length -ne 6 -or
            -not ($bytes | Where-Object { $_ -ne 0 })
        ) {
            continue
        }

        [pscustomobject]@{
            SortKey = [Convert]::ToHexString($bytes)
            Bytes = $bytes
        }
    }

    return @(Sort-EccJournalAddressCandidatesOrdinal -Candidates @($addresses))
}

function Get-EccJournalMachineIdentity {
    [CmdletBinding()]
    param(
        [byte[][]] $PhysicalAddresses,

        [string] $MachineName = [Environment]::MachineName
    )

    $candidates = if ($PSBoundParameters.ContainsKey('PhysicalAddresses')) {
        foreach ($address in $PhysicalAddresses) {
            $bytes = [byte[]] $address
            if (
                $bytes.Length -ne 6 -or
                -not ($bytes | Where-Object { $_ -ne 0 })
            ) {
                continue
            }

            [pscustomobject]@{
                SortKey = [Convert]::ToHexString($bytes)
                Bytes = $bytes
            }
        }
    }
    else {
        Get-EccJournalUsablePhysicalAddressCandidates
    }

    $selectedCandidate = @(
        Sort-EccJournalAddressCandidatesOrdinal -Candidates @($candidates)
    ) | Select-Object -First 1
    if ($null -ne $selectedCandidate) {
        return [pscustomobject]@{
            Token = Get-EccJournalSha256Token -Bytes $selectedCandidate.Bytes
            Source = 'PhysicalAddress'
        }
    }

    $normalizedMachineName = $MachineName.Trim().ToUpperInvariant()
    if (Test-EccStringBlank $normalizedMachineName) {
        throw [InvalidOperationException]::new(
            'No usable physical address or machine name is available for the machine token.'
        )
    }

    Write-Verbose 'No usable physical address was found; using the normalized machine-name fallback.'
    $tokenArguments = @{
        Bytes = [Text.Encoding]::UTF8.GetBytes($normalizedMachineName)
    }
    return [pscustomobject]@{
        Token = Get-EccJournalSha256Token @tokenArguments
        Source = 'MachineName'
    }
}

function Get-EccJournalProcessRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int] $ProcessId
    )

    if ($IsLinux) {
        try {
            $status = [IO.File]::ReadAllText("/proc/$ProcessId/status")
        }
        catch [IO.IOException] {
            return $null
        }
        $parent = [regex]::Match($status, '(?m)^PPid:[ 	]*(\d+)$')
        if (-not $parent.Success) { return $null }
        # Linux may report Copilot's process name as MainThread. Match the
        # executable instead; generic thread names do not identify Copilot.
        $executablePath = Get-EccSymbolicLinkTarget -Path "/proc/$ProcessId/exe"
        return [pscustomobject]@{
            ProcessId = $ProcessId
            ParentProcessId = [int]$parent.Groups[1].Value
            Name = [IO.Path]::GetFileName([string] $executablePath)
        }
    }

    $process = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $ProcessId"
    if ($null -eq $process) {
        return $null
    }

    [pscustomobject]@{
        ProcessId = [int] $process.ProcessId
        ParentProcessId = [int] $process.ParentProcessId
        Name = [string] $process.Name
    }
}

function Get-EccJournalCopilotProcessId {
    [CmdletBinding()]
    param(
        [int] $StartingProcessId = $PID,

        [object[]] $ProcessSnapshot,

        [ValidateRange(1, 256)]
        [int] $MaximumDepth = 64
    )

    if ($StartingProcessId -le 0) {
        throw [ArgumentOutOfRangeException]::new(
            'StartingProcessId',
            'Starting process ID must be greater than zero.'
        )
    }

    $snapshotById = @{}
    if ($PSBoundParameters.ContainsKey('ProcessSnapshot')) {
        foreach ($process in $ProcessSnapshot) {
            $snapshotById[[int] $process.ProcessId] = $process
        }
    }

    $visited = [Collections.Generic.HashSet[int]]::new()
    $currentProcessId = $StartingProcessId
    for ($depth = 0; $depth -lt $MaximumDepth; $depth++) {
        if (-not $visited.Add($currentProcessId)) {
            throw [InvalidOperationException]::new(
                "Process ancestry contains a loop at process ID $currentProcessId."
            )
        }

        $process = if ($PSBoundParameters.ContainsKey('ProcessSnapshot')) {
            $snapshotById[$currentProcessId]
        }
        else {
            Get-EccJournalProcessRecord -ProcessId $currentProcessId
        }

        if ($null -eq $process) {
            break
        }

        if (
            [string]$process.Name -in 'copilot', 'copilot.exe'
        ) {
            $copilotProcessId = [int] $process.ProcessId
            if ($copilotProcessId -le 0) {
                throw [InvalidOperationException]::new(
                    'Resolved Copilot process ID must be greater than zero.'
                )
            }

            return $copilotProcessId
        }

        $parentProcessId = [int] $process.ParentProcessId
        if ($parentProcessId -le 0) {
            break
        }
        $currentProcessId = $parentProcessId
    }

    throw [InvalidOperationException]::new(
        "No Copilot ancestor was found within $MaximumDepth process levels."
    )
}

function Get-EccJournalAgentIdentity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('progress', 'notes')]
        [string] $FileSuffix,

        [DateTimeOffset] $Now = [DateTimeOffset]::Now,

        [string] $MachineToken,

        [int] $CopilotProcessId,

        [object[]] $ProcessSnapshot,

        [int] $StartingProcessId = $PID
    )

    $machineIdentity = if (Test-EccStringBlank $MachineToken) {
        Get-EccJournalMachineIdentity
    }
    else {
        [pscustomobject]@{
            Token = $MachineToken.ToUpperInvariant()
            Source = 'Provided'
        }
    }
    $resolvedMachineToken = $machineIdentity.Token
    if ($resolvedMachineToken -notmatch '^[0-9A-F]{12}$') {
        throw [ArgumentException]::new(
            'Machine token must contain exactly 12 uppercase hexadecimal characters.'
        )
    }

    $resolvedCopilotProcessId = if ($CopilotProcessId -gt 0) {
        $CopilotProcessId
    }
    else {
        $processArguments = @{
            StartingProcessId = $StartingProcessId
        }
        if ($PSBoundParameters.ContainsKey('ProcessSnapshot')) {
            $processArguments.ProcessSnapshot = $ProcessSnapshot
        }
        try {
            Get-EccJournalCopilotProcessId @processArguments
        }
        catch [InvalidOperationException] {
            if ($_.Exception.Message -notmatch '^No Copilot ancestor') {
                throw
            }
            $StartingProcessId
        }
    }
    if ($resolvedCopilotProcessId -le 0) {
        throw [ArgumentOutOfRangeException]::new(
            'StartingProcessId',
            'Process ID must be greater than zero.'
        )
    }

    $localDate = $Now.ToString(
        'yyyy-MM-dd',
        [Globalization.CultureInfo]::InvariantCulture
    )
    $agentId = '{0}_{1}_{2}' -f $localDate, $resolvedMachineToken, $resolvedCopilotProcessId
    [pscustomobject]@{
        AgentId = $agentId
        FileName = "$agentId-$FileSuffix.md"
        LocalDate = $localDate
        Timestamp = $Now.ToString(
            'yyyy-MM-ddTHH:mm:sszzz',
            [Globalization.CultureInfo]::InvariantCulture
        )
        MachineToken = $resolvedMachineToken
        MachineTokenSource = $machineIdentity.Source
        CopilotProcessId = $resolvedCopilotProcessId
        CapturedAt = $Now
    }
}

function Get-EccJournalMutexName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [ValidateSet('ProgressReport', 'NoteJournal')]
        [string] $JournalKind
    )

    $normalizedPath = (Get-EccFullPath $Path).ToUpperInvariant()
    $tokenArguments = @{
        Bytes = [Text.Encoding]::UTF8.GetBytes($normalizedPath)
        Length = 24
    }
    $token = Get-EccJournalSha256Token @tokenArguments
    return "Local\Ecc$JournalKind-$token"
}

function Add-EccJournalEntry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RootPath,

        [Parameter(Mandatory)]
        [string] $FileName,

        [Parameter(Mandatory)]
        [string] $Header,

        [Parameter(Mandatory)]
        [string] $EntryText,

        [Parameter(Mandatory)]
        [string] $EntryId,

        [Parameter(Mandatory)]
        [string] $AgentId,

        [Parameter(Mandatory)]
        [string] $TimestampLocal,

        [Parameter(Mandatory)]
        [string] $MachineTokenSource,

        [Parameter(Mandatory)]
        [ValidateSet('ProgressReport', 'NoteJournal')]
        [string] $JournalKind,

        [Parameter(Mandatory)]
        [scriptblock] $ValidateExistingFile,

        [ValidateRange(1, 300)]
        [int] $LockTimeoutSeconds = 5
    )

    $targetPath = $null
    $mutex = $null
    $hasMutex = $false
    try {
        if ($EntryId -notmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') {
            throw [ArgumentException]::new('EntryId must be a lowercase D-format GUID.')
        }

        $normalizedRoot = Get-EccFullPath $RootPath
        $targetPath = Get-EccFullPath (Join-EccPath $normalizedRoot $FileName)
        if (-not (Test-EccJournalPathContainedBy -Path $targetPath -Root $normalizedRoot)) {
            throw [InvalidOperationException]::new(
                "Target path '$targetPath' escaped journal root '$normalizedRoot'."
            )
        }

        $mutexName = Get-EccJournalMutexName -Path $targetPath -JournalKind $JournalKind
        $mutex = [Threading.Mutex]::new($false, $mutexName)
        try {
            $hasMutex = $mutex.WaitOne([TimeSpan]::FromSeconds($LockTimeoutSeconds))
        }
        catch [Threading.AbandonedMutexException] {
            $hasMutex = $true
        }
        if (-not $hasMutex) {
            throw [TimeoutException]::new(
                "Timed out after $LockTimeoutSeconds seconds waiting to append '$targetPath'."
            )
        }

        [IO.Directory]::CreateDirectory($normalizedRoot) | Out-Null
        $fileExists = Test-EccFilePath $targetPath
        if ($fileExists) {
            $fileInfo = Get-Item -LiteralPath $targetPath
            if ($fileInfo.Length -gt 0) {
                & $ValidateExistingFile $targetPath $AgentId
                $existingContent = Read-EccTextFile $targetPath
                $entryPattern = '(?m)^Entry-ID: {0}\r?$' -f (ConvertTo-EccRegexLiteral $EntryId)
                if ([regex]::IsMatch($existingContent, $entryPattern)) {
                    return [pscustomobject]@{
                        Succeeded = $true
                        WasDuplicate = $true
                        Path = $targetPath
                        EntryId = $EntryId
                        AgentId = $AgentId
                        TimestampLocal = $TimestampLocal
                        MachineTokenSource = $MachineTokenSource
                        Warning = $null
                    }
                }
            }
        }

        $encoding = [Text.UTF8Encoding]::new($false)
        $stream = [IO.FileStream]::new(
            $targetPath,
            [IO.FileMode]::OpenOrCreate,
            [IO.FileAccess]::ReadWrite,
            [IO.FileShare]::Read
        )
        try {
            $stream.Seek(0, [IO.SeekOrigin]::End) | Out-Null
            $payload = if ($stream.Length -eq 0) {
                $Header +
                    [Environment]::NewLine +
                    [Environment]::NewLine +
                    $EntryText +
                    [Environment]::NewLine
            }
            else {
                [Environment]::NewLine +
                    [Environment]::NewLine +
                    $EntryText +
                    [Environment]::NewLine
            }
            $payloadBytes = $encoding.GetBytes($payload)
            $stream.Write($payloadBytes, 0, $payloadBytes.Length)
            $stream.Flush($true)
        }
        finally {
            $stream.Dispose()
        }

        [pscustomobject]@{
            Succeeded = $true
            WasDuplicate = $false
            Path = $targetPath
            EntryId = $EntryId
            AgentId = $AgentId
            TimestampLocal = $TimestampLocal
            MachineTokenSource = $MachineTokenSource
            Warning = $null
        }
    }
    catch {
        [pscustomobject]@{
            Succeeded = $false
            WasDuplicate = $false
            Path = if ($null -ne $targetPath) { $targetPath } else { $RootPath }
            EntryId = $EntryId
            AgentId = $AgentId
            TimestampLocal = $TimestampLocal
            MachineTokenSource = $MachineTokenSource
            Warning = $_.Exception.Message
        }
    }
    finally {
        if ($hasMutex -and $null -ne $mutex) {
            $mutex.ReleaseMutex()
        }
        if ($null -ne $mutex) {
            $mutex.Dispose()
        }
    }
}

Export-ModuleMember -Function @(
    'Test-EccJournalPathContainedBy',
    'Get-EccCurrentHomePath',
    'Expand-EccJournalHomePath',
    'Get-EccJournalStorageRoot',
    'Resolve-EccJournalRoot',
    'Get-EccJournalSha256Token',
    'Get-EccJournalUsablePhysicalAddressCandidates',
    'Get-EccJournalMachineIdentity',
    'Get-EccJournalCopilotProcessId',
    'Get-EccJournalAgentIdentity',
    'Get-EccJournalMutexName',
    'Add-EccJournalEntry'
)
