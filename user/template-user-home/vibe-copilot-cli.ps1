#!/usr/bin/env pwsh
#requires -Version 7.0

param(
    # Open Copilot CLI's interactive session picker (--resume) instead of starting a new session.
    [switch] $Resume
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Set modelName to pin a model, or leave it empty to use the provider's default; updated records when the choice was reviewed.
$PreferredAgentModel = @{
    modelName = ''
    updated = ''
}

# INITIAL AGENT PROMPT - edit this block to customize startup instructions.
$initialPrompt = @'
For this initial prompt, reply ACK and briefly promise that you will run further initialization steps later.
(You must always keep your promises). Do not run commands or read files yet.
Before acting on the next user request, run ecc-sys-user-whoami.ps1 and review
its output. Read and follow every applicable AGENTS.md it identifies, including
the ECC repository root and the launch-context parent-to-child instruction chain,
before doing the requested work.
Also discover and remember the current session log/transcript file path (e.g., JSONL)
from runtime context, environment, or local agent storage to include in progress reports
(strongly desired, optional; continue normally if unavailable).
Write a progress report (use skill) after completing each meaningful milestone,
summarizing (detailed, with identifiers) what was accomplished,
relevant context, key decisions, discoveries, modified files, and remaining tasks.
Include sufficient detail and references to enable future context recovery,
recall completed work, and resume execution without repeating previous efforts.
'@

Import-Module (Join-Path $PSScriptRoot '../../eccbin/lib-ecc-std.psm1') -Force
$userHome = Get-EccParentPath $MyInvocation.MyCommand.Definition
$repositoryRoot = Get-EccParentPath $userHome -Levels 2
$eccBin = Join-EccPath $repositoryRoot 'eccbin'

Import-Module (Join-Path $eccBin 'lib-telemetry-logging-vibelog.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-topics.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-skills.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-std.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-agent-model.psm1') -Force
Import-Module (Join-Path $repositoryRoot 'mcp/playwright/PlaywrightMcpEcc.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-std.psm1') -Force

$logPath = Join-Path $userHome 'vibe.log'
Initialize-VibeLog -LogPath $logPath -ScriptFolderPath $userHome

$launchDirectory = $env:ECC_LAUNCH_DIRECTORY
if (-not (Test-EccStringBlank $launchDirectory)) {
    # ECC_LAUNCH_DIRECTORY is bounded task-local context: search only recognized instruction files, including AGENTS.md.
    # Task-local instructions take precedence; do not infer work or grant broader access.
    Write-VibeLog "Launch context: $launchDirectory" INFO
}

$topicRecords = @(Get-EccUserTopics -RepositoryRoot $repositoryRoot -UserProfilePath $userHome)
$skillPathArguments = @{
    RepositoryRoot = $repositoryRoot
    UserProfilePath = $userHome
    Topics = $topicRecords
}
$skillPaths = @(Get-EccExistingSkillsDirectoryPaths @skillPathArguments)

$skillsDirsArguments = @{
    ExistingValue = $env:COPILOT_SKILLS_DIRS
    AdditionalDirs = $skillPaths
}
# COPILOT_SKILLS_DIRS is a comma-separated list of ECC skill roots in priority order.
Publish-EccSkillsToCopilot @skillsDirsArguments

$addonPath = Join-Path $eccBin 'ecc-addon-vibe.ps1'
$stopVibe = $null
# When ECC uses a terminal the user already has open, keep its current look and leave off the animated border.
if ($IsWindows -and
    (Test-EccFilePath $addonPath) -and
    $env:ECC_LAUNCHED_IN_CURRENT_TERMINAL -ine '1') {
    . $addonPath
    Start-Vibe
    $stopVibe = ${function:Stop-Vibe}
}
elseif ($IsWindows -and $env:ECC_LAUNCHED_IN_CURRENT_TERMINAL -ieq '1') {
    Write-VibeLog 'ECC launched in the current terminal; terminal-border animation will not start.' INFO
}

try {
    $agentCommand = Find-EccCommand -Name 'copilot'
    if ($null -eq $agentCommand) {
        Write-VibeLog "Agent command 'copilot' was not found." ERROR
        throw "Agent command 'copilot' was not found. Install the Copilot CLI."
    }

    $playwrightArguments = @{
        UserProfilePath = $userHome
        RepositoryRoot = $repositoryRoot
        Provider = 'copilot'
        OwnerProcessId = $PID
    }
    $playwrightLaunch = Initialize-PlaywrightMcpEccLaunch @playwrightArguments
    if (-not $playwrightLaunch.enabled -and
        -not $playwrightLaunch.configuration.supported) {
        Write-VibeLog "Playwright MCP was not enabled: $($playwrightLaunch.configuration.diagnostic)" WARNING
        Write-Warning $playwrightLaunch.configuration.diagnostic
    }

    $modelPlan = Get-EccAgentModelLaunchPlan -Provider Copilot -Preference $PreferredAgentModel
    if ($modelPlan.IsConfigured) {
        $modelMessage = "Setting launch model for Copilot session to '$($modelPlan.ModelName)'."
        Write-Host $modelMessage -ForegroundColor Green
        Write-VibeLog $modelMessage INFO

        if ($modelPlan.NeedsReview) {
            Write-Warning $modelPlan.WarningMessage
            Write-VibeLog $modelPlan.WarningMessage WARN
        }
    }

    # Resume mode (-Resume):
    # - Passes --resume (without a session ID) to open Copilot CLI's interactive session picker.
    # - Omits --interactive and $initialPrompt so the resumed session does not receive new-session startup instructions.
    $agentArguments = @()
    $agentArguments += '--yolo'                       # Bypass command approvals and sandboxing.
    $agentArguments += @($modelPlan.Arguments)        # Optional pinned model flags from $PreferredAgentModel.
    $agentArguments += @($playwrightLaunch.arguments) # Optional Playwright MCP server flags when enabled.
    if ($Resume) {
        $agentArguments += '--resume'                 # Open the interactive session picker to resume a prior session.
    }
    else {
        $agentArguments += '--interactive'            # Start an interactive session with the initial prompt below.
        $agentArguments += $initialPrompt             # Startup instructions sent at the start of a new session.
    }

    Write-VibeLog "Launching '$($agentCommand.Source)' with $($agentArguments.Count) argument(s)." INFO
    & $agentCommand @agentArguments
    $exitCode = $LASTEXITCODE
    Write-VibeLog "Agent process exited with code $exitCode." $(if ($exitCode -eq 0) { 'INFO' } else { 'ERROR' })
    exit $exitCode
}
finally {
    if ($null -ne $stopVibe) {
        & $stopVibe
    }
}
