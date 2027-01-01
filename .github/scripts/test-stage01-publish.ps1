#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Decides whether the stage01 website preview should be published from the current branch.
#>
param(
    [string] $BranchName = $env:STAGE01_BRANCH_NAME,
    [string] $DefaultBranch = $env:STAGE01_DEFAULT_BRANCH,
    [string] $EventName = $env:STAGE01_EVENT_NAME,
    [string] $BeforeSha = $env:STAGE01_BEFORE_SHA,
    [string] $AfterSha = $env:STAGE01_AFTER_SHA,
    [string] $WebsitePath = 'website',
    [string] $GitHubOutputPath = $env:GITHUB_OUTPUT
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($BranchName)) {
    $BranchName = $env:GITHUB_REF_NAME
}
if ([string]::IsNullOrWhiteSpace($DefaultBranch)) {
    $DefaultBranch = 'main'
}
if ([string]::IsNullOrWhiteSpace($EventName)) {
    $EventName = $env:GITHUB_EVENT_NAME
}
if ([string]::IsNullOrWhiteSpace($AfterSha)) {
    $AfterSha = if ([string]::IsNullOrWhiteSpace($env:GITHUB_SHA)) { 'HEAD' } else { $env:GITHUB_SHA }
}

function Write-PublishDecision {
    param(
        [bool] $ShouldPublish,
        [string] $Reason
    )

    $value = if ($ShouldPublish) { 'true' } else { 'false' }
    Write-Host "stage01 publish decision: $value ($Reason)"

    if (-not [string]::IsNullOrWhiteSpace($GitHubOutputPath)) {
        Add-Content -LiteralPath $GitHubOutputPath -Value "should_publish=$value"
        Add-Content -LiteralPath $GitHubOutputPath -Value "reason=$Reason"
    }
}

if ([string]::IsNullOrWhiteSpace($BranchName)) {
    Write-PublishDecision -ShouldPublish $false -Reason 'Branch name is empty.'
    return
}

if ($BranchName -eq $DefaultBranch) {
    Write-PublishDecision -ShouldPublish $false -Reason "Refusing to publish stage01 from default branch '$DefaultBranch'."
    return
}

if ($EventName -eq 'workflow_dispatch') {
    Write-PublishDecision -ShouldPublish $true -Reason "Manual workflow_dispatch on branch '$BranchName'."
    return
}

$zeroSha = '0000000000000000000000000000000000000000'
$useBeforeRange = $false

if (-not [string]::IsNullOrWhiteSpace($BeforeSha) -and $BeforeSha -ne $zeroSha) {
    & git cat-file -e "$BeforeSha^{commit}" 2>$null
    if ($LASTEXITCODE -eq 0) {
        $useBeforeRange = $true
    }
}

if ($useBeforeRange) {
    $diffOutput = & git diff --name-only $BeforeSha $AfterSha -- $WebsitePath
}
else {
    $baseRef = "origin/$DefaultBranch"
    $diffOutput = & git diff --name-only "$baseRef...$AfterSha" -- $WebsitePath
}

if ($LASTEXITCODE -ne 0) {
    throw "git diff failed while checking changes under '$WebsitePath'."
}

$changedFiles = @()
foreach ($line in $diffOutput) {
    if (-not [string]::IsNullOrWhiteSpace($line)) {
        $changedFiles += $line.Trim()
    }
}

if ($changedFiles.Count -gt 0) {
    Write-Host "Detected $($changedFiles.Count) changed file(s) under '$WebsitePath/':"
    foreach ($file in $changedFiles) {
        Write-Host "  - $file"
    }
    Write-PublishDecision -ShouldPublish $true -Reason "Detected $($changedFiles.Count) change(s) under '$WebsitePath/'."
    return
}

Write-PublishDecision -ShouldPublish $false -Reason "No changes detected under '$WebsitePath/'."
