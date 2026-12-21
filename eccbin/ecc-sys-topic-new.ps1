#!/usr/bin/env pwsh
#requires -Version 7.0

param(
    [Parameter(Mandatory)]
    [string] $TopicName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = $PSScriptRoot
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-console.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-topics.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccParentPath $PSScriptRoot

try {
    Write-EccHeader -Title 'New Topic'

    $step = 1

    Write-EccStep -Number $step -Message 'Validating topic name.'
    $validationError = $null
    if (-not (Test-EccTopicNameValid -TopicName $TopicName -ValidationError ([ref] $validationError))) {
        Write-EccLine -Kind Error -Message $validationError
        throw "Topic name validation failed: $validationError"
    }
    Write-EccLine -Kind Success -Message "Topic name is valid: '$TopicName'"
    $step++

    Write-EccStep -Number $step -Message 'Checking whether topic already exists.'
    if (Test-EccTopicExists -RepositoryRoot $repositoryRoot -TopicName $TopicName) {
        Write-EccLine -Kind Error -Message "Topic '$TopicName' already exists."
        throw "Topic '$TopicName' already exists."
    }
    Write-EccLine -Kind Muted -Message "Topic '$TopicName' does not yet exist."
    $step++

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

    Write-EccStep -Number $step -Message "Creating topic folder and structure for '$TopicName'."
    New-EccTopicStructure -RepositoryRoot $repositoryRoot -TopicName $TopicName
    Write-EccLine -Kind Success -Message "Topic folder created: topic\$TopicName"
    $step++

    Write-EccStep -Number $step -Message "Joining '$userAlias' to topic '$TopicName'."
    $joined = Add-EccUserToTopic -UserProfilePath $userProfilePath -TopicName $TopicName
    if ($joined) {
        Write-EccLine -Kind Success -Message "'$userAlias' has been joined to topic '$TopicName'."
    }
    else {
        Write-EccLine -Kind Warning -Message "'$userAlias' was already a member of topic '$TopicName'."
    }

    Write-EccBlankLine
    Write-EccLine -Kind Success -Message "Topic '$TopicName' created. You are now a member."
}
catch {
    Write-EccBlankLine
    Write-EccLine -Kind Error -Message 'Topic creation failed.'
    Write-EccLine -Kind Error -Message $_.Exception.Message
    throw
}
