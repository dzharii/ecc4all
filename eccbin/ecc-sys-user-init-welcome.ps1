#!/usr/bin/env pwsh
#requires -Version 7.0

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $RepositoryRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$binRoot = Join-Path -Path $RepositoryRoot -ChildPath 'eccbin'
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-console.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-users.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-bootstrap-templates.psm1') -Force
Import-Module -Name (Join-Path -Path $binRoot -ChildPath 'lib-ecc-std.psm1') -Force
$repositoryRoot = Get-EccFullPath $RepositoryRoot
$binRoot = Get-EccFullPath $binRoot

$userAlias = Get-EccCurrentUserAlias
$userRootPath = Get-EccUserRootPath -RepositoryRoot $repositoryRoot
$userProfilePath = Get-EccUserProfilePath -RepositoryRoot $repositoryRoot -UserAlias $userAlias

# The committed template directory is the single runtime source for new-user
# starter files. It lives under user/ as shared infrastructure and is never a
# runtime dependency on any real user's workspace.
$templateRoot = Join-EccPath $userRootPath 'template-user-home'

$profileAlreadyExists = Test-EccDirectoryPath $userProfilePath
function Read-EccWorkspaceCreationConfirmation {
    param(
        [Parameter(Mandatory)]
        [string] $RelativeProfilePath
    )

    Write-EccBlankLine
    Write-EccLine -Kind Warning -Message 'Your personal ECC workspace has not been set up yet.'
    Write-EccBlankLine
    Write-EccLine -Kind Warning -Message 'ECC can create it for you at:'
    Write-Host ("  " + $RelativeProfilePath) -ForegroundColor Cyan
    Write-EccBlankLine
    Write-EccLine -Kind Warning -Message 'If you already have a workspace on another Git branch, you can skip this step and switch to that branch.'

    while ($true) {
        Write-EccBlankLine
        Write-Host 'Create your personal workspace now? [Y/n]: ' -ForegroundColor Cyan -NoNewline
        $answer = [Console]::ReadLine()
        Write-EccBlankLine

        if ([string]::IsNullOrWhiteSpace($answer) -or $answer.Trim() -in @('y', 'yes')) {
            return $true
        }
        if ($answer.Trim() -in @('n', 'no')) {
            return $false
        }

        Write-EccLine -Kind Warning -Message 'Enter Y or Yes to continue, or N or No to skip workspace creation.'
    }
}

Write-EccHeader -Title 'Environment & Command Center'

if ($profileAlreadyExists) {
    Write-EccLine -Kind Success -Message ("Glad to see you back, {0}." -f $userAlias)
}

$existing = Get-Item -LiteralPath $userProfilePath -Force -ErrorAction SilentlyContinue
if ($null -ne $existing -and
    (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw "The ecc profile path must be a real directory: $userProfilePath"
}

if (-not $profileAlreadyExists) {
    if (-not (Test-EccStringBlank $env:ECC_NO_INTERACTIVE)) {
        $confirmed = $true
    }
    else {
        $relativeProfilePath = [IO.Path]::GetRelativePath($repositoryRoot, $userProfilePath)
        $confirmed = Read-EccWorkspaceCreationConfirmation -RelativeProfilePath $relativeProfilePath
    }
    if (-not $confirmed) {
        Write-EccLine -Kind Warning -Message 'Workspace creation skipped. No files were changed.'
        return $false
    }

    $staging = Join-EccPath $userRootPath ('.ecc-init-' + [guid]::NewGuid().ToString('N'))
    try {
        New-EccDirectory $staging
        if ($IsLinux) {
            & chmod 700 -- $staging
            Assert-EccExitCode -ExitCode $LASTEXITCODE -Message "Could not restrict permissions on $staging."
        }
        $copiedFiles = @(Copy-EccUserHomeTemplate -TemplateRoot $templateRoot -DestinationRoot $staging)
        try {
            [IO.Directory]::Move($staging, $userProfilePath)
            Write-EccLine -Kind Success -Message "Created workspace with $($copiedFiles.Count) starter files: $userProfilePath"
        }
        catch [IO.IOException] {
            $winner = Get-Item -LiteralPath $userProfilePath -Force -ErrorAction SilentlyContinue
            if ($null -eq $winner -or -not $winner.PSIsContainer -or
                ($winner.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw }
        }
    }
    finally {
        Remove-EccPathIfExists $staging -Recurse
    }
}

Initialize-EccSessionPath -RepositoryRoot $repositoryRoot -UserProfilePath $userProfilePath
Write-EccLine -Kind Success -Message 'Session PATH now leads with user folder, user bin, repository root, and repository bin.'
Set-EccUserLocation -UserProfilePath $userProfilePath
Write-EccLine -Kind Success -Message ("Current location: {0}" -f (Get-Location).Path)
return $true
