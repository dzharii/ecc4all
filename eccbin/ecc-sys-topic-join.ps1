#!/usr/bin/env pwsh
#requires -Version 7.0

param(
    [string] $TopicName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = $PSScriptRoot
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-console.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-topics.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-select.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $PSScriptRoot

try {
    Write-EccHeader -Title 'Join Topic'

    $step = 1

    Write-EccStep -Number $step -Message 'Verifying current user home folder.'
    $userAlias = Get-EccCurrentUserAlias
    $userProfilePath = Get-EccUserProfilePath -RepositoryRoot $repositoryRoot -UserAlias $userAlias
    if (-not (Test-EccDirectoryPath $userProfilePath)) {
        Write-EccLine -Kind Error -Message "User home folder not found for '$userAlias': $userProfilePath"
        Write-EccLine -Kind Error -Message 'Run ecc on Linux or ecc.cmd on Windows to initialize your workspace first.'
        throw "User home folder does not exist: $userProfilePath"
    }
    Write-EccLine -Kind Success -Message "User home folder confirmed: $userProfilePath"
    $step++

    if (Test-EccStringBlank $TopicName) {
        Write-EccStep -Number $step -Message 'No topic name provided. Loading available topics.'
        $available = @(Get-EccAvailableTopics -RepositoryRoot $repositoryRoot)

        if ($available.Count -eq 0) {
            Write-EccLine -Kind Warning -Message 'No topics exist yet. Create one with ecc-sys-topic-new.'
            return
        }

        Write-EccLine -Kind Muted -Message ("Found $($available.Count) topic(s).")
        $step++

        Write-EccStep -Number $step -Message 'Waiting for topic selection.'
        $selectionArguments = @{
            Title = 'Join Topic'
            Prompt = 'Select a topic to join'
            Items = $available
        }
        $TopicName = Select-EccCliItem @selectionArguments

        if (Test-EccStringBlank $TopicName) {
            Write-EccLine -Kind Warning -Message 'Topic join was cancelled.'
            return
        }

        Write-EccLine -Kind Muted -Message "Selected: $TopicName"
        $step++
    }

    if (-not (Test-EccTopicNameValid -TopicName $TopicName)) {
        Write-EccLine -Kind Error -Message "Invalid topic name: '$TopicName'."
        throw "Invalid topic name: $TopicName"
    }

    Write-EccStep -Number $step -Message "Verifying topic '$TopicName' exists."
    if (-not (Test-EccTopicExists -RepositoryRoot $repositoryRoot -TopicName $TopicName)) {
        Write-EccLine -Kind Error -Message "Topic '$TopicName' does not exist."
        throw "Topic '$TopicName' does not exist."
    }
    $topicPath = Get-EccTopicPath -RepositoryRoot $repositoryRoot -TopicName $TopicName
    $TopicName = (Get-Item -LiteralPath $topicPath).Name
    Write-EccLine -Kind Success -Message "Topic '$TopicName' found."
    $step++

    Write-EccStep -Number $step -Message "Joining '$userAlias' to topic '$TopicName'."
    $joined = Add-EccUserToTopic -UserProfilePath $userProfilePath -TopicName $TopicName
    if ($joined) {
        Write-EccLine -Kind Success -Message "'$userAlias' has been joined to topic '$TopicName'."
        Write-EccBlankLine
        Write-EccLine -Kind Success -Message "You are now a member of topic '$TopicName'."
    }
    else {
        Write-EccLine -Kind Warning -Message "You are already a member of topic '$TopicName'. Nothing changed."
    }
}
catch {
    Write-EccBlankLine
    Write-EccLine -Kind Error -Message 'Topic join failed.'
    Write-EccLine -Kind Error -Message $_.Exception.Message
    throw
}
