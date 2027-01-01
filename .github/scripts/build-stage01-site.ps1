#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Assembles a combined GitHub Pages directory with main's website at the root
and the development branch's website in a hardcoded preview subfolder.
#>
param(
    [Parameter(Mandatory = $true)]
    [string] $MainWebsitePath,
    [string] $BranchWebsitePath = 'website',
    [string] $OutputPath = '_site',
    [string] $StageFolder = 'stage01'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $MainWebsitePath -PathType Container)) {
    throw "Main website directory not found: $MainWebsitePath"
}
if (-not (Test-Path -LiteralPath $BranchWebsitePath -PathType Container)) {
    throw "Branch website directory not found: $BranchWebsitePath"
}
if ([string]::IsNullOrWhiteSpace($StageFolder)) {
    throw 'StageFolder cannot be empty.'
}

if (Test-Path -LiteralPath $OutputPath) {
    Remove-Item -LiteralPath $OutputPath -Recurse -Force
}

New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null

$mainItems = Get-ChildItem -LiteralPath $MainWebsitePath -Force
foreach ($item in $mainItems) {
    if ($item.Name -ieq $StageFolder) {
        continue
    }
    Copy-Item -LiteralPath $item.FullName -Destination $OutputPath -Recurse -Force
}

$stagePath = Join-Path $OutputPath $StageFolder
New-Item -ItemType Directory -Path $stagePath -Force | Out-Null

$branchItems = Get-ChildItem -LiteralPath $BranchWebsitePath -Force
foreach ($item in $branchItems) {
    if ($item.Name -ieq 'CNAME') {
        continue
    }
    Copy-Item -LiteralPath $item.FullName -Destination $stagePath -Recurse -Force
}

$brandPattern = '(<a\b[^>]*\bclass="brand"[^>]*>.*?>)ECC(</a>)'
$brandReplacement = "`$1ECC ($StageFolder)`$2"
$updatedHtmlCount = 0

$stageHtmlFiles = Get-ChildItem -LiteralPath $stagePath -Filter '*.html' -File
foreach ($htmlFile in $stageHtmlFiles) {
    $original = Get-Content -LiteralPath $htmlFile.FullName -Raw
    $updated = $original -replace $brandPattern, $brandReplacement
    if ($updated -cne $original) {
        Set-Content -LiteralPath $htmlFile.FullName -Value $updated -NoNewline
        $updatedHtmlCount++
    }
}

Write-Host "Assembled site root from '$MainWebsitePath' into '$OutputPath'."
Write-Host "Assembled preview subfolder '$StageFolder' from '$BranchWebsitePath' into '$stagePath' (labeled $updatedHtmlCount HTML page(s) as 'ECC ($StageFolder)')."
