#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
Lists ECC commands by user, joined topic, and shared priority.

.DESCRIPTION
Discovers command entry points in the current user's eccbin folder, every
joined topic's eccbin folder, and the shared repository eccbin folder.
PowerShell and CMD entry points with the same name are shown as one logical
command.

An optional name filter accepts PowerShell wildcard syntax. Without wildcard
characters, words are matched fuzzily against command-name segments, so
`tenant check` matches `ecc-util-tenant-check`.

The report uses PowerShell foreground colors through Write-Host. It does not
emit ANSI escape sequences.

.PARAMETER Name
Optional command-name wildcard or fuzzy words. Multiple unquoted words are
joined into one fuzzy search.

.EXAMPLE
ecc-bin-ls

.EXAMPLE
ecc-bin-ls '*tenant*'

.EXAMPLE
ecc-bin-ls tenant check
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments)]
    [Alias('Filter')]
    [string[]] $Name
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path $PSScriptRoot 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'lib-ecc-topics.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'lib-ecc-command-catalog.psm1') -Force
Import-Module -Name (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $PSScriptRoot

$userAlias = Get-EccCurrentUserAlias
$userProfilePath = Get-EccUserProfilePath -RepositoryRoot $repositoryRoot -UserAlias $userAlias
$userBinPath = Join-EccPath $userProfilePath 'eccbin'
$sharedBinPath = Join-EccPath $repositoryRoot 'eccbin'
$nameFilter = if ($null -eq $Name) { '' } else { ($Name -join ' ').Trim() }

$topics = if (Test-EccDirectoryPath $userProfilePath) {
    @(Get-EccUserTopics -RepositoryRoot $repositoryRoot -UserProfilePath $userProfilePath)
}
else {
    @()
}

$sources = [System.Collections.Generic.List[object]]::new()
$sources.Add([pscustomobject]@{
    Id       = 'user'
    Kind     = 'User'
    Label    = "User ($userAlias)"
    Path     = $userBinPath
    Priority = 1
    Order    = 0
})

$topicOrder = 0
foreach ($topic in $topics) {
    $sources.Add([pscustomobject]@{
        Id       = "topic:$($topic.TopicName)"
        Kind     = 'Topic'
        Label    = "Topic ($($topic.TopicName))"
        Path     = Join-EccPath $topic.TopicPath 'eccbin'
        Priority = 2
        Order    = $topicOrder
    })
    $topicOrder++
}

$sources.Add([pscustomobject]@{
    Id       = 'ecc'
    Kind     = 'ECC'
    Label    = 'Shared ECC'
    Path     = $sharedBinPath
    Priority = 3
    Order    = 0
})

$entries = @(Get-EccCommandCatalog -Source $sources -NameFilter $nameFilter)

function Write-EccBinSourcePath {
    param(
        [Parameter(Mandatory)]
        [object] $Source,

        [Parameter(Mandatory)]
        [string] $Indent
    )

    $onPath = Test-EccCommandDirectoryOnPath -Path $Source.Path
    $statusText = if ($onPath) { 'on PATH' } else { 'not on PATH' }
    $statusColor = if ($onPath) { 'Green' } else { 'DarkYellow' }

    Write-Host "$Indent$($Source.Path) [$statusText]" -ForegroundColor $statusColor
}

function Write-EccBinCommands {
    param(
        [Parameter(Mandatory)]
        [object] $Source,

        [Parameter(Mandatory)]
        [string] $Indent
    )

    $sourceEntries = @($entries | Where-Object { $_.SourceId -eq $Source.Id })
    foreach ($entry in $sourceEntries) {
        Write-Host "$Indent$($entry.Name)" -ForegroundColor Yellow

        $synopsis = if (Test-EccStringBlank $entry.Synopsis) {
            'No synopsis is available.'
        }
        else {
            $entry.Synopsis
        }
        Write-Host "$Indent  $synopsis" -ForegroundColor Gray

        if ($entry.Entrypoints.Count -gt 1) {
            Write-Host "$Indent  Entrypoints: $($entry.Entrypoints -join ', ')" -ForegroundColor DarkGray
        }

        if (-not (Test-EccStringBlank $entry.HigherPrioritySource)) {
            Write-Host "$Indent  Lower-priority duplicate of $($entry.HigherPrioritySource)." -ForegroundColor DarkYellow
        }
    }
}

function Test-EccBinSourceHasCommands {
    param(
        [Parameter(Mandatory)]
        [object] $Source
    )

    return @($entries | Where-Object { $_.SourceId -eq $Source.Id }).Count -gt 0
}

Write-Host ''
Write-Host 'ECC command catalog' -ForegroundColor Cyan
Write-Host 'Priority: user commands > joined topic commands > shared ECC commands' -ForegroundColor DarkGray
Write-Host 'Topic bins are cataloged even when the current process has not added them to PATH.' -ForegroundColor DarkGray
if (-not (Test-EccStringBlank $nameFilter)) {
    Write-Host "Name filter: $nameFilter" -ForegroundColor White
}

$userSource = $sources | Where-Object { $_.Kind -eq 'User' } | Select-Object -First 1
$topicSources = @(
    $sources |
        Where-Object { $_.Kind -eq 'Topic' } |
        Where-Object { Test-EccBinSourceHasCommands -Source $_ }
)
$eccSource = $sources | Where-Object { $_.Kind -eq 'ECC' } | Select-Object -First 1

if (Test-EccBinSourceHasCommands -Source $userSource) {
    Write-Host ''
    Write-Host '1. User commands' -ForegroundColor Green
    Write-EccBinSourcePath -Source $userSource -Indent '  '
    Write-EccBinCommands -Source $userSource -Indent '  '
}

if ($topicSources.Count -gt 0) {
    Write-Host ''
    Write-Host '2. Topic commands' -ForegroundColor Magenta
    foreach ($topicSource in $topicSources) {
        Write-Host "  $($topicSource.Label)" -ForegroundColor Magenta
        Write-EccBinSourcePath -Source $topicSource -Indent '    '
        Write-EccBinCommands -Source $topicSource -Indent '    '
    }
}

if (Test-EccBinSourceHasCommands -Source $eccSource) {
    Write-Host ''
    Write-Host '3. Shared ECC commands' -ForegroundColor Cyan
    Write-EccBinSourcePath -Source $eccSource -Indent '  '
    Write-EccBinCommands -Source $eccSource -Indent '  '
}

$uniqueCommandCount = if ($entries.Count -eq 0) {
    0
}
else {
    @($entries | ForEach-Object { $_.Name } | Sort-Object -Unique).Count
}
Write-Host ''
if ($entries.Count -eq 0) {
    Write-Host 'No ECC commands matched.' -ForegroundColor DarkYellow
}
else {
    Write-Host ("Matched {0} unique command name(s) across {1} source entr{2}." -f
        $uniqueCommandCount,
        $entries.Count,
        $(if ($entries.Count -eq 1) { 'y' } else { 'ies' })
    ) -ForegroundColor Cyan
}
Write-Host ''
