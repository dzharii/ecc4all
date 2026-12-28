#!/usr/bin/env pwsh
#requires -Version 7.0

param(
    # Open Antigravity CLI's interactive Agent View ('agentview') instead of starting a new session.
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
Import-Module (Join-Path $eccBin 'lib-ecc-codex-skills.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-skills.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-agent-model.psm1') -Force
Import-Module (Join-Path $eccBin 'lib-ecc-std.psm1') -Force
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

# Antigravity requires a skills.json manifest for canonical roots outside its discovery projection.
$publishArguments = @{
    SkillPaths = $skillPaths
    AntigravityManifestPath = (Join-EccPath $userHome '.agents' 'skills.json')
}
Publish-EccSkillsToAntigravity @publishArguments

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
    $agentCommand = Find-EccCommand -Name 'agy'
    if ($null -eq $agentCommand) {
        $message = "Agent command 'agy' was not found. Install the Antigravity CLI using https://antigravity.google/download/#antigravity-cli"
        Write-VibeLog $message ERROR
        throw $message
    }

    # Antigravity has no per-launch MCP CLI flag and we avoid polluting global ~/.gemini/config/mcp_config.json.
    # Initialize-PlaywrightMcpEccLaunch publishes (or removes, when disabled) a workspace-scoped plugin under
    # $userHome/.agents/plugins/ecc-playwright/ with all ECC_MCP_PLAYWRIGHT_* settings embedded in each server's env.
    $playwrightArguments = @{
        UserProfilePath = $userHome
        RepositoryRoot = $repositoryRoot
        Provider = 'antigravity'
        OwnerProcessId = $PID
    }
    $playwrightLaunch = Initialize-PlaywrightMcpEccLaunch @playwrightArguments
    if (-not $playwrightLaunch.enabled -and
        -not $playwrightLaunch.configuration.supported) {
        Write-VibeLog "Playwright MCP was not enabled: $($playwrightLaunch.configuration.diagnostic)" WARNING
        Write-Warning $playwrightLaunch.configuration.diagnostic
    }

    $modelPlan = Get-EccAgentModelLaunchPlan -Provider Antigravity -Preference $PreferredAgentModel
    if ($modelPlan.IsConfigured) {
        $modelMessage = "Setting launch model for Antigravity session to '$($modelPlan.ModelName)'."
        Write-Host $modelMessage -ForegroundColor Green
        Write-VibeLog $modelMessage INFO

        if ($modelPlan.NeedsReview) {
            Write-Warning $modelPlan.WarningMessage
            Write-VibeLog $modelPlan.WarningMessage WARN
        }
    }

    # Resume mode (-Resume):
    # - Invokes the 'agentview' subcommand to open Antigravity CLI's interactive conversation picker
    #   (unlike --resume/-r, which requires a specific conversation ID).
    # - Omits --prompt-interactive and $initialPrompt so no new-session startup prompt is sent.
    $agentArguments = @()
    $agentArguments += '--dangerously-skip-permissions' # Auto-approve tool permission requests without prompting.
    $agentArguments += @($modelPlan.Arguments)          # Optional pinned model flags from $PreferredAgentModel.
    if ($Resume) {
        $agentArguments += 'agentview'                  # Open the interactive Agent View conversation picker.
    }
    else {
        $agentArguments += '--prompt-interactive'       # Start an interactive session with the initial prompt below.
        $agentArguments += $initialPrompt               # Startup instructions sent at the start of a new session.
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
