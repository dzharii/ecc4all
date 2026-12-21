#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

BeforeAll {
    $script:ModulePath = Join-Path $PSScriptRoot '..\lib-ecc-progress-reports.psm1'
    Import-Module $script:ModulePath -Force
    Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global

    function New-EccProgressTestRoot {
        return New-EccTemporaryDirectory -Prefix 'ecc-progress-tests-'
    }
}

Describe 'Resolve-EccProgressReportRoot' {
    BeforeEach {
        $script:TestRoot = New-EccProgressTestRoot
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:TestRoot) {
            Remove-Item -LiteralPath $script:TestRoot -Recurse -Force
        }
    }

    It 'uses an explicit configured journal root' {
        $actual = Resolve-EccProgressReportRoot -RootPath $script:TestRoot
        $actual | Should -BeExactly (
            Get-EccFullPath (Join-Path $script:TestRoot 'progress-reports')
        )
    }

    It 'uses ECC_JOURNAL_ROOT from the environment' {
        $actual = Resolve-EccProgressReportRoot -EnvironmentValues @{
            ECC_JOURNAL_ROOT = $script:TestRoot
        }
        $actual | Should -BeExactly (
            Get-EccFullPath (Join-Path $script:TestRoot 'progress-reports')
        )
    }

    It 'defaults to ~/.ecc/journals regardless of LOCALAPPDATA or XDG_DATA_HOME' {
        $actual = Resolve-EccProgressReportRoot -EnvironmentValues @{
            LOCALAPPDATA = (Join-Path $script:TestRoot 'local-app-data')
            XDG_DATA_HOME = (Join-Path $script:TestRoot 'xdg-data')
            HOME = $script:TestRoot
        }
        $actual | Should -BeExactly (
            Get-EccFullPath (Join-Path $script:TestRoot '.ecc/journals/progress-reports')
        )
    }

    It 'expands leading ~/ using HOME instead of treating ~ as a literal folder' {
        $actual = Resolve-EccProgressReportRoot -EnvironmentValues @{
            ECC_JOURNAL_ROOT = '~/my-journals'
            HOME = $script:TestRoot
        }
        $actual | Should -BeExactly (
            Get-EccFullPath (Join-Path $script:TestRoot 'my-journals/progress-reports')
        )
    }

    It 'fails cleanly when expanding ~/ without HOME' {
        {
            Resolve-EccProgressReportRoot -EnvironmentValues @{
                ECC_JOURNAL_ROOT = '~/my-journals'
            }
        } | Should -Throw '*HOME is not set*'
    }

    It 'fails when no journal root is available' {
        {
            Resolve-EccProgressReportRoot -EnvironmentValues @{}
        } | Should -Throw '*No journal root was configured*'
    }

    It 'accepts an explicit sandbox root' {
        $sandbox = Join-Path $script:TestRoot 'sandbox'
        $actual = Resolve-EccProgressReportRoot -SandboxRootPath $sandbox
        $actual | Should -BeExactly (Get-EccFullPath $sandbox)
    }

    It 'normalizes traversal before enforcing sandbox containment' {
        $sandbox = Join-Path $script:TestRoot 'outside\..\sandbox'
        $actual = Resolve-EccProgressReportRoot -SandboxRootPath $sandbox
        $actual | Should -BeExactly (Get-EccFullPath $sandbox)
    }
}

Describe 'Progress-report identity' {
    It 'selects the lexically first physical address before hashing' {
        $first = [byte[]] @(0x01, 0x02, 0x03, 0x04, 0x05, 0x06)
        $second = [byte[]] @(0x10, 0x20, 0x30, 0x40, 0x50, 0x60)
        $expected = ([Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData($first)
        )).Substring(0, 12)

        $actual = Get-EccProgressMachineToken -PhysicalAddresses @($second, $first)

        $actual | Should -BeExactly $expected
        $actual | Should -Match '^[0-9A-F]{12}$'
    }

    It 'uses a normalized machine-name hash when no address is usable' {
        $expectedBytes = [Text.Encoding]::UTF8.GetBytes('EXAMPLE-MACHINE')
        $expected = ([Convert]::ToHexString(
            [Security.Cryptography.SHA256]::HashData($expectedBytes)
        )).Substring(0, 12)

        $callArguments1 = @{
            PhysicalAddresses = @()
            MachineName = ' example-machine '
        }
        $actual = Get-EccProgressMachineToken @callArguments1

        $actual | Should -BeExactly $expected
    }

    It 'exposes the machine-name fallback source through structured output' {
        $callArguments2 = @{
            PhysicalAddresses = @()
            MachineName = 'example-machine'
            Detailed = $true
        }
        $actual = Get-EccProgressMachineToken @callArguments2

        $actual.Token | Should -Match '^[0-9A-F]{12}$'
        $actual.Source | Should -BeExactly 'MachineName'
    }

    It 'never returns a raw physical address' {
        $address = [byte[]] @(0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF)
        $actual = Get-EccProgressMachineToken -PhysicalAddresses @($address)

        $actual | Should -Not -Be 'AABBCCDDEEFF'
        $actual.Length | Should -Be 12
    }

    It 'selects the nearest copilot.exe ancestor' {
        $snapshot = @(
            [pscustomobject]@{ ProcessId = 40; ParentProcessId = 30; Name = 'pwsh.exe' }
            [pscustomobject]@{ ProcessId = 30; ParentProcessId = 20; Name = 'copilot.exe' }
            [pscustomobject]@{ ProcessId = 20; ParentProcessId = 10; Name = 'copilot.exe' }
        )

        $callArguments3 = @{
            StartingProcessId = 40
            ProcessSnapshot = $snapshot
        }
        Get-EccCopilotProcessId @callArguments3 |
            Should -Be 30
    }

    It 'fails instead of using the child process when no Copilot ancestor exists' {
        $snapshot = @(
            [pscustomobject]@{ ProcessId = 40; ParentProcessId = 30; Name = 'pwsh.exe' }
            [pscustomobject]@{ ProcessId = 30; ParentProcessId = 0; Name = 'terminal.exe' }
        )

        {
            $callArguments4 = @{
                StartingProcessId = 40
                ProcessSnapshot = $snapshot
            }
            Get-EccCopilotProcessId @callArguments4
        } | Should -Throw '*No Copilot ancestor*'
    }

    It 'detects process ancestry loops' {
        $snapshot = @(
            [pscustomobject]@{ ProcessId = 40; ParentProcessId = 30; Name = 'pwsh.exe' }
            [pscustomobject]@{ ProcessId = 30; ParentProcessId = 40; Name = 'client.exe' }
        )

        {
            $callArguments5 = @{
                StartingProcessId = 40
                ProcessSnapshot = $snapshot
            }
            Get-EccCopilotProcessId @callArguments5
        } | Should -Throw '*contains a loop*'
    }

    It 'uses one captured local instant for filename date and entry timestamp' {
        $now = [DateTimeOffset]::Parse('2026-08-09T23:59:59-07:00')
        $callArguments6 = @{
            Now = $now
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $actual = Get-EccProgressAgentIdentity @callArguments6

        $actual.AgentId | Should -BeExactly '2026-08-09_A1B2C3D4E5F6_11288'
        $actual.FileName | Should -BeExactly '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        $actual.Timestamp | Should -BeExactly '2026-08-09T23:59:59-07:00'
        $actual.MachineTokenSource | Should -BeExactly 'Provided'
    }

    It 'moves to a new shard at local midnight' {
        $callArguments7 = @{
            Now = ([DateTimeOffset]::Parse('2026-08-09T23:59:59-07:00'))
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $before = Get-EccProgressAgentIdentity @callArguments7
        $callArguments8 = @{
            Now = ([DateTimeOffset]::Parse('2026-08-10T00:00:00-07:00'))
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $after = Get-EccProgressAgentIdentity @callArguments8

        $after.FileName | Should -Not -Be $before.FileName
        $after.FileName | Should -BeExactly '2026-08-10_A1B2C3D4E5F6_11288-progress.md'
    }

    It 'uses a Copilot ancestor when available and falls back to the child process' {
        $withCopilot = @(
            [pscustomobject]@{ ProcessId = 40; ParentProcessId = 30; Name = 'pwsh.exe' }
            [pscustomobject]@{ ProcessId = 30; ParentProcessId = 20; Name = 'copilot.exe' }
        )
        $withoutCopilot = @(
            [pscustomobject]@{ ProcessId = 40; ParentProcessId = 30; Name = 'pwsh.exe' }
            [pscustomobject]@{ ProcessId = 30; ParentProcessId = 0; Name = 'terminal.exe' }
        )

        $identityArguments = @{
            MachineToken = 'A1B2C3D4E5F6'
            StartingProcessId = 40
            ProcessSnapshot = $withCopilot
        }
        $resolved = Get-EccProgressAgentIdentity @identityArguments
        $identityArguments.ProcessSnapshot = $withoutCopilot
        $fallback = Get-EccProgressAgentIdentity @identityArguments

        $resolved.CopilotProcessId | Should -Be 30
        $fallback.CopilotProcessId | Should -Be 40
    }

    It 'rejects invalid progress-report filenames' {
        {
            $callArguments9 = @{
                FileName = 'ecc-2026-08-09-a1b2c3d4e5f6-0-progress.md'
            }
            Assert-EccProgressReportFileName @callArguments9
        } | Should -Throw '*does not match*'
    }
}

Describe 'Linux journal process identity' -Skip:(-not $IsLinux) {
    It 'identifies Copilot by executable when the process name is different' {
        InModuleScope lib-ecc-journal-core {
            Mock Get-EccSymbolicLinkTarget { '/opt/tools with spaces/copilot' }

            $actual = Get-EccJournalAgentIdentity -FileSuffix progress -MachineToken 'A1B2C3D4E5F6'

            $actual.CopilotProcessId | Should -Be $PID
        }
    }

    It 'does not mistake the voice helper for the Copilot ancestor' {
        InModuleScope lib-ecc-journal-core {
            Mock Get-EccSymbolicLinkTarget { '/opt/copilot/copilot-voice' }

            { Get-EccJournalCopilotProcessId } | Should -Throw '*No Copilot ancestor*'
        }
    }

    It 'fails safely when executable links are unavailable' {
        InModuleScope lib-ecc-journal-core {
            Mock Get-EccSymbolicLinkTarget { $null }

            { Get-EccJournalCopilotProcessId } | Should -Throw '*No Copilot ancestor*'
        }
    }
}

Describe 'Progress-report entry formatting' {
    It 'writes mandatory fields and the comma-separated identifier bag' {
        $callArguments10 = @{
            Timestamp = '2026-08-09T18:42:42-07:00'
            Title = 'Add deterministic shard selection'
            Request = 'Add deterministic shard selection.'
            WorkPerformed = 'Implemented identity and append behavior.'
            Identifiers = @('example/repo', 'PR#12345')
            EntryId = ([Guid] '4c4d4c53-6a87-4a4e-b8bf-b94ba7cbe27d')
        }
        $entry = New-EccProgressReportEntryBlock @callArguments10

        $entry.Text | Should -Match 'Identifiers: example/repo, PR#12345'
        $entry.Text | Should -Match '(?m)^Request:\r?$'
        $entry.Text | Should -Match '(?m)^Work-Performed:\r?$'
        $entry.Text | Should -Not -Match '(?m)^Status:'
        $entry.Text | Should -Not -Match '(?m)^Evidence:'
    }

    It 'omits optional fields when they add no content' {
        $callArguments11 = @{
            Timestamp = '2026-08-09T18:42:42-07:00'
            Title = 'Record concise progress'
            Request = 'Record the work.'
            WorkPerformed = 'Recorded the work.'
        }
        $entry = New-EccProgressReportEntryBlock @callArguments11

        $entry.Text | Should -Not -Match '(?m)^Identifiers:'
        $entry.Text | Should -Not -Match '(?m)^Decisions:'
        $entry.Text | Should -Not -Match '(?m)^Limitations-And-Risks:'
        $entry.Text | Should -Not -Match '(?m)^## Failed-Approaches\r?$'
        $entry.Text | Should -Not -Match '(?m)^Recovery-Next-Step:'
    }

    It 'formats multiple decisions as a numbered list' {
        $callArguments12 = @{
            Timestamp = '2026-08-09T18:42:42-07:00'
            Title = 'Choose append semantics'
            Request = 'Define safe writes.'
            WorkPerformed = 'Defined append-only behavior.'
            Decisions = @('Use one shard per agent ID.', 'Never rewrite a report.')
        }
        $entry = New-EccProgressReportEntryBlock @callArguments12

        $entry.Text | Should -Match '(?m)^1\. Use one shard per agent ID\.\r?$'
        $entry.Text | Should -Match '(?m)^2\. Never rewrite a report\.\r?$'
    }

    It 'formats failed approaches as a flat optional bullet list' {
        $arguments = @{
            Timestamp = '2026-08-09T18:42:42-07:00'
            Title = 'Rule out timeout mitigation'
            Request = 'Investigate staging failures.'
            WorkPerformed = 'Compared timeout behavior.'
            FailedApproaches = @(
                'Raised HTTP timeout; staging still failed with 401.',
                '[Abandoned] Regex-only parser; too many multiline edge cases.'
            )
        }
        $entry = New-EccProgressReportEntryBlock @arguments

        $entry.Text | Should -Match '(?m)^## Failed-Approaches\r?$'
        $entry.Text | Should -Match '(?m)^- Raised HTTP timeout; staging still failed with 401\.\r?$'
        $entry.Text | Should -Match '(?m)^- \[Abandoned\] Regex-only parser; too many multiline edge cases\.\r?$'
    }
}

Describe 'Append-only progress-report writes' {
    BeforeEach {
        $script:TestRoot = New-EccProgressTestRoot
        $script:Now = [DateTimeOffset]::Parse('2026-08-09T18:42:42-07:00')
        $script:MachineToken = 'A1B2C3D4E5F6'
        $script:CopilotProcessId = 11288
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:TestRoot) {
            Remove-Item -LiteralPath $script:TestRoot -Recurse -Force
        }
    }

    It 'creates a BOM-free file header and first entry in a sandbox' {
        $callArguments13 = @{
            Title = 'Create first entry'
            Request = 'Create one report.'
            WorkPerformed = 'Created one report.'
            SandboxRootPath = $script:TestRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $result = Add-EccProgressReportEntry @callArguments13

        $result.Succeeded | Should -BeTrue
        $result.TimestampLocal | Should -BeExactly '2026-08-09T18:42:42-07:00'
        $bytes = [IO.File]::ReadAllBytes($result.Path)
        @($bytes[0], $bytes[1], $bytes[2]) -join ',' | Should -Not -Be '239,187,191'
        $content = [IO.File]::ReadAllText($result.Path)
        $content | Should -Match '\A# ECC Progress Report'
        $content | Should -Match 'Schema: ecc-progress-report/v1'
        $content | Should -Match 'Agent-ID: 2026-08-09_A1B2C3D4E5F6_11288'
    }

    It 'appends without rewriting the existing bytes or header' {
        $callArguments14 = @{
            Title = 'First entry'
            Request = 'Write first.'
            WorkPerformed = 'Wrote first.'
            SandboxRootPath = $script:TestRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $first = Add-EccProgressReportEntry @callArguments14
        $before = [IO.File]::ReadAllBytes($first.Path)

        $callArguments15 = @{
            Title = 'Second entry'
            Request = 'Write second.'
            WorkPerformed = 'Wrote second.'
            SandboxRootPath = $script:TestRoot
            Now = $script:Now.AddMinutes(1)
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $second = Add-EccProgressReportEntry @callArguments15

        $second.Succeeded | Should -BeTrue
        $after = [IO.File]::ReadAllBytes($second.Path)
        [Convert]::ToHexString($after[0..($before.Length - 1)]) |
            Should -BeExactly ([Convert]::ToHexString($before))
        ([IO.File]::ReadAllText($second.Path) -split '# ECC Progress Report').Count |
            Should -Be 2
        (Get-ChildItem -LiteralPath $script:TestRoot -File).Count | Should -Be 1
    }

    It 'treats a repeated Entry-ID as an idempotent retry' {
        $entryId = [Guid] '4c4d4c53-6a87-4a4e-b8bf-b94ba7cbe27d'
        $parameters = @{
            Title = 'Idempotent entry'
            Request = 'Write once.'
            WorkPerformed = 'Wrote once.'
            EntryId = $entryId
            SandboxRootPath = $script:TestRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }

        $first = Add-EccProgressReportEntry @parameters
        $lengthAfterFirst = (Get-Item -LiteralPath $first.Path).Length
        $second = Add-EccProgressReportEntry @parameters

        $second.Succeeded | Should -BeTrue
        $second.WasDuplicate | Should -BeTrue
        (Get-Item -LiteralPath $second.Path).Length | Should -Be $lengthAfterFirst
    }

    It 'refuses to append to an invalid existing header' {
        $path = Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        [IO.File]::WriteAllText($path, "# Wrong Header`r`n")
        $before = [IO.File]::ReadAllBytes($path)

        $callArguments16 = @{
            Title = 'Do not append'
            Request = 'Reject invalid file.'
            WorkPerformed = 'Attempted validation.'
            SandboxRootPath = $script:TestRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $result = Add-EccProgressReportEntry @callArguments16

        $result.Succeeded | Should -BeFalse
        $result.Warning | Should -Match 'does not contain a valid header'
        [Convert]::ToHexString([IO.File]::ReadAllBytes($path)) |
            Should -BeExactly ([Convert]::ToHexString($before))
    }

    It 'refuses an unknown progress-report schema without modifying the file' {
        $path = Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        $content = @(
            '# ECC Progress Report'
            ''
            'Schema: ecc-progress-report/v2'
            'Agent-ID: 2026-08-09_A1B2C3D4E5F6_11288'
        ) -join [Environment]::NewLine
        [IO.File]::WriteAllText($path, $content)
        $before = [IO.File]::ReadAllBytes($path)

        $callArguments17 = @{
            Title = 'Reject unknown schema'
            Request = 'Do not mix schemas.'
            WorkPerformed = 'Validated the existing schema.'
            SandboxRootPath = $script:TestRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $result = Add-EccProgressReportEntry @callArguments17

        $result.Succeeded | Should -BeFalse
        $result.Warning | Should -Match 'unsupported schema'
        [Convert]::ToHexString([IO.File]::ReadAllBytes($path)) |
            Should -BeExactly ([Convert]::ToHexString($before))
    }

    It 'returns a warning result when the sandbox root cannot be a directory' {
        $blockedRoot = Join-Path $script:TestRoot 'blocked'
        [IO.File]::WriteAllText($blockedRoot, 'not a directory')

        $callArguments18 = @{
            Title = 'Report failure'
            Request = 'Exercise failure handling.'
            WorkPerformed = 'Attempted an append.'
            SandboxRootPath = $blockedRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $result = Add-EccProgressReportEntry @callArguments18

        $result.Succeeded | Should -BeFalse
        $result.Warning | Should -Not -BeNullOrEmpty
        [IO.File]::ReadAllText($blockedRoot) | Should -BeExactly 'not a directory'
    }

    It 'preserves resolved diagnostics when validation fails before append' {
        $callArguments19 = @{
            Title = 'Invalid entry'
            Request = '   '
            WorkPerformed = 'Do not append.'
            SandboxRootPath = $script:TestRoot
            Now = $script:Now
            MachineToken = $script:MachineToken
            CopilotProcessId = $script:CopilotProcessId
        }
        $result = Add-EccProgressReportEntry @callArguments19

        $result.Succeeded | Should -BeFalse
        $result.Path | Should -BeExactly (
            Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        )
        $result.TimestampLocal | Should -BeExactly '2026-08-09T18:42:42-07:00'
        $result.MachineTokenSource | Should -BeExactly 'Provided'
    }

    It 'serializes concurrent writers targeting the same shard' {
        $jobs = for ($index = 1; $index -le 4; $index++) {
            Start-Job -ScriptBlock {
                param($ModulePath, $Root, $Index)
                Import-Module $ModulePath -Force
                $callArguments20 = @{
                    Title = "Concurrent entry $Index"
                    Request = "Write concurrent entry $Index."
                    WorkPerformed = "Wrote concurrent entry $Index."
                    EntryId = ([Guid]::Parse("00000000-0000-0000-0000-$($Index.ToString('000000000000'))"))
                    SandboxRootPath = $Root
                    Now = '2026-08-09T18:42:42-07:00'
                    MachineToken = 'A1B2C3D4E5F6'
                    CopilotProcessId = 11288
                }
                Add-EccProgressReportEntry @callArguments20
            } -ArgumentList $script:ModulePath, $script:TestRoot, $index
        }

        $results = @($jobs | Receive-Job -Wait -AutoRemoveJob)
        ($results | Where-Object Succeeded).Count | Should -Be 4
        $path = Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        (Get-EccProgressReportEntries -Path $path).Count | Should -Be 4
    }

    It 'returns a warning when the same-file mutex cannot be acquired in time' {
        $path = Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        $mutexName = Get-EccProgressReportMutexName -Path $path
        $readyPath = Join-Path $script:TestRoot 'mutex-ready'
        $job = Start-Job -ScriptBlock {
            param($Name, $ReadyPath)
            $mutex = [Threading.Mutex]::new($false, $Name)
            try {
                $mutex.WaitOne() | Out-Null
                [IO.File]::WriteAllText($ReadyPath, 'ready')
                Start-Sleep -Seconds 4
                $mutex.ReleaseMutex()
            }
            finally {
                $mutex.Dispose()
            }
        } -ArgumentList $mutexName, $readyPath

        try {
            $deadline = [DateTime]::UtcNow.AddSeconds(5)
            while (
                -not (Test-Path -LiteralPath $readyPath) -and
                [DateTime]::UtcNow -lt $deadline
            ) {
                Start-Sleep -Milliseconds 50
            }
            Test-Path -LiteralPath $readyPath | Should -BeTrue

            $callArguments21 = @{
                Title = 'Timeout entry'
                Request = 'Exercise lock timeout.'
                WorkPerformed = 'Attempted a locked append.'
                SandboxRootPath = $script:TestRoot
                Now = $script:Now
                MachineToken = $script:MachineToken
                CopilotProcessId = $script:CopilotProcessId
                LockTimeoutSeconds = 1
            }
            $result = Add-EccProgressReportEntry @callArguments21

            $result.Succeeded | Should -BeFalse
            $result.Warning | Should -Match 'Timed out'
        }
        finally {
            $job | Receive-Job -Wait -AutoRemoveJob | Out-Null
        }
    }
}

Describe 'Progress-report recall helpers' {
    BeforeEach {
        $script:TestRoot = New-EccProgressTestRoot
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:TestRoot) {
            Remove-Item -LiteralPath $script:TestRoot -Recurse -Force
        }
    }

    It 'filters canonical files to the requested local-day window' {
        foreach ($name in @(
            '2026-08-09_A1B2C3D4E5F6_11288-progress.md',
            '2026-08-03_A1B2C3D4E5F6_11288-progress.md',
            '2026-07-11_A1B2C3D4E5F6_11288-progress.md'
        )) {
            [IO.File]::WriteAllText((Join-Path $script:TestRoot $name), '')
        }

        $sevenDay = @(
            $callArguments22 = @{
                RootPath = $script:TestRoot
                Days = 7
                Now = ([DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00'))
            }
            Get-EccProgressReportFiles @callArguments22
        )
        $thirtyDay = @(
            $callArguments23 = @{
                RootPath = $script:TestRoot
                Days = 30
                Now = ([DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00'))
            }
            Get-EccProgressReportFiles @callArguments23
        )

        $sevenDay.Count | Should -Be 2
        $thirtyDay.Count | Should -Be 3
    }

    It 'reports invalid conflict-copy and calendar filenames only when requested' {
        foreach ($name in @(
            '2026-08-09_A1B2C3D4E5F6_11288-progress-PC.md',
            '2026-02-31_A1B2C3D4E5F6_11288-progress.md'
        )) {
            $content = @(
                '# ECC Progress Report'
                ''
                'Schema: ecc-progress-report/v1'
                'Agent-ID: 2026-08-09_A1B2C3D4E5F6_11288'
            ) -join [Environment]::NewLine
            [IO.File]::WriteAllText((Join-Path $script:TestRoot $name), $content)
        }

        $default = @(Get-EccProgressReportFiles -RootPath $script:TestRoot -Days 365)
        $withInvalid = @(
            $callArguments24 = @{
                RootPath = $script:TestRoot
                Days = 365
                IncludeInvalid = $true
            }
            Get-EccProgressReportFiles @callArguments24
        )

        $default.Count | Should -Be 0
        ($withInvalid | Where-Object { -not $_.IsValid }).Count | Should -Be 2
        (
            $withInvalid |
                Where-Object {
                    $_.FileName -eq '2026-08-09_A1B2C3D4E5F6_11288-progress-PC.md'
                }
        ).Searchable | Should -BeTrue
        (
            $withInvalid |
                Where-Object {
                    $_.FileName -eq '2026-02-31_A1B2C3D4E5F6_11288-progress.md'
                }
        ).Searchable | Should -BeFalse
    }

    It 'parses entries and ranks exact identifiers above prose matches' {
        $path = Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        $callArguments25 = @{
            Title = 'Implement shard update'
            Request = 'Update the shard module.'
            WorkPerformed = 'Changed update behavior.'
            Identifiers = @('example/repo', 'Storage.Shards')
            SandboxRootPath = $script:TestRoot
            Now = ([DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00'))
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $first = Add-EccProgressReportEntry @callArguments25
        $callArguments26 = @{
            Title = 'Mention repository in prose'
            Request = 'Discuss example/repo in prose.'
            WorkPerformed = 'Recorded a discussion.'
            SandboxRootPath = $script:TestRoot
            Now = ([DateTimeOffset]::Parse('2026-08-09T13:00:00-07:00'))
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $second = Add-EccProgressReportEntry @callArguments26

        $entries = @(Get-EccProgressReportEntries -Path $path)
        $entries.Count | Should -Be 2
        $callArguments27 = @{
            Entry = $entries[0]
            QueryTerms = @('example/repo')
            Now = ([DateTimeOffset]::Parse('2026-08-09T14:00:00-07:00'))
        }
        $identifierScore = Get-EccProgressReportCandidateScore @callArguments27
        $callArguments28 = @{
            Entry = $entries[1]
            QueryTerms = @('example/repo')
            Now = ([DateTimeOffset]::Parse('2026-08-09T14:00:00-07:00'))
        }
        $proseScore = Get-EccProgressReportCandidateScore @callArguments28

        $first.Succeeded | Should -BeTrue
        $second.Succeeded | Should -BeTrue
        $identifierScore | Should -BeGreaterThan $proseScore
    }

    It 'parses failed approaches and returns an empty array for older reports' {
        $path = Join-Path $script:TestRoot '2026-08-09_A1B2C3D4E5F6_11288-progress.md'
        $oldArguments = @{
            Title = 'Record an earlier result'
            Request = 'Investigate the regression.'
            WorkPerformed = 'Compared the previous hypotheses.'
            SandboxRootPath = $script:TestRoot
            Now = ([DateTimeOffset]::Parse('2026-08-09T11:00:00-07:00'))
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $oldResult = Add-EccProgressReportEntry @oldArguments
        $arguments = @{
            Title = 'Record ruled-out approaches'
            Request = 'Investigate the regression.'
            WorkPerformed = 'Compared the previous hypotheses.'
            FailedApproaches = @(
                'Increased timeout; 401 still returned immediately.',
                '[Disproved] Retried POST directly; duplicate emails remained.'
            )
            SandboxRootPath = $script:TestRoot
            Now = ([DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00'))
            MachineToken = 'A1B2C3D4E5F6'
            CopilotProcessId = 11288
        }
        $result = Add-EccProgressReportEntry @arguments
        $entries = @(Get-EccProgressReportEntries -Path $path)

        $oldResult.Succeeded | Should -BeTrue
        $result.Succeeded | Should -BeTrue
        $entries[0].FailedApproaches.Count | Should -Be 0
        $entries[1].FailedApproaches.Count | Should -Be 2
        $entries[1].FailedApproaches[0] | Should -BeExactly 'Increased timeout; 401 still returned immediately.'
    }

    It 'searches failed-approach text during candidate scoring' {
        $entry = [pscustomobject]@{
            Identifiers = @()
            Title = ''
            Request = ''
            WorkPerformed = ''
            Decisions = ''
            FailedApproaches = @('Increased timeout; 401 still returned immediately.')
            LimitationsAndRisks = ''
            RecoveryNextStep = ''
            Timestamp = [DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00')
        }
        $score = Get-EccProgressReportCandidateScore -Entry $entry -QueryTerms @('401')

        $score | Should -BeGreaterThan 0
    }

    It 'ranks exact artifact identifiers above repository identifiers' {
        $artifactEntry = [pscustomobject]@{
            Identifiers = @('PR#12345')
            Title = ''
            Request = ''
            WorkPerformed = ''
            Decisions = ''
            LimitationsAndRisks = ''
            RecoveryNextStep = ''
            Timestamp = [DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00')
        }
        $repositoryEntry = [pscustomobject]@{
            Identifiers = @('example/project/repository')
            Title = ''
            Request = ''
            WorkPerformed = ''
            Decisions = ''
            LimitationsAndRisks = ''
            RecoveryNextStep = ''
            Timestamp = [DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00')
        }
        $now = [DateTimeOffset]::Parse('2026-08-09T14:00:00-07:00')

        $callArguments29 = @{
            Entry = $artifactEntry
            QueryTerms = @('PR#12345')
            Now = $now
        }
        $artifactScore = Get-EccProgressReportCandidateScore @callArguments29
        $callArguments30 = @{
            Entry = $repositoryEntry
            QueryTerms = @('example/project/repository')
            Now = $now
        }
        $repositoryScore = Get-EccProgressReportCandidateScore @callArguments30

        $artifactScore | Should -BeGreaterThan $repositoryScore
    }

    It 'does not let recency outrank a real prose match' {
        $matchingEntry = [pscustomobject]@{
            Identifiers = @()
            Title = ''
            Request = 'Continue work on shards.'
            WorkPerformed = ''
            Decisions = ''
            LimitationsAndRisks = ''
            RecoveryNextStep = ''
            Timestamp = [DateTimeOffset]::Parse('2026-07-15T12:00:00-07:00')
        }
        $recentEntry = [pscustomobject]@{
            Identifiers = @()
            Title = ''
            Request = 'Unrelated work.'
            WorkPerformed = ''
            Decisions = ''
            LimitationsAndRisks = ''
            RecoveryNextStep = ''
            Timestamp = [DateTimeOffset]::Parse('2026-08-09T12:00:00-07:00')
        }
        $now = [DateTimeOffset]::Parse('2026-08-09T14:00:00-07:00')

        $callArguments31 = @{
            Entry = $matchingEntry
            QueryTerms = @('shards')
            Now = $now
        }
        $matchingScore = Get-EccProgressReportCandidateScore @callArguments31
        $callArguments32 = @{
            Entry = $recentEntry
            QueryTerms = @('shards')
            Now = $now
        }
        $recentScore = Get-EccProgressReportCandidateScore @callArguments32

        $matchingScore | Should -BeGreaterThan $recentScore
    }
}

Describe 'Progress-report command wrapper' {
    BeforeEach {
        $script:TestRoot = New-EccProgressTestRoot
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:TestRoot) {
            Remove-Item -LiteralPath $script:TestRoot -Recurse -Force
        }
    }

    It 'documents the command and every parameter with concise help' {
        $writer = Join-Path $PSScriptRoot '..\ecc-util-progress-report-write.ps1'
        $help = Get-Help $writer -Full
        $command = Get-Command $writer
        $parameterNames = @(
            'Title',
            'Request',
            'WorkPerformed',
            'Identifier',
            'Decision',
            'FailedApproaches',
            'LimitationsAndRisks',
            'RecoveryNextStep',
            'ReferenceResource',
            'EntryId',
            'RootPath',
            'SandboxRootPath',
            'LockTimeoutSeconds'
        )

        $help.Synopsis | Should -Match 'structured recovery report'
        @($help.Examples.example).Count | Should -BeGreaterOrEqual 2
        foreach ($parameterName in $parameterNames) {
            $parameterHelp = @(
                $help.Parameters.parameter |
                    Where-Object { $_.Name -eq $parameterName }
            )
            $parameterHelp.Count | Should -Be 1
            $parameterHelp[0].Description.Text | Should -Not -BeNullOrEmpty

            $parameterAttributes = @(
                $command.Parameters[$parameterName].Attributes |
                    Where-Object {
                        $_ -is [System.Management.Automation.ParameterAttribute]
                    }
            )
            $parameterAttributes.Count | Should -BeGreaterThan 0
            $parameterAttributes[0].HelpMessage | Should -Not -BeNullOrEmpty
        }
    }

    It 'writes without a Copilot ancestor or explicit CopilotProcessId' {
        $writer = Join-Path $PSScriptRoot '..\ecc-util-progress-report-write.ps1'
        $entryId = [Guid]::NewGuid()
        $arguments = @{
            Title = 'Linux wrapper smoke test'
            Request = 'Write a report outside a Copilot process tree.'
            WorkPerformed = 'Used the current process identity automatically.'
            FailedApproaches = @('Tried an implicit ancestor; unavailable in this process tree.')
            EntryId = $entryId
            SandboxRootPath = $script:TestRoot
        }

        $result = & $writer @arguments
        $entries = @(Get-EccProgressReportEntries -Path $result.Path)

        $result.Succeeded | Should -BeTrue
        $result.WasDuplicate | Should -BeFalse
        $entries.Count | Should -Be 1
        $entries[0].EntryId | Should -BeExactly $entryId.ToString('D')
        $entries[0].FailedApproaches[0] | Should -BeExactly 'Tried an implicit ancestor; unavailable in this process tree.'
    }
}
