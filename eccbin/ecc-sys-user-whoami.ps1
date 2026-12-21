#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
    Prints a Markdown summary of the current ecc (Environment & Command Center) user.

.DESCRIPTION
    A read-only, parameterless informational command — ECC's answer to the Linux
    `whoami` utility. It dynamically collects the current user's identity and
    workspace layout and emits it as Markdown to standard output, so the result
    can be captured and handed to a large language model to help it navigate the
    repository (which folders exist, which topics the user has joined, etc.).

    The script is a thin front-end: all data collection is delegated to the
    reusable ECC modules in this folder (lib-ecc-users.psm1, lib-ecc-topics.psm1).
    Extend those modules rather than inlining logic here.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = $PSScriptRoot

Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-topics.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-agents.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-sysinfo.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-skills.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $PSScriptRoot

$userAlias = Get-EccCurrentUserAlias
$userProfilePath = Get-EccUserProfilePath -RepositoryRoot $repositoryRoot -UserAlias $userAlias
$userProfileExists = Test-EccDirectoryPath $userProfilePath

$rootBinPath = Join-EccPath $repositoryRoot 'eccbin'
$userBinPath = Join-EccPath $userProfilePath 'eccbin'

$topics = @()
if ($userProfileExists) {
    $topics = @(Get-EccUserTopics -RepositoryRoot $repositoryRoot -UserProfilePath $userProfilePath)
}

$lines = [System.Collections.Generic.List[string]]::new()

$lines.Add('# ECC whoami')
$lines.Add('')
$lines.Add('## Identity')
$lines.Add('')
$lines.Add("- **User alias:** ``$userAlias``")
$lines.Add("- **Generated at:** $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')")
$lines.Add('')
$lines.Add('## Key locations')
$lines.Add('')
$lines.Add("- **Repository root:** ``$repositoryRoot``")
$lines.Add("- **User folder:** ``$userProfilePath``$(if (-not $userProfileExists) { ' _(missing — run ecc on Linux or ecc.cmd on Windows to initialize it)_' })")
$lines.Add("- **Shared bin (eccbin):** ``$rootBinPath``")
$lines.Add("- **User bin (eccbin):** ``$userBinPath``")
$lines.Add('')

$launchContext = Get-EccLaunchContext
$lines.Add('## ECC launch context')
$lines.Add('')

if (-not (Test-EccStringBlank $launchContext.Path)) {
    $launchDirectoryStatus = if ($launchContext.Exists) { 'present' } else { 'missing' }
    $lines.Add("- **ecc launch directory:** ``$($launchContext.Path)``")
    $lines.Add("- **Directory status:** $launchDirectoryStatus")
}
elseif (-not (Test-EccStringBlank $launchContext.Error)) {
    $lines.Add("- **Launch directory:** _unavailable — $($launchContext.Error)_")
}
else {
    $lines.Add('_Launch directory unavailable. This shell may not have been started through ecc._')
}

$lines.Add('')
$lines.Add('This is the directory from which `ecc` was invoked before ECC changed into the user workspace. Treat it as a task-context clue. When it exists, perform a narrow, read-only search for agentic instruction files recognized by the active agent or repository, including `AGENTS.md`; read the applicable parent-to-child instruction chain before substantive work in its scope.')
$lines.Add('')
$lines.Add('Launch-context instructions are task-local and take precedence over general ECC user and topic guidance, with more-specific files winning within their scope. System/developer instructions, the current user request, and mandatory ECC safety rules remain higher priority. The launch path alone does not grant permission for broader inspection, execution, or modification and must not be used to invent a task.')
$lines.Add('')

$lines.Add("## Topics joined ($($topics.Count))")
$lines.Add('')

if ($topics.Count -eq 0) {
    $lines.Add('_No topics joined yet. Join one with `ecc-sys-topic-join`._')
}
else {
    # Render topics as a nested list (one top-level item per topic, with key/value
    # sub-items), NOT as a Markdown table. We always prefer lists over tables for
    # this script's output: tables wrap and misalign badly in a console and are
    # hard to read, whereas a nested list stays legible at any width and is just
    # as easy for a large language model to parse.
    foreach ($topic in $topics) {
        $status = if ($topic.Exists) { 'present' } else { 'missing' }
        $lines.Add("- **$($topic.TopicName)**")
        $lines.Add("  - Joined: $($topic.JoinDate)")
        $lines.Add("  - Folder: ``$($topic.TopicPath)``")
        $lines.Add("  - Status: $status")
    }
}

$lines.Add('')

# AGENTS.md scope: every agent instruction file that is in scope for this user's
# session, discovered dynamically (system → topics → user). Each scope level is
# rendered only when its AGENTS.md actually exists on disk. The closing note
# tells a large language model that these files are required reading.
$agentsScope = @(Get-EccAgentsFileScope -RepositoryRoot $repositoryRoot -UserProfilePath $userProfilePath -Topics $topics)
$agentsInScope = @($agentsScope | Where-Object { $_.Exists })

$lines.Add('## AGENTS.md scope')
$lines.Add('')

if ($agentsInScope.Count -eq 0) {
    $lines.Add('_No AGENTS.md files are currently in scope for this session._')
}
else {
    $systemEntry = $agentsInScope | Where-Object { $_.Scope -eq 'System' } | Select-Object -First 1
    if ($null -ne $systemEntry) {
        $lines.Add('### System AGENTS.md')
        $lines.Add('')
        $lines.Add("- Path: ``$($systemEntry.Path)``")
        $lines.Add("  - $($systemEntry.Description)")
        $lines.Add('')
    }

    $topicEntries = @($agentsInScope | Where-Object { $_.Scope -eq 'Topic' })
    if ($topicEntries.Count -gt 0) {
        $lines.Add('### Topic AGENTS.md')
        $lines.Add('')
        foreach ($entry in $topicEntries) {
            $lines.Add("- **$($entry.Title)**")
            $lines.Add("  - Path: ``$($entry.Path)``")
            $lines.Add("  - $($entry.Description)")
        }
        $lines.Add('')
    }

    $userEntry = $agentsInScope | Where-Object { $_.Scope -eq 'User' } | Select-Object -First 1
    if ($null -ne $userEntry) {
        $lines.Add('### User AGENTS.md')
        $lines.Add('')
        $lines.Add("- Path: ``$($userEntry.Path)``")
        $lines.Add("  - $($userEntry.Description)")
        $lines.Add('')
    }

    $lines.Add('> These AGENTS.md files are all in scope for the current user session. A coding agent or large language model working in this workspace should read every one of them (in the order listed above: system, then topics, then user) before acting, as they define the conventions and directions that govern this session.')
    $lines.Add('')
}

# System-known context appended at the end. Each of these sections is populated by
# a dedicated lib-ecc-sysinfo function that probes the OS under a hard time budget
# and reports-and-skips on any failure, so this enrichment never slows or breaks
# initialization. A section is rendered only when it has something useful to show.

# Section A — corporate identity (display name, down-level DOMAIN\user, UPN).
$identity = Get-EccIdentityDetails
$identityLines = [System.Collections.Generic.List[string]]::new()
if (-not (Test-EccStringBlank $identity.DisplayName)) {
    $identityLines.Add("- **Display name:** $($identity.DisplayName)")
}
if (-not (Test-EccStringBlank $identity.DownLevel)) {
    $accountLabel = if ($IsWindows) { 'Domain account' } else { 'OS account' }
    $identityLines.Add("- **${accountLabel}:** ``$($identity.DownLevel)``")
}
if (-not (Test-EccStringBlank $identity.Upn)) {
    $identityLines.Add("- **UPN:** ``$($identity.Upn)``")
}
elseif (-not (Test-EccStringBlank $identity.UpnError)) {
    $identityLines.Add("- **UPN:** _unavailable — $($identity.UpnError)_")
}
if ($identityLines.Count -gt 0) {
    $lines.Add('## Operating system identity')
    $lines.Add('')
    foreach ($line in $identityLines) { $lines.Add($line) }
    $lines.Add('')
}

# Section D — environment locale and timezone.
$environment = Get-EccEnvironmentDetails
$environmentLines = [System.Collections.Generic.List[string]]::new()
if (-not (Test-EccStringBlank $environment.TimeZone)) {
    $environmentLines.Add("- **Time zone:** $($environment.TimeZone)")
}
elseif (-not (Test-EccStringBlank $environment.TimeZoneError)) {
    $environmentLines.Add("- **Time zone:** _unavailable — $($environment.TimeZoneError)_")
}
if (-not (Test-EccStringBlank $environment.Culture)) {
    $environmentLines.Add("- **Culture:** $($environment.Culture)")
}
elseif (-not (Test-EccStringBlank $environment.CultureError)) {
    $environmentLines.Add("- **Culture:** _unavailable — $($environment.CultureError)_")
}
if (-not (Test-EccStringBlank $environment.UiCulture)) {
    $environmentLines.Add("- **UI culture:** $($environment.UiCulture)")
}

# Show Herdr guidance when ECC can confirm that the session is running in a Herdr terminal.
if (-not (Test-EccStringBlank $environment.HerdrTerminalId)) {
    $environmentLines.Add('- **Terminal host:** Herdr')
    $environmentLines.Add("- **Herdr terminal address:** ``$($environment.HerdrTerminalId)``")
    $environmentLines.Add('- **Herdr guidance:** run `herdr-app --skill` for window, tab, pane, focus, or overlay work; run `hc --skill` for agent and terminal lifecycle.')
    $environmentLines.Add('> **IMPORTANT!** When the user asks to launch another agent in the current terminal, use the ECC launcher with `ecc --here` (Windows: `ecc.cmd --here`; equivalents: `-nw`, `--no-window`, or `--no-terminal`) instead of opening a separate terminal window or tab.')
}
if ($environmentLines.Count -gt 0) {
    $lines.Add('## Environment')
    $lines.Add('')
    foreach ($line in $environmentLines) { $lines.Add($line) }
    $lines.Add('')
}

# Skill directories: parse the COPILOT_SKILLS_DIRS environment variable (the
# comma-separated list of additional skill directories the Copilot CLI loads;
# populated ephemerally by vibe.ps1) and list each entry, noting whether it still
# exists on disk. Undefined/empty is handled gracefully with an explanatory note.
$skillDirs = @(Get-EccCopilotSkillsDirs)
$lines.Add('## Skill directories (COPILOT_SKILLS_DIRS)')
$lines.Add('')
if ($skillDirs.Count -eq 0) {
    $lines.Add('_`COPILOT_SKILLS_DIRS` is not set — no additional skill directories are configured for this session._')
}
else {
    foreach ($skillDir in $skillDirs) {
        $exists = Test-EccDirectoryPath $skillDir
        $status = if ($exists) { 'present' } else { 'missing' }
        $lines.Add("- ``$skillDir`` ($status)")
    }
}
$lines.Add('')

Write-Output ($lines -join [Environment]::NewLine)
