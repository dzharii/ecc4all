#requires -Version 7.0

Describe 'Playwright MCP pool lifecycle' {
    BeforeAll {
        $componentRoot = Split-Path -Path $PSScriptRoot -Parent
        Import-Module (Join-Path $componentRoot '../../eccbin/lib-ecc-std.psm1') -Force -Global
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpPool.psm1') -Force
        $repositoryRoot = Split-Path -Path (Split-Path -Path $componentRoot -Parent) -Parent
    }

    BeforeEach {
        Import-Module (Join-Path $componentRoot '../../eccbin/lib-ecc-std.psm1') -Force -Global
        $poolRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-EccDirectory $poolRoot
    }

    AfterEach {
        Remove-EccPathIfExists $poolRoot -Recurse
    }

    It 'resolves runtime state outside a checkout and rejects repository-local state' {
        $environment = @{
            LOCALAPPDATA = ''
            XDG_STATE_HOME = Join-Path $TestDrive 'state'
            XDG_DATA_HOME = ''
            HOME = Join-Path $TestDrive 'home'
            ECC_SENSITIVE_STORAGE_ROOT = ''
        }
        $resolveParameters = @{
            ConfiguredRoot = 'auto'
            RepositoryRoot = $repositoryRoot
            EnvironmentValues = $environment
        }
        $resolved = Resolve-PlaywrightMcpRuntimeRoot @resolveParameters

        $resolved | Should -Be (Join-EccPath $environment.XDG_STATE_HOME 'ecc' 'playwright')
        {
            $resolveParameters.ConfiguredRoot = Join-Path $repositoryRoot '.runtime'
            Resolve-PlaywrightMcpRuntimeRoot @resolveParameters
        } | Should -Throw '*inside the repository*'
    }

    It 'requires an exact stable process identity before reclaiming' {
        $identity = Get-PlaywrightMcpProcessIdentity -ProcessId $PID
        $identity.processStartIdentity = "$($identity.processStartIdentity)-different"

        Test-PlaywrightMcpProcessIdentity -Identity $identity | Should -BeFalse
    }

    It 'reuses one healthy lease per session and enforces capacity' {
        $firstParameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'session-one'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
            MaxBrowserInstances = 1
        }
        $first = New-PlaywrightMcpPoolLease @firstParameters
        $reused = New-PlaywrightMcpPoolLease @firstParameters
        $firstParameters.SessionId = 'session-two'
        $busy = New-PlaywrightMcpPoolLease @firstParameters

        $first.status | Should -Be 'acquired'
        $reused.status | Should -Be 'existing'
        $reused.allocation.leaseId | Should -Be $first.allocation.leaseId
        $busy.status | Should -Be 'resource-busy'
        $busy.reason | Should -Be 'capacity-exhausted'
        $busy.retryable | Should -BeTrue
    }

    It 'prevents concurrent allocation of the same persistent profile' {
        $profile = Join-Path $TestDrive 'persistent-profile'
        $parameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'persistent-one'
            Provider = 'codex'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'firefox'
            ProfileMode = 'persistent'
            ProfileDirectory = $profile
            MaxBrowserInstances = 5
        }
        $first = New-PlaywrightMcpPoolLease @parameters
        $parameters.SessionId = 'persistent-two'
        $second = New-PlaywrightMcpPoolLease @parameters

        $first.status | Should -Be 'acquired'
        $second.status | Should -Be 'resource-busy'
        $second.reason | Should -Be 'persistent-profile-in-use'
    }

    It 'keeps mixed-mode leases independent while sharing capacity and private diagnostics' {
        $parameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'dual-normal'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'firefox'
            ProfileMode = 'persistent'
            ProfileDirectory = Join-Path $TestDrive 'dual-profile'
            MaxBrowserInstances = 2
        }
        $normal = New-PlaywrightMcpPoolLease @parameters
        $parameters.SessionId = 'dual-private'
        $parameters.ProfileMode = 'isolated'
        $parameters.ProfileDirectory = ''
        $private = New-PlaywrightMcpPoolLease @parameters
        $reused = New-PlaywrightMcpPoolLease @parameters
        $parameters.SessionId = 'another-private'
        $busy = New-PlaywrightMcpPoolLease @parameters

        $normal.status | Should -Be 'acquired'
        $private.status | Should -Be 'acquired'
        $private.allocation.leaseId | Should -Not -Be $normal.allocation.leaseId
        $reused.allocation.leaseId | Should -Be $private.allocation.leaseId
        $busy.reason | Should -Be 'capacity-exhausted'
        $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot -SessionId 'dual-private'
        $status.ownAllocation.profileMode | Should -Be 'isolated'
        $status.running | Should -Be 2

        $release = @{
            RuntimeRoot = $poolRoot
            SessionId = 'dual-private'
            LeaseId = $private.allocation.leaseId
            Generation = $private.allocation.generation
        }
        (Remove-PlaywrightMcpPoolLease @release).status | Should -Be 'released'
        $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot -SessionId 'dual-normal'
        $status.running | Should -Be 1
        $status.ownAllocation.leaseId | Should -Be $normal.allocation.leaseId
        $status.ownAllocation.profileMode | Should -Be 'persistent'
        (New-PlaywrightMcpPoolLease @parameters).status | Should -Be 'acquired'
    }

    It 'refuses cross-profile or cross-process reuse of an existing session identity' {
        $parameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'collision'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'firefox'
            ProfileMode = 'persistent'
            ProfileDirectory = Join-Path $TestDrive 'collision-profile'
        }
        $normal = New-PlaywrightMcpPoolLease @parameters
        $parameters.ProfileMode = 'isolated'
        (New-PlaywrightMcpPoolLease @parameters).reason | Should -Be 'session-allocation-mismatch'
        $parameters.ProfileMode = 'persistent'
        $parameters.ProfileDirectory = Join-Path $TestDrive 'other-profile'
        (New-PlaywrightMcpPoolLease @parameters).reason | Should -Be 'session-allocation-mismatch'
        $parameters.ProfileDirectory = Join-Path $TestDrive 'collision-profile'
        $parameters.SupervisorProcessId = $PID + 1
        (New-PlaywrightMcpPoolLease @parameters).reason | Should -Be 'session-allocation-mismatch'
        $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot -SessionId 'collision'
        $status.running | Should -Be 1
        $status.ownAllocation.leaseId | Should -Be $normal.allocation.leaseId
    }

    It 'requires matching ownership and lease generation before mutation' {
        $acquireParameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'session-one'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
        }
        $first = New-PlaywrightMcpPoolLease @acquireParameters
        $startedParameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'session-one'
            LeaseId = $first.allocation.leaseId
            Generation = $first.allocation.generation
            Activity = 'operation-start'
        }
        $started = Update-PlaywrightMcpPoolLease @startedParameters
        $releaseParameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'session-one'
            LeaseId = 'obsolete-lease'
            Generation = $first.allocation.generation
        }
        $oldRelease = Remove-PlaywrightMcpPoolLease @releaseParameters
        $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot -SessionId 'session-one'
        $startedParameters.Activity = 'operation-complete'
        $completed = Update-PlaywrightMcpPoolLease @startedParameters

        $started.status | Should -Be 'updated'
        $oldRelease.status | Should -Be 'stale-lease'
        $status.ownAllocation.inFlightOperations | Should -Be 1
        $completed.status | Should -Be 'updated'
    }

    It 'requires lease identity for release and verifies browser cleanup before release' {
        $releaseCommand = Get-Command Remove-PlaywrightMcpPoolLease
        @(
            $releaseCommand.Parameters.LeaseId.Attributes |
                Where-Object {
                    $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory
                }
        ).Count | Should -Be 1
        @(
            $releaseCommand.Parameters.Generation.Attributes |
                Where-Object {
                    $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory
                }
        ).Count | Should -Be 1

        $startParameters = @{
            FilePath = 'pwsh'
            PassThru = $true
            ArgumentList = @('-NoProfile', '-Command', 'Start-Sleep -Seconds 60')
        }
        $browserProcess = Start-Process @startParameters
        try {
            $acquireParameters = @{
                RuntimeRoot = $poolRoot
                SessionId = 'cleanup-release'
                Provider = 'copilot'
                OwnerProcessId = $PID
                SupervisorProcessId = $PID
                McpProcessId = $PID
                Browser = 'chromium'
            }
            $lease = New-PlaywrightMcpPoolLease @acquireParameters
            $recordPath = Join-EccPath $poolRoot 'pool/default/records' "$($lease.allocation.slotId).json"
            $record = Read-EccJsonFile $recordPath -AsHashtable
            $record.browser.processes = @(Get-PlaywrightMcpProcessIdentity -ProcessId $browserProcess.Id)
            Write-EccJsonFile -Path $recordPath -Value $record -Compress -Atomic

            $releaseParameters = @{
                RuntimeRoot = $poolRoot
                SessionId = 'cleanup-release'
                LeaseId = $lease.allocation.leaseId
                Generation = $lease.allocation.generation
                CleanupResources = $true
                ShutdownTimeoutSeconds = 2
            }
            $released = Remove-PlaywrightMcpPoolLease @releaseParameters

            $released.status | Should -Be 'released'
            Get-Process -Id $browserProcess.Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
            Test-EccFilePath $recordPath | Should -BeFalse
        }
        finally {
            Stop-Process -Id $browserProcess.Id -ErrorAction SilentlyContinue
            $browserProcess.Dispose()
        }
    }

    It 'quarantines corrupt tracking records without treating them as capacity' {
        $recordsRoot = Join-EccPath $poolRoot 'pool' 'default' 'records'
        New-EccDirectory $recordsRoot
        Set-Content -LiteralPath (Join-EccPath $recordsRoot 'broken.json') -Value '{broken'

        $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot -SessionId 'session-one'

        $status.running | Should -Be 0
        $status.quarantinedRecords | Should -BeGreaterOrEqual 1
        (Get-ChildItem -LiteralPath (Join-EccPath $poolRoot 'pool' 'default' 'quarantine')).Count |
            Should -BeGreaterOrEqual 2
    }

    It 'marks stale live leases suspect without reclaiming them' {
        $acquireParameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'long-operation'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
        }
        $first = New-PlaywrightMcpPoolLease @acquireParameters
        $recordPath = Join-EccPath $poolRoot 'pool/default/records' "$($first.allocation.slotId).json"
        $record = Read-EccJsonFile $recordPath -AsHashtable
        $record.activity.lastHeartbeatUtc = [DateTime]::UtcNow.AddMinutes(-3).ToString('o')
        $record.activity.inFlightOperations = 1
        Write-EccJsonFile -Path $recordPath -Value $record -Compress -Atomic

        $reconcileParameters = @{
            RuntimeRoot = $poolRoot
            SuspectAfterSeconds = 60
            AbandonmentCheckAfterSeconds = 120
        }
        [void](Sync-PlaywrightMcpPool @reconcileParameters)
        $state = Read-EccJsonFile $recordPath -AsHashtable

        $state.state | Should -Be 'suspect'
        $state.activity.inFlightOperations | Should -Be 1
    }

    It 'reclaims an expired idle lease even while heartbeats are fresh' {
        $parameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'idle-slot'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
        }
        $lease = New-PlaywrightMcpPoolLease @parameters
        $recordPath = Join-EccPath $poolRoot 'pool/default/records' "$($lease.allocation.slotId).json"
        $record = Read-EccJsonFile $recordPath -AsHashtable
        $record.activity.lastHeartbeatUtc = [DateTime]::UtcNow.ToString('o')
        $record.activity.lastToolCallCompletedUtc = [DateTime]::UtcNow.
            AddMinutes(-2).
            ToString('o')
        $record.activity.inFlightOperations = 0
        $record.mcp.processId = 2147483647
        $record.mcp.processStartIdentity = 'missing-idle-mcp'
        Write-EccJsonFile -Path $recordPath -Value $record -Compress -Atomic

        $reconcileArguments = @{
            RuntimeRoot = $poolRoot
            IdleTimeoutSeconds = 60
        }
        $reconciled = Sync-PlaywrightMcpPool @reconcileArguments

        $reconciled.reclaimed | Should -Be 1
        Test-EccFilePath $recordPath | Should -BeFalse
        (Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot).running | Should -Be 0
    }

    It 'never reclaims an in-flight operation as idle' {
        $parameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'active-slot'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
        }
        $lease = New-PlaywrightMcpPoolLease @parameters
        $recordPath = Join-EccPath $poolRoot 'pool/default/records' "$($lease.allocation.slotId).json"
        $record = Read-EccJsonFile $recordPath -AsHashtable
        $record.activity.lastHeartbeatUtc = [DateTime]::UtcNow.ToString('o')
        $record.activity.lastToolCallCompletedUtc = [DateTime]::UtcNow.
            AddHours(-2).
            ToString('o')
        $record.activity.inFlightOperations = 1
        Write-EccJsonFile -Path $recordPath -Value $record -Compress -Atomic

        $reconcileArguments = @{
            RuntimeRoot = $poolRoot
            IdleTimeoutSeconds = 1
        }
        $reconciled = Sync-PlaywrightMcpPool @reconcileArguments
        $state = Read-EccJsonFile $recordPath -AsHashtable

        $reconciled.reclaimed | Should -Be 0
        Test-EccFilePath $recordPath | Should -BeTrue
        [int] $state.activity.inFlightOperations | Should -Be 1
    }

    It 'treats a process exit race as a non-fatal stop' {
        InModuleScope PlaywrightMcpPool {
            $script:IdentityChecks = 0
            Mock Test-PlaywrightMcpProcessIdentity {
                $script:IdentityChecks += 1
                $script:IdentityChecks -eq 1
            }
            Mock Stop-Process {
                throw 'Cannot find a process with the specified process identifier.'
            }

            $identity = @{
                processId = 123456
                processStartUtc = [DateTime]::UtcNow.ToString('o')
                processStartIdentity = 'race-identity'
            }
            Stop-PlaywrightMcpVerifiedProcess -Identity $identity | Should -BeFalse
        }
    }

    It 'rejects descendant command lines that target a personal browser profile' {
        InModuleScope PlaywrightMcpPool {
            Mock Test-PlaywrightMcpProcessIdentity { $true }
            Mock Get-PlaywrightMcpProcessCommandLine {
                if ($IsWindows) {
                    'chrome.exe --user-data-dir=C:\Users\test\AppData\Local\Google\Chrome\User Data'
                }
                else {
                    "chrome --user-data-dir=$HOME/.config/chromium"
                }
            }

            $record = @{
                browser = @{
                    profileMode = 'isolated'
                    profileDirectory = ''
                }
            }
            $identity = @{
                processId = 123456
                processStartUtc = [DateTime]::UtcNow.ToString('o')
                processStartIdentity = 'browser-identity'
            }
            $arguments = @{
                Identity = $identity
                Record = $record
            }

            Test-PlaywrightMcpManagedBrowserProcess @arguments | Should -BeFalse
        }
    }

    It 'continues reconciliation after one record cleanup fails' {
        $parameters = @{
            RuntimeRoot = $poolRoot
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
        }
        $parameters.SessionId = 'failed-record'
        $first = New-PlaywrightMcpPoolLease @parameters
        $parameters.SessionId = 'next-record'
        $second = New-PlaywrightMcpPoolLease @parameters
        $recordsRoot = Join-EccPath $poolRoot 'pool/default/records'
        $firstPath = Join-EccPath $recordsRoot "$($first.allocation.slotId).json"
        $secondPath = Join-EccPath $recordsRoot "$($second.allocation.slotId).json"

        foreach ($recordCase in @(
            @{ Path = $firstPath; McpProcessId = 310001 },
            @{ Path = $secondPath; McpProcessId = 310002 }
        )) {
            $record = Read-EccJsonFile $recordCase.Path -AsHashtable
            $record.owner.processStartIdentity = 'dead-owner'
            $record.supervisor.processStartIdentity = 'dead-supervisor'
            $record.mcp.processId = $recordCase.McpProcessId
            $record.mcp.processStartIdentity = 'dead-mcp'
            Write-EccJsonFile -Path $recordCase.Path -Value $record -Compress -Atomic
        }

        Mock -ModuleName PlaywrightMcpPool Stop-PlaywrightMcpVerifiedProcess {
            param($Identity)
            if ([int] $Identity.processId -eq 310001) {
                throw 'simulated managed process cleanup failure'
            }
            return $false
        }

        $reconciled = Sync-PlaywrightMcpPool -RuntimeRoot $poolRoot

        $reconciled.reclaimed | Should -Be 1
        $reconciled.quarantined | Should -Be 1
        Test-EccFilePath $firstPath | Should -BeFalse
        Test-EccFilePath $secondPath | Should -BeFalse
        @(
            Get-ChildItem (Join-EccPath $poolRoot 'pool/default/quarantine') -File
        ).Count | Should -Be 1
    }

    It 'moves failed release cleanup out of records before profile reuse' {
        $profile = Join-Path $TestDrive 'quarantine-profile'
        $parameters = @{
            RuntimeRoot = $poolRoot
            SessionId = 'cleanup-failure'
            Provider = 'copilot'
            OwnerProcessId = $PID
            SupervisorProcessId = $PID
            McpProcessId = $PID
            Browser = 'chromium'
            ProfileMode = 'persistent'
            ProfileDirectory = $profile
        }
        $lease = New-PlaywrightMcpPoolLease @parameters
        $recordsRoot = Join-EccPath $poolRoot 'pool/default/records'
        $recordPath = Join-EccPath $recordsRoot "$($lease.allocation.slotId).json"
        $record = Read-EccJsonFile $recordPath -AsHashtable
        $record.browser.processes = @(
            Get-PlaywrightMcpProcessIdentity -ProcessId $PID
        )
        Write-EccJsonFile -Path $recordPath -Value $record -Compress -Atomic

        Mock -ModuleName PlaywrightMcpPool Stop-PlaywrightMcpVerifiedProcess {
            throw 'simulated browser stop failure'
        }

        $releaseArguments = @{
            RuntimeRoot = $poolRoot
            SessionId = 'cleanup-failure'
            LeaseId = $lease.allocation.leaseId
            Generation = $lease.allocation.generation
            CleanupResources = $true
        }
        $released = Remove-PlaywrightMcpPoolLease @releaseArguments
        $parameters.SessionId = 'replacement-session'
        $replacement = New-PlaywrightMcpPoolLease @parameters

        $released.status | Should -Be 'cleanup-failed'
        Test-EccFilePath $recordPath | Should -BeFalse
        @(
            Get-ChildItem (Join-EccPath $poolRoot 'pool/default/quarantine') -File
        ).Count | Should -Be 1
        $replacement.status | Should -Be 'acquired'
    }

    It 'reacquires a fresh lease on the next browser call after idle reclamation' {
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        Import-Module (Join-Path $componentRoot '../../eccbin/lib-ecc-std.psm1') -Force -Global
        $jsRuntime = $null
        try { $jsRuntime = Resolve-PlaywrightMcpJsRuntime } catch { }
        $pwsh = Get-Command pwsh -ErrorAction SilentlyContinue
        if ($null -eq $jsRuntime -or $null -eq $pwsh) {
            Set-ItResult -Skipped -Because 'Node.js 20+ or Bun 1.4+ and PowerShell are required.'
            return
        }

        $fakeMcp = Join-Path $TestDrive 'fake-mcp.js'
        @'
'use strict';
const readline = require('node:readline');
const input = readline.createInterface({ input: process.stdin });
input.on('line', line => {
  let message;
  try { message = JSON.parse(line); }
  catch { return; }
  process.stdout.write(JSON.stringify({
    jsonrpc: '2.0',
    id: message.id,
    result: { content: [{ type: 'text', text: 'ok' }] },
  }) + '\n');
});
'@ | Set-Content -LiteralPath $fakeMcp -Encoding utf8

        $driver = Join-Path $TestDrive 'supervisor-idle-driver.js'
        @'
'use strict';
const { spawn, spawnSync } = require('node:child_process');
const readline = require('node:readline');
const fs = require('node:fs');

const [componentRoot, runtimeRoot, fakeMcp, powerShellPath] = process.argv.slice(2);
const manager = `${componentRoot}/Manage-PlaywrightMcp.ps1`;
const supervisor = `${componentRoot}/tools/playwright-mcp-supervisor.js`;
const sessionId = 'supervisor-idle-reacquire';
const env = {
  ...process.env,
  ECC_MCP_PLAYWRIGHT_CLI_PATH: fakeMcp,
  ECC_MCP_PLAYWRIGHT_MANAGE_PATH: manager,
  ECC_MCP_PLAYWRIGHT_POWERSHELL_PATH: powerShellPath,
  ECC_MCP_PLAYWRIGHT_SERVER_ARGUMENTS: '[]',
  ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT: runtimeRoot,
  ECC_AGENT_SESSION_ID: sessionId,
  ECC_AGENT_PROVIDER: 'pester',
  ECC_AGENT_OWNER_PROCESS_ID: String(process.pid),
  ECC_MCP_PLAYWRIGHT_BROWSER: 'chromium',
  ECC_MCP_PLAYWRIGHT_PROFILE_MODE: 'isolated',
  ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY: '',
  ECC_MCP_PLAYWRIGHT_MAX_BROWSER_INSTANCES: '5',
  ECC_MCP_PLAYWRIGHT_HEARTBEAT_INTERVAL_SECONDS: '1',
  ECC_MCP_PLAYWRIGHT_SUSPECT_AFTER_SECONDS: '60',
  ECC_MCP_PLAYWRIGHT_ABANDONMENT_CHECK_AFTER_SECONDS: '120',
  ECC_MCP_PLAYWRIGHT_CLEANUP_INTERVAL_SECONDS: '1',
  ECC_MCP_PLAYWRIGHT_SHUTDOWN_TIMEOUT_SECONDS: '2',
  ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS: '1',
  ECC_MCP_PLAYWRIGHT_ACQUIRE_TIMEOUT_SECONDS: '10',
};

function sleep(milliseconds) {
  return new Promise(resolve => setTimeout(resolve, milliseconds));
}

function managerStatus() {
  const result = spawnSync(powerShellPath, [
    '-NoLogo', '-NoProfile', '-File', manager,
    '-Action', 'status',
    '-RuntimeRoot', runtimeRoot,
    '-SessionId', sessionId,
  ], { env, encoding: 'utf8' });
  if (result.status !== 0) {
    throw new Error(result.stderr || result.stdout);
  }
  return JSON.parse(result.stdout);
}

const child = spawn(process.execPath, [supervisor], {
  env,
  stdio: ['pipe', 'pipe', 'inherit'],
});
const pending = new Map();
readline.createInterface({ input: child.stdout }).on('line', line => {
  let message;
  try { message = JSON.parse(line); }
  catch { return; }
  const waiter = pending.get(String(message.id));
  if (waiter) {
    pending.delete(String(message.id));
    waiter(message);
  }
});

function request(id) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timed out waiting for ${id}`)), 10000);
    pending.set(String(id), message => {
      clearTimeout(timer);
      resolve(message);
    });
    child.stdin.write(JSON.stringify({
      jsonrpc: '2.0',
      id,
      method: 'tools/call',
      params: { name: 'browser_snapshot', arguments: {} },
    }) + '\n');
  });
}

async function main() {
  await request(1);
  const first = managerStatus();
  await sleep(2800);
  const idle = managerStatus();
  await request(2);
  const second = managerStatus();
  child.stdin.end();
  const exitCode = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Supervisor did not exit.')), 10000);
    child.once('exit', code => {
      clearTimeout(timer);
      resolve(code);
    });
  });
  await sleep(200);
  const final = managerStatus();
  console.log(JSON.stringify({
    firstGeneration: first.ownAllocation.generation,
    idleRunning: idle.running,
    secondGeneration: second.ownAllocation.generation,
    secondRunning: second.running,
    finalRunning: final.running,
    exitCode,
  }));
}

main().catch(error => {
  child.kill('SIGTERM');
  console.error(error.stack || String(error));
  process.exitCode = 1;
});
'@ | Set-Content -LiteralPath $driver -Encoding utf8

        $runtime = Join-Path $TestDrive 'supervisor-runtime'
        $output = & $jsRuntime.ExecutablePath $driver $componentRoot $runtime $fakeMcp $pwsh.Source 2>&1 |
            Out-String
        $LASTEXITCODE | Should -Be 0
        $result = $output.Trim().Split("`n") |
            Select-Object -Last 1 |
            ConvertFrom-Json
        $result.idleRunning | Should -Be 0
        $result.secondGeneration | Should -BeGreaterThan $result.firstGeneration
        $result.secondRunning | Should -Be 1
        $result.finalRunning | Should -Be 0
        $result.exitCode | Should -Be 0
    }

    It 'reclaims a dead owner by terminating only recorded managed processes' {
        $processes = @(
            Start-Process -FilePath 'pwsh' -PassThru -ArgumentList @(
                '-NoProfile', '-Command', 'Start-Sleep -Seconds 60'
            )
            Start-Process -FilePath 'pwsh' -PassThru -ArgumentList @(
                '-NoProfile', '-Command', 'Start-Sleep -Seconds 60'
            )
            Start-Process -FilePath 'pwsh' -PassThru -ArgumentList @(
                '-NoProfile', '-Command', 'Start-Sleep -Seconds 60'
            )
        )
        try {
            $acquireParameters = @{
                RuntimeRoot = $poolRoot
                SessionId = 'abandoned'
                Provider = 'copilot'
                OwnerProcessId = $processes[0].Id
                SupervisorProcessId = $processes[1].Id
                McpProcessId = $processes[2].Id
                Browser = 'chromium'
            }
            $acquired = New-PlaywrightMcpPoolLease @acquireParameters
            $acquired.status | Should -Be 'acquired'
            Stop-Process -Id $processes[0].Id
            $processes[0].WaitForExit()

            $reconcileParameters = @{
                RuntimeRoot = $poolRoot
                SuspectAfterSeconds = 1
                AbandonmentCheckAfterSeconds = 1
                ShutdownTimeoutSeconds = 1
            }
            $reconciled = Sync-PlaywrightMcpPool @reconcileParameters
            $status = Get-PlaywrightMcpPoolStatus -RuntimeRoot $poolRoot -SessionId 'abandoned'

            $reconciled.reclaimed | Should -Be 1
            $status.running | Should -Be 0
            Get-Process -Id $processes[1].Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
            Get-Process -Id $processes[2].Id -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        }
        finally {
            foreach ($process in $processes) {
                Stop-Process -Id $process.Id -ErrorAction SilentlyContinue
                $process.Dispose()
            }
        }
    }

    It 'never exceeds capacity during simultaneous acquisition' {
        $modulePath = Join-Path $componentRoot 'PlaywrightMcpPool.psm1'
        $processes = @()
        $resultPaths = @()
        try {
            for ($index = 0; $index -lt 6; $index++) {
                $resultPath = Join-Path $poolRoot "result-$index.json"
                $resultPaths += $resultPath
                $script = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$($modulePath.Replace("'", "''"))' -Force -WarningAction SilentlyContinue
`$arguments = @{
    RuntimeRoot = '$($poolRoot.Replace("'", "''"))'
    SessionId = 'race-$index'
    Provider = 'test'
    OwnerProcessId = `$PID
    SupervisorProcessId = `$PID
    McpProcessId = `$PID
    Browser = 'chromium'
    MaxBrowserInstances = 5
}
New-PlaywrightMcpPoolLease @arguments | ConvertTo-Json -Depth 8 -Compress |
    Set-Content -LiteralPath '$($resultPath.Replace("'", "''")).tmp'
Move-Item -LiteralPath '$($resultPath.Replace("'", "''")).tmp' -Destination '$($resultPath.Replace("'", "''"))'
Start-Sleep -Seconds 120
"@
                $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
                $startParameters = @{
                    FilePath = 'pwsh'
                    PassThru = $true
                    ArgumentList = @('-NoProfile', '-EncodedCommand', $encoded)
                }
                $processes += Start-Process @startParameters
            }

            $deadline = [DateTime]::UtcNow.AddSeconds(60)
            while (@(Get-ChildItem -LiteralPath $poolRoot -Filter 'result-*.json').Count -lt 6 -and
                [DateTime]::UtcNow -lt $deadline) {
                foreach ($process in $processes) {
                    if ($process.HasExited) {
                        throw "Acquisition worker $($process.Id) exited early with code $($process.ExitCode)."
                    }
                }
                Start-Sleep -Milliseconds 50
            }
            $missing = @($resultPaths | Where-Object { -not (Test-EccFilePath $_) })
            if ($missing.Count -gt 0) {
                throw "Timed out waiting for acquisition results: $($missing -join ', ')"
            }
            $results = @(
                foreach ($path in $resultPaths) {
                    Read-EccJsonFile $path
                }
            )
            @($results | Where-Object status -eq 'acquired').Count | Should -Be 5
            @($results | Where-Object status -eq 'resource-busy').Count | Should -Be 1
            @($results | Where-Object reason -eq 'capacity-exhausted').Count | Should -Be 1
        }
        finally {
            foreach ($process in $processes) {
                if (-not $process.HasExited) {
                    Stop-Process -Id $process.Id -ErrorAction SilentlyContinue
                }
                $process.WaitForExit()
                $process.Dispose()
            }
        }
    }
}
