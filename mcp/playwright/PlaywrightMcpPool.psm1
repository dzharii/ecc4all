#requires -Version 7.0

Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force

function Resolve-PlaywrightMcpRuntimeRoot {
    param(
        [string] $ConfiguredRoot,
        [string] $RepositoryRoot,

        [hashtable] $EnvironmentValues
    )

    $values = if ($null -ne $EnvironmentValues) {
        $EnvironmentValues
    }
    else {
        @{
            LOCALAPPDATA = $env:LOCALAPPDATA
            XDG_STATE_HOME = $env:XDG_STATE_HOME
            XDG_DATA_HOME = $env:XDG_DATA_HOME
            HOME = $HOME
            OneDrive = $env:OneDrive
            OneDriveCommercial = $env:OneDriveCommercial
            OneDriveConsumer = $env:OneDriveConsumer
            ECC_SENSITIVE_STORAGE_ROOT = $env:ECC_SENSITIVE_STORAGE_ROOT
        }
    }

    $localAppData = [string] $values['LOCALAPPDATA']
    $xdgStateHome = [string] $values['XDG_STATE_HOME']
    $xdgDataHome = [string] $values['XDG_DATA_HOME']
    $homePath = [string] $values['HOME']
    $root = if (-not (Test-EccStringBlank $ConfiguredRoot) -and $ConfiguredRoot -ine 'auto') {
        Get-EccFullPath $ConfiguredRoot
    }
    elseif (-not (Test-EccStringBlank $localAppData)) {
        Get-EccFullPath (Join-EccPath $localAppData 'ECC' 'playwright')
    }
    elseif (-not (Test-EccStringBlank $xdgStateHome)) {
        Get-EccFullPath (Join-EccPath $xdgStateHome 'ecc' 'playwright')
    }
    elseif (-not (Test-EccStringBlank $xdgDataHome)) {
        Get-EccFullPath (Join-EccPath $xdgDataHome 'ecc' 'playwright')
    }
    elseif (-not (Test-EccStringBlank $homePath)) {
        Get-EccFullPath (Join-EccPath $homePath '.ecc' 'playwright')
    }
    else {
        throw 'Unable to resolve the per-user Playwright runtime root. Configure ecc.mcp.playwright.runtime.root.'
    }

    if (-not (Test-EccStringBlank $RepositoryRoot)) {
        $repository = (Get-EccFullPath $RepositoryRoot).TrimEnd([IO.Path]::DirectorySeparatorChar)
        $candidate = $root.TrimEnd([IO.Path]::DirectorySeparatorChar)
        $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
        if ($candidate.Equals($repository, $comparison) -or
            $candidate.StartsWith($repository + [IO.Path]::DirectorySeparatorChar, $(if ($IsWindows) {
            [StringComparison]::OrdinalIgnoreCase
        }
        else {
            [StringComparison]::Ordinal
        }))) {
            throw "Playwright runtime state must not be stored inside the repository: $root"
        }
    }

    $separator = [IO.Path]::DirectorySeparatorChar
    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $protectedNames = @(
        'OneDrive',
        'OneDriveCommercial',
        'OneDriveConsumer',
        'ECC_SENSITIVE_STORAGE_ROOT'
    )
    foreach ($name in $protectedNames) {
        $protected = [string] $values[$name]
        if (Test-EccStringBlank $protected) {
            continue
        }
        $safe = (Get-EccFullPath $protected).TrimEnd($separator)
        if ($root.Equals($safe, $comparison) -or
            $root.StartsWith($safe + $separator, $comparison)) {
            throw "Playwright runtime state must not be stored below protected storage: $root"
        }
    }

    return $root
}

function Get-PlaywrightMcpProcessIdentity {
    param(
        [Parameter(Mandatory)]
        [int] $ProcessId
    )

    $process = Get-Process -Id $ProcessId -ErrorAction Stop
    $startUtc = $process.StartTime.ToUniversalTime()
    $identity = @{
        processId = $ProcessId
        processStartUtc = $startUtc.ToString('o')
        processStartTicksUtc = $startUtc.Ticks
    }
    if ($IsLinux) {
        $stat = Read-EccTextFile "/proc/$ProcessId/stat"
        $commandEnd = $stat.LastIndexOf(')')
        $fields = $stat.Substring($commandEnd + 1).Trim().Split(
            [char[]] @(' ', "`t"),
            [StringSplitOptions]::RemoveEmptyEntries
        )
        $identity.processStartIdentity = "linux-proc-start-$($fields[19])"
    }
    else {
        $identity.processStartIdentity = "start-ticks-$($startUtc.Ticks)"
    }
    return $identity
}

function Test-PlaywrightMcpProcessIdentity {
    param(
        [AllowNull()]
        [object] $Identity
    )

    if ($null -eq $Identity -or -not $Identity.processId -or
        (Test-EccStringBlank [string] $Identity.processStartUtc)) {
        return $false
    }

    try {
        $current = Get-PlaywrightMcpProcessIdentity -ProcessId ([int] $Identity.processId)
        $hasIdentity = if ($Identity -is [Collections.IDictionary]) {
            $Identity.ContainsKey('processStartIdentity')
        }
        else {
            $Identity.PSObject.Properties.Name -contains 'processStartIdentity'
        }
        return $hasIdentity -and (
            [string] $current.processStartIdentity -eq [string] $Identity.processStartIdentity
        )
    }
    catch {
        return $false
    }
}

function Get-PlaywrightMcpManagedDescendantIdentities {
    param(
        [Parameter(Mandatory)]
        [int] $ParentProcessId
    )

    $childrenByParent = @{}
    if ($IsLinux) {
        foreach ($directory in @(Get-ChildItem -LiteralPath '/proc' -Directory -ErrorAction SilentlyContinue)) {
            $processId = 0
            if (-not [int]::TryParse($directory.Name, [ref] $processId)) {
                continue
            }
            try {
                $stat = Read-EccTextFile (Join-EccPath $directory.FullName 'stat')
                $commandEnd = $stat.LastIndexOf(')')
                $fields = $stat.Substring($commandEnd + 1).Trim().Split(
                    [char[]] @(' ', "`t"),
                    [StringSplitOptions]::RemoveEmptyEntries
                )
                $parentId = [int] $fields[1]
                if (-not $childrenByParent.ContainsKey($parentId)) {
                    $childrenByParent[$parentId] = @()
                }
                $childrenByParent[$parentId] += $processId
            }
            catch {
                # Processes may exit while /proc is enumerated; they are simply absent from this snapshot.
            }
        }
    }
    elseif ($IsWindows) {
        foreach ($process in @(Get-CimInstance -ClassName Win32_Process)) {
            $parentId = [int] $process.ParentProcessId
            if (-not $childrenByParent.ContainsKey($parentId)) {
                $childrenByParent[$parentId] = @()
            }
            $childrenByParent[$parentId] += [int] $process.ProcessId
        }
    }
    else {
        return @()
    }

    $descendants = @()
    $seen = @{}
    $pending = [Collections.Generic.Queue[int]]::new()
    $pending.Enqueue($ParentProcessId)
    while ($pending.Count -gt 0) {
        $parentId = $pending.Dequeue()
        foreach ($childId in @($childrenByParent[$parentId])) {
            if ($seen.ContainsKey([string] $childId)) {
                continue
            }
            try {
                $identity = Get-PlaywrightMcpProcessIdentity -ProcessId $childId
                $descendants += $identity
                $seen[[string] $childId] = $true
                $pending.Enqueue($childId)
            }
            catch {
                # A child that exits before identity capture is no longer an owned live resource.
            }
        }
    }
    return $descendants
}

function New-PlaywrightMcpPoolResult {
    param(
        [Parameter(Mandatory)]
        [string] $Status,

        [string] $Reason,
        [bool] $Retryable = $false,

        [hashtable] $Allocation
    )

    $result = @{
        status = $Status
        reason = $Reason
        retryable = $Retryable
    }
    if ($null -ne $Allocation) {
        $result.allocation = $Allocation
    }
    return $result
}

function Get-PlaywrightMcpPoolLayout {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [string] $PoolId = 'default'
    )

    $poolRoot = Join-EccPath $RuntimeRoot 'pool' $PoolId
    return @{
        PoolRoot = $poolRoot
        RecordsRoot = Join-EccPath $poolRoot 'records'
        QuarantineRoot = Join-EccPath $poolRoot 'quarantine'
        CounterPath = Join-EccPath $poolRoot 'counter.json'
        LockPath = Join-EccPath $poolRoot '.lock'
    }
}

function Invoke-PlaywrightMcpPoolTransaction {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [string] $PoolId = 'default',
        [int] $AcquireTimeoutSeconds = 10,

        [Parameter(Mandatory)]
        [scriptblock] $Action
    )

    $layout = Get-PlaywrightMcpPoolLayout -RuntimeRoot $RuntimeRoot -PoolId $PoolId
    New-EccDirectory $layout.PoolRoot
    New-EccDirectory $layout.RecordsRoot
    New-EccDirectory $layout.QuarantineRoot

    $deadline = [DateTime]::UtcNow.AddSeconds($AcquireTimeoutSeconds)
    $stream = $null
    while ($null -eq $stream) {
        try {
            $stream = [IO.FileStream]::new(
                $layout.LockPath,
                [IO.FileMode]::OpenOrCreate,
                [IO.FileAccess]::ReadWrite,
                [IO.FileShare]::None
            )
        }
        catch {
            if ([DateTime]::UtcNow -ge $deadline) {
                return (New-PlaywrightMcpPoolResult -Status 'resource-busy' -Reason 'pool-lock-timeout' -Retryable $true)
            }
            Start-Sleep -Milliseconds 25
        }
    }

    try {
        return & $Action $layout
    }
    finally {
        $stream.Dispose()
    }
}

function Get-PlaywrightMcpPoolRecords {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Layout
    )

    $records = @()
    foreach ($path in @(Get-ChildItem -LiteralPath $Layout.RecordsRoot -Filter '*.json' -File)) {
        try {
            $record = Read-EccJsonFile $path.FullName -AsHashtable
            $record['_path'] = $path.FullName
            $records += , $record
        }
        catch {
            $quarantineName = "$([IO.Path]::GetFileNameWithoutExtension($path.Name)).$([guid]::NewGuid().ToString('N')).corrupt.json"
            $quarantinePath = Join-EccPath $Layout.QuarantineRoot $quarantineName
            Move-Item -LiteralPath $path.FullName -Destination $quarantinePath
            Write-EccJsonFile -Path "$quarantinePath.note.json" -Value @{
                quarantinedUtc = [DateTime]::UtcNow.ToString('o')
                reason = 'invalid-json'
            } -Compress -Atomic
        }
    }

    return $records
}

function Get-NextPlaywrightMcpGeneration {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Layout
    )

    $generation = 0
    if (Test-EccFilePath $Layout.CounterPath) {
        try {
            $generation = [int] (Read-EccJsonFile $Layout.CounterPath).generation
        }
        catch {
            throw 'The Playwright pool generation counter is corrupt. Refusing to issue a lease.'
        }
    }
    $generation += 1
    Write-EccJsonFile -Path $Layout.CounterPath -Value @{ generation = $generation } -Compress -Atomic
    return $generation
}

function Remove-PlaywrightMcpPoolRecord {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Record
    )

    Remove-EccPathIfExists -Path ([string] $Record._path)
}

function Move-PlaywrightMcpPoolRecordToQuarantine {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Layout,

        [Parameter(Mandatory)]
        [hashtable] $Record,

        [Parameter(Mandatory)]
        [string] $Reason
    )

    $Record.state = 'quarantined'
    $Record['quarantineReason'] = $Reason
    $Record['quarantinedUtc'] = [DateTime]::UtcNow.ToString('o')
    $sourceName = [IO.Path]::GetFileNameWithoutExtension(
        [IO.Path]::GetFileName([string] $Record._path)
    )
    $quarantinePath = Join-EccPath $Layout.QuarantineRoot (
        "$sourceName.$([guid]::NewGuid().ToString('N')).json"
    )
    Write-EccJsonFile -Path $quarantinePath -Value $Record -Compress -Atomic
    Remove-PlaywrightMcpPoolRecord -Record $Record
    return $quarantinePath
}

function ConvertFrom-PlaywrightMcpUtcTimestamp {
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Value
    )

    $parsed = [DateTimeOffset]::MinValue
    if (
        [DateTimeOffset]::TryParse(
            $Value,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeUniversal,
            [ref] $parsed
        )
    ) {
        return $parsed.UtcDateTime
    }

    return [DateTime]::MinValue
}

function Get-PlaywrightMcpProcessCommandLine {
    param(
        [Parameter(Mandatory)]
        [int] $ProcessId
    )

    if ($IsLinux) {
        $bytes = [IO.File]::ReadAllBytes("/proc/$ProcessId/cmdline")
        return [Text.Encoding]::UTF8.GetString($bytes).Replace([char] 0, ' ')
    }
    if ($IsWindows) {
        $escapedProcessId = $ProcessId.ToString(
            [Globalization.CultureInfo]::InvariantCulture
        )
        $processArguments = @{
            ClassName = 'Win32_Process'
            Filter = "ProcessId = $escapedProcessId"
            ErrorAction = 'Stop'
        }
        $process = Get-CimInstance @processArguments
        return [string] $process.CommandLine
    }

    return ''
}

function Test-PlaywrightMcpManagedBrowserProcess {
    param(
        [Parameter(Mandatory)]
        [object] $Identity,

        [Parameter(Mandatory)]
        [hashtable] $Record
    )

    if (-not (Test-PlaywrightMcpProcessIdentity -Identity $Identity)) {
        return $false
    }

    try {
        $commandLine = Get-PlaywrightMcpProcessCommandLine -ProcessId ([int] $Identity.processId)
        if (Test-EccStringBlank $commandLine) {
            return $true
        }

        $profileMode = [string] $Record.browser.profileMode
        $profileDirectory = [string] $Record.browser.profileDirectory
        $profileArgument = $commandLine -match '(?i)(--user-data-dir(?:=|\s+)|(?:^|\s)-profile(?:=|\s+))'
        if ($profileArgument) {
            if (
                $profileMode -eq 'persistent' -and
                -not (Test-EccStringBlank $profileDirectory)
            ) {
                if ($commandLine.IndexOf(
                    $profileDirectory,
                    [StringComparison]::OrdinalIgnoreCase
                ) -lt 0) {
                    return $false
                }
            }
            elseif ($profileMode -eq 'isolated' -and
                $commandLine -inotmatch 'playwright') {
                return $false
            }
        }

        $protectedRoots = @(
            if ($IsWindows -and -not (Test-EccStringBlank $env:LOCALAPPDATA)) {
                Join-EccPath $env:LOCALAPPDATA 'Google' 'Chrome' 'User Data'
                Join-EccPath $env:LOCALAPPDATA 'Chromium' 'User Data'
                Join-EccPath $env:LOCALAPPDATA 'Microsoft' 'Edge' 'User Data'
            }
            elseif (-not (Test-EccStringBlank $HOME)) {
                $configRoot = if (-not (Test-EccStringBlank $env:XDG_CONFIG_HOME)) {
                    $env:XDG_CONFIG_HOME
                }
                else {
                    Join-EccPath $HOME '.config'
                }
                Join-EccPath $configRoot 'chromium'
                Join-EccPath $configRoot 'google-chrome'
                Join-EccPath $configRoot 'microsoft-edge'
                Join-EccPath $HOME '.mozilla' 'firefox'
            }
            $env:ECC_SENSITIVE_STORAGE_ROOT
            $env:OneDrive
            $env:OneDriveCommercial
            $env:OneDriveConsumer
        )
        foreach ($protectedRoot in $protectedRoots) {
            if (
                -not (Test-EccStringBlank $protectedRoot) -and
                $commandLine.IndexOf(
                    $protectedRoot,
                    [StringComparison]::OrdinalIgnoreCase
                ) -ge 0
            ) {
                return $false
            }
        }
    }
    catch {
        return $false
    }

    return $true
}

function Stop-PlaywrightMcpVerifiedProcess {
    param(
        [AllowNull()]
        [object] $Identity,

        [hashtable] $Record,

        [switch] $BrowserProcess
    )

    if (
        $BrowserProcess -and
        (-not (Test-PlaywrightMcpManagedBrowserProcess -Identity $Identity -Record $Record))
    ) {
        return $false
    }
    if (-not (Test-PlaywrightMcpProcessIdentity -Identity $Identity)) {
        return $false
    }

    try {
        Stop-Process -Id ([int] $Identity.processId) -ErrorAction Stop
        return $true
    }
    catch {
        if (
            -not (Test-PlaywrightMcpProcessIdentity -Identity $Identity) -or
            $_.Exception.Message -match '(?i)cannot find a process|process.+no longer exists'
        ) {
            return $false
        }
        throw
    }
}

function Invoke-PlaywrightMcpPoolReconcile {
    param(
        [Parameter(Mandatory)]
        [hashtable] $Layout,

        [Parameter(Mandatory)]
        [int] $SuspectAfterSeconds,

        [Parameter(Mandatory)]
        [int] $AbandonmentCheckAfterSeconds,

        [Parameter(Mandatory)]
        [int] $ShutdownTimeoutSeconds,

        [ValidateRange(1, 2147483647)]
        [int] $IdleTimeoutSeconds = 3600
    )

    $reclaimed = 0
    $quarantined = 0
    $now = [DateTime]::UtcNow
    foreach ($record in @(Get-PlaywrightMcpPoolRecords -Layout $Layout)) {
        try {
            $ownerAlive = Test-PlaywrightMcpProcessIdentity -Identity $record.owner
            $supervisorAlive = Test-PlaywrightMcpProcessIdentity -Identity $record.supervisor
            $mcpAlive = Test-PlaywrightMcpProcessIdentity -Identity $record.mcp
            $heartbeatArguments = @{
                Value = [string] $record.activity.lastHeartbeatUtc
            }
            $heartbeat = ConvertFrom-PlaywrightMcpUtcTimestamp @heartbeatArguments
            $heartbeatAge = ($now - $heartbeat).TotalSeconds

            $idleAnchorText = [string] $record.activity.lastToolCallCompletedUtc
            if (Test-EccStringBlank $idleAnchorText) {
                $idleAnchorText = [string] $record.activity.acquiredUtc
            }
            $idleAnchor = ConvertFrom-PlaywrightMcpUtcTimestamp -Value $idleAnchorText
            $idleAge = ($now - $idleAnchor).TotalSeconds
            $inFlightOperations = [int] $record.activity.inFlightOperations
            $idleExpired = $inFlightOperations -eq 0 -and
                $idleAge -ge $IdleTimeoutSeconds

            $safeToReclaim = $idleExpired -or -not $ownerAlive -or (
                $heartbeatAge -ge $AbandonmentCheckAfterSeconds -and
                -not $supervisorAlive -and
                -not $mcpAlive
            )
            $serverFailed = -not $mcpAlive -and $supervisorAlive
            if (-not $safeToReclaim -and -not $serverFailed) {
                if ($heartbeatAge -ge $SuspectAfterSeconds) {
                    $record.state = 'suspect'
                    Write-EccJsonFile -Path ([string] $record._path) -Value $record -Atomic
                }
                continue
            }

            if ($record.state -in @('closing', 'recovering')) {
                $ownerIdentityUncertain = -not $ownerAlive -and
                    -not $supervisorAlive -and
                    -not $mcpAlive
                if ($ownerIdentityUncertain -and $heartbeatAge -lt $AbandonmentCheckAfterSeconds) {
                    $quarantineArguments = @{
                        Layout = $Layout
                        Record = $record
                        Reason = 'owner-identity-uncertain'
                    }
                    [void](Move-PlaywrightMcpPoolRecordToQuarantine @quarantineArguments)
                    $quarantined += 1
                    continue
                }
            }

            $managedProcesses = @(
                if ($record.browser.ContainsKey('processes')) {
                    $record.browser.processes
                }
            )
            if ($mcpAlive) {
                $descendantArguments = @{
                    ParentProcessId = [int] $record.mcp.processId
                }
                $descendantProcesses = @(
                    Get-PlaywrightMcpManagedDescendantIdentities @descendantArguments
                )
                $managedProcesses = @(
                    $managedProcesses + $descendantProcesses |
                        Sort-Object { $_.processId }, { $_.processStartIdentity } -Unique
                )
            }
            foreach (
                $managedProcess in @(
                    $managedProcesses |
                        Sort-Object { $_.processId } -Descending
                )
            ) {
                $stopArguments = @{
                    Identity = $managedProcess
                    Record = $record
                    BrowserProcess = $true
                }
                $stopped = Stop-PlaywrightMcpVerifiedProcess @stopArguments
                if (
                    -not $stopped -and
                    (Test-PlaywrightMcpProcessIdentity -Identity $managedProcess)
                ) {
                    throw "Managed browser process $($managedProcess.processId) could not be safely stopped."
                }
            }

            if (-not $idleExpired) {
                [void](Stop-PlaywrightMcpVerifiedProcess -Identity $record.mcp)
                [void](Stop-PlaywrightMcpVerifiedProcess -Identity $record.supervisor)
            }
            Start-Sleep -Milliseconds ([Math]::Min($ShutdownTimeoutSeconds * 1000, 250))
            Remove-PlaywrightMcpPoolRecord -Record $record
            $reclaimed += 1
        }
        catch {
            try {
                $quarantineArguments = @{
                    Layout = $Layout
                    Record = $record
                    Reason = "reconcile-failed:$($_.Exception.Message)"
                }
                [void](Move-PlaywrightMcpPoolRecordToQuarantine @quarantineArguments)
                $quarantined += 1
            }
            catch {
                Write-Warning "Unable to quarantine Playwright record '$($record._path)': $($_.Exception.Message)"
            }
        }
    }

    return @{
        reclaimed = $reclaimed
        quarantined = $quarantined
    }
}

function New-PlaywrightMcpPoolLease {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [Parameter(Mandatory)]
        [string] $SessionId,

        [Parameter(Mandatory)]
        [string] $Provider,

        [Parameter(Mandatory)]
        [int] $OwnerProcessId,

        [Parameter(Mandatory)]
        [int] $SupervisorProcessId,

        [Parameter(Mandatory)]
        [int] $McpProcessId,

        [Parameter(Mandatory)]
        [string] $Browser,

        [ValidateSet('isolated', 'persistent')]
        [string] $ProfileMode = 'isolated',

        [string] $ProfileDirectory,
        [int] $MaxBrowserInstances = 5,
        [int] $HeartbeatIntervalSeconds = 15,
        [int] $SuspectAfterSeconds = 60,
        [int] $AbandonmentCheckAfterSeconds = 120,
        [int] $ShutdownTimeoutSeconds = 15,
        [ValidateRange(1, 2147483647)]
        [int] $IdleTimeoutSeconds = 3600,
        [int] $AcquireTimeoutSeconds = 60,
        [string] $PoolId = 'default'
    )

    $parameters = @{
        RuntimeRoot = $RuntimeRoot
        PoolId = $PoolId
        AcquireTimeoutSeconds = $AcquireTimeoutSeconds
    }
    $parameters.Action = {
        param($layout)

        $reconcileArguments = @{
            Layout = $layout
            SuspectAfterSeconds = $SuspectAfterSeconds
            AbandonmentCheckAfterSeconds = $AbandonmentCheckAfterSeconds
            ShutdownTimeoutSeconds = $ShutdownTimeoutSeconds
            IdleTimeoutSeconds = $IdleTimeoutSeconds
        }
        [void](Invoke-PlaywrightMcpPoolReconcile @reconcileArguments)

        $records = @(Get-PlaywrightMcpPoolRecords -Layout $layout)
        $profileId = if ($ProfileMode -eq 'persistent') {
            if (Test-EccStringBlank $ProfileDirectory) {
                return (New-PlaywrightMcpPoolResult -Status 'failed' -Reason 'persistent-profile-directory-required')
            }
            $profileDirectoryFull = Get-EccFullPath $ProfileDirectory
            if ($IsWindows) { $profileDirectoryFull.ToLowerInvariant() } else { $profileDirectoryFull }
        }
        else {
            "isolated-$([guid]::NewGuid().ToString('N'))"
        }
        $existing = $records | Where-Object { [string] $_.owner.sessionId -eq $SessionId } | Select-Object -First 1
        if ($null -ne $existing -and
            (Test-PlaywrightMcpProcessIdentity -Identity $existing.supervisor) -and
            (Test-PlaywrightMcpProcessIdentity -Identity $existing.mcp)) {
            if ([int] $existing.owner.processId -ne $OwnerProcessId -or
                [int] $existing.supervisor.processId -ne $SupervisorProcessId -or
                [int] $existing.mcp.processId -ne $McpProcessId -or
                [string] $existing.owner.provider -ne $Provider -or
                [string] $existing.browser.engine -ne $Browser -or
                [string] $existing.browser.profileMode -ne $ProfileMode -or
                ($ProfileMode -eq 'persistent' -and
                    [string] $existing.browser.profileId -ne $profileId)) {
                return (New-PlaywrightMcpPoolResult -Status 'failed' -Reason 'session-allocation-mismatch')
            }
            return (New-PlaywrightMcpPoolResult -Status 'existing' -Reason 'healthy-session-allocation' -Allocation @{
                slotId = $existing.slotId
                leaseId = $existing.leaseId
                generation = $existing.generation
                profileId = $existing.browser.profileId
            })
        }

        if ($ProfileMode -eq 'persistent') {
            $profileLease = $records | Where-Object {
                [string] $_.browser.profileId -eq $profileId -and $_.state -ne 'available'
            } | Select-Object -First 1
            if ($null -ne $profileLease) {
                return (New-PlaywrightMcpPoolResult -Status 'resource-busy' -Reason 'persistent-profile-in-use' -Retryable $true -Allocation @{
                    profileId = $profileId
                })
            }
        }

        $leasedCount = @($records | Where-Object { $_.state -in @('starting', 'leased', 'suspect', 'recovering', 'closing') }).Count
        if ($leasedCount -ge $MaxBrowserInstances) {
            return (New-PlaywrightMcpPoolResult -Status 'resource-busy' -Reason 'capacity-exhausted' -Retryable $true)
        }

        $generation = Get-NextPlaywrightMcpGeneration -Layout $layout
        $now = [DateTime]::UtcNow.ToString('o')
        $slotId = 'slot-' + ('{0:D3}' -f $generation)
        $leaseId = [guid]::NewGuid().ToString('N')
        $ownerIdentity = Get-PlaywrightMcpProcessIdentity -ProcessId $OwnerProcessId
        $ownerIdentity.sessionId = $SessionId
        $ownerIdentity.provider = $Provider
        $record = @{
            schemaVersion = 1
            poolId = $PoolId
            slotId = $slotId
            state = 'leased'
            leaseId = $leaseId
            generation = $generation
            owner = $ownerIdentity
            supervisor = Get-PlaywrightMcpProcessIdentity -ProcessId $SupervisorProcessId
            mcp = Get-PlaywrightMcpProcessIdentity -ProcessId $McpProcessId
            browser = @{
                engine = $Browser
                profileMode = $ProfileMode
                profileId = $profileId
                profileDirectory = $ProfileDirectory
                processes = @()
            }
            activity = @{
                acquiredUtc = $now
                lastHeartbeatUtc = $now
                lastToolCallStartedUtc = $null
                lastToolCallCompletedUtc = $null
                inFlightOperations = 0
                heartbeatIntervalSeconds = $HeartbeatIntervalSeconds
                idleTimeoutSeconds = $IdleTimeoutSeconds
            }
        }
        $recordPath = Join-EccPath $layout.RecordsRoot "$slotId.json"
        Write-EccJsonFile -Path $recordPath -Value $record -Compress -Atomic

        return (New-PlaywrightMcpPoolResult -Status 'acquired' -Reason 'new-allocation' -Allocation @{
            slotId = $slotId
            leaseId = $leaseId
            generation = $generation
            profileId = $profileId
        })
    }

    return Invoke-PlaywrightMcpPoolTransaction @parameters
}

function Update-PlaywrightMcpPoolLease {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [Parameter(Mandatory)]
        [string] $SessionId,

        [Parameter(Mandatory)]
        [string] $LeaseId,

        [Parameter(Mandatory)]
        [long] $Generation,

        [ValidateSet('heartbeat', 'operation-start', 'operation-complete')]
        [string] $Activity,

        [int] $AcquireTimeoutSeconds = 10,
        [string] $PoolId = 'default'
    )

    $parameters = @{
        RuntimeRoot = $RuntimeRoot
        PoolId = $PoolId
        AcquireTimeoutSeconds = $AcquireTimeoutSeconds
    }
    $parameters.Action = {
        param($layout)

        $record = @(Get-PlaywrightMcpPoolRecords -Layout $layout) |
            Where-Object {
                [string] $_.owner.sessionId -eq $SessionId -and
                [string] $_.leaseId -eq $LeaseId -and
                [long] $_.generation -eq $Generation
            } | Select-Object -First 1
        if ($null -eq $record) {
            return (New-PlaywrightMcpPoolResult -Status 'stale-lease' -Reason 'ownership-or-generation-mismatch')
        }

        $now = [DateTime]::UtcNow.ToString('o')
        $record.activity.lastHeartbeatUtc = $now
        if ($Activity -eq 'operation-start') {
            $record.activity.lastToolCallStartedUtc = $now
            $record.activity.inFlightOperations = [int] $record.activity.inFlightOperations + 1
        }
        elseif ($Activity -eq 'operation-complete') {
            $record.activity.lastToolCallCompletedUtc = $now
            $record.activity.inFlightOperations = [Math]::Max(0, [int] $record.activity.inFlightOperations - 1)
        }
        $managedProcesses = @()
        try {
            $descendantParameters = @{
                ParentProcessId = [int] $record.mcp.processId
            }
            $managedProcesses = @(Get-PlaywrightMcpManagedDescendantIdentities @descendantParameters)
        }
        catch {
            # The next supervisor heartbeat retries descendant capture without inventing ownership.
        }
        if ($managedProcesses.Count -gt 0) {
            $record.browser.processes = $managedProcesses
        }
        Write-EccJsonFile -Path ([string] $record._path) -Value $record -Compress -Atomic
        return (New-PlaywrightMcpPoolResult -Status 'updated' -Reason $Activity)
    }

    return Invoke-PlaywrightMcpPoolTransaction @parameters
}

function Remove-PlaywrightMcpPoolLease {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [Parameter(Mandatory)]
        [string] $SessionId,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string] $LeaseId,

        [Parameter(Mandatory)]
        [ValidateRange(1, [long]::MaxValue)]
        [long] $Generation,

        [switch] $CleanupResources,
        [int] $ShutdownTimeoutSeconds = 15,
        [int] $AcquireTimeoutSeconds = 10,
        [string] $PoolId = 'default'
    )

    $parameters = @{
        RuntimeRoot = $RuntimeRoot
        PoolId = $PoolId
        AcquireTimeoutSeconds = $AcquireTimeoutSeconds
    }
    $parameters.Action = {
        param($layout)

        $record = @(Get-PlaywrightMcpPoolRecords -Layout $layout) |
            Where-Object { [string] $_.owner.sessionId -eq $SessionId } |
            Select-Object -First 1
        if ($null -eq $record) {
            return (New-PlaywrightMcpPoolResult -Status 'not-leased' -Reason 'no-session-allocation')
        }
        if ([string] $record.leaseId -ne $LeaseId -or
            [long] $record.generation -ne $Generation) {
            return (New-PlaywrightMcpPoolResult -Status 'stale-lease' -Reason 'ownership-or-generation-mismatch')
        }

        $record.state = 'closing'
        Write-EccJsonFile -Path ([string] $record._path) -Value $record -Compress -Atomic
        if ($CleanupResources -and $record.browser.ContainsKey('processes')) {
            foreach ($managedProcess in @($record.browser.processes)) {
                try {
                    $stopArguments = @{
                        Identity = $managedProcess
                        Record = $record
                        BrowserProcess = $true
                    }
                    [void](Stop-PlaywrightMcpVerifiedProcess @stopArguments)
                }
                catch {
                    $layoutArguments = @{
                        Layout = $layout
                        Record = $record
                        Reason = "owned-process-stop-failed:$($managedProcess.processId)"
                    }
                    [void](Move-PlaywrightMcpPoolRecordToQuarantine @layoutArguments)
                    $failureParameters = @{
                        Status = 'cleanup-failed'
                        Reason = "owned-process-stop-failed:$($managedProcess.processId)"
                        Retryable = $true
                    }
                    return (New-PlaywrightMcpPoolResult @failureParameters)
                }
            }
            $shutdownDeadline = [DateTime]::UtcNow.AddSeconds($ShutdownTimeoutSeconds)
            $survivingProcess = $null
            do {
                $survivingProcess = @($record.browser.processes) |
                    Where-Object { Test-PlaywrightMcpProcessIdentity -Identity $_ } |
                    Select-Object -First 1
                if ($null -ne $survivingProcess -and [DateTime]::UtcNow -lt $shutdownDeadline) {
                    Start-Sleep -Milliseconds 50
                }
            } while ($null -ne $survivingProcess -and [DateTime]::UtcNow -lt $shutdownDeadline)
            if ($null -ne $survivingProcess) {
                $layoutArguments = @{
                    Layout = $layout
                    Record = $record
                    Reason = 'owned-browser-process-survived'
                }
                [void](Move-PlaywrightMcpPoolRecordToQuarantine @layoutArguments)
                $failureParameters = @{
                    Status = 'cleanup-failed'
                    Reason = 'owned-browser-process-survived'
                    Retryable = $true
                }
                return (New-PlaywrightMcpPoolResult @failureParameters)
            }
        }
        Remove-PlaywrightMcpPoolRecord -Record $record
        return (New-PlaywrightMcpPoolResult -Status 'released' -Reason 'caller-released')
    }

    return Invoke-PlaywrightMcpPoolTransaction @parameters
}

function Get-PlaywrightMcpPoolStatus {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [string] $SessionId,
        [int] $MaxBrowserInstances = 5,
        [string] $PoolId = 'default'
    )

    $parameters = @{
        RuntimeRoot = $RuntimeRoot
        PoolId = $PoolId
        AcquireTimeoutSeconds = 10
        Action = {
            param($layout)

            $records = @(Get-PlaywrightMcpPoolRecords -Layout $layout)
            $allocations = @(
                foreach ($record in $records) {
                    @{
                        slotId = $record.slotId
                        state = $record.state
                        leaseId = $record.leaseId
                        generation = $record.generation
                        ownerSessionId = $record.owner.sessionId
                        provider = $record.owner.provider
                        engine = $record.browser.engine
                        profileMode = $record.browser.profileMode
                        ownerAlive = Test-PlaywrightMcpProcessIdentity -Identity $record.owner
                        supervisorAlive = Test-PlaywrightMcpProcessIdentity -Identity $record.supervisor
                        mcpAlive = Test-PlaywrightMcpProcessIdentity -Identity $record.mcp
                        lastHeartbeatUtc = $record.activity.lastHeartbeatUtc
                        inFlightOperations = $record.activity.inFlightOperations
                    }
                }
            )
            $own = $allocations | Where-Object { $_.ownerSessionId -eq $SessionId } | Select-Object -First 1
            return @{
                status = 'ok'
                runtimeRoot = $RuntimeRoot
                poolId = $PoolId
                maxBrowserInstances = $MaxBrowserInstances
                running = $allocations.Count
                freeCapacity = [Math]::Max(0, $MaxBrowserInstances - $allocations.Count)
                allocations = $allocations
                ownAllocation = $own
                quarantinedRecords = @(Get-ChildItem -LiteralPath $layout.QuarantineRoot -File).Count
            }
        }
    }
    return Invoke-PlaywrightMcpPoolTransaction @parameters
}

function Sync-PlaywrightMcpPool {
    param(
        [Parameter(Mandatory)]
        [string] $RuntimeRoot,

        [int] $SuspectAfterSeconds = 60,
        [int] $AbandonmentCheckAfterSeconds = 120,
        [int] $ShutdownTimeoutSeconds = 15,
        [ValidateRange(1, 2147483647)]
        [int] $IdleTimeoutSeconds = 3600,
        [string] $PoolId = 'default'
    )

    $parameters = @{
        RuntimeRoot = $RuntimeRoot
        PoolId = $PoolId
        AcquireTimeoutSeconds = 10
        Action = {
            param($layout)

            $reconcileParameters = @{
                Layout = $layout
                SuspectAfterSeconds = $SuspectAfterSeconds
                AbandonmentCheckAfterSeconds = $AbandonmentCheckAfterSeconds
                ShutdownTimeoutSeconds = $ShutdownTimeoutSeconds
                IdleTimeoutSeconds = $IdleTimeoutSeconds
            }
            $result = Invoke-PlaywrightMcpPoolReconcile @reconcileParameters
            return @{
                status = 'ok'
                reason = 'reconciled'
                reclaimed = $result.reclaimed
                quarantined = $result.quarantined
            }
        }
    }
    return Invoke-PlaywrightMcpPoolTransaction @parameters
}

Export-ModuleMember -Function @(
    'Resolve-PlaywrightMcpRuntimeRoot'
    'Get-PlaywrightMcpProcessIdentity'
    'Test-PlaywrightMcpProcessIdentity'
    'New-PlaywrightMcpPoolLease'
    'Update-PlaywrightMcpPoolLease'
    'Remove-PlaywrightMcpPoolLease'
    'Get-PlaywrightMcpPoolStatus'
    'Sync-PlaywrightMcpPool'
)
