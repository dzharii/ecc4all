#!/usr/bin/env pwsh
#requires -Version 7.0
# Run offline against disposable package, browser, and profile fixtures.
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../../../eccbin/lib-ecc-std.psm1') -Force
$module = Import-Module (Join-EccPath (Get-EccParentPath $PSScriptRoot) 'PlaywrightMcpLauncher.psm1') -Force -PassThru
Import-Module (Join-Path $PSScriptRoot '../../../eccbin/lib-ecc-std.psm1') -Force
$sandbox = New-EccTemporaryDirectory -Prefix 'ecc-mcp-tests-'

function Assert-Refused($Name, [scriptblock]$Action, $Message) {
    try { & $Action | Out-Null }
    catch {
        if ($_.Exception.Message -notlike $Message) { throw }
        Write-Host "PASS $Name"
        return
    }
    throw "Expected refusal: $Name"
}

function Assert-True($Name, [bool]$Condition) {
    if (-not $Condition) { throw "Assertion failed: $Name" }
    Write-Host "PASS $Name"
}

$oldPath = $env:PATH
$oldRoot = $env:ECC_SENSITIVE_STORAGE_ROOT
$oldRegistry = $env:npm_config_registry
try {
    $edgeProfile = Get-PlaywrightMcpRealEdgeProfileRoot
    $safeProfile = Join-EccPath $sandbox 'dedicated profile'
    $env:ECC_SENSITIVE_STORAGE_ROOT = Join-EccPath $sandbox 'private'
    $fileSystemRoot = Get-EccPathRoot $sandbox
    Assert-Refused 'live browser profile' { Assert-PlaywrightMcpProfileSafe $edgeProfile } 'PROFILE SAFETY:*'
    Assert-Refused 'browser profile child' { Assert-PlaywrightMcpProfileSafe (Join-Path $edgeProfile 'Default') } 'PROFILE SAFETY:*'
    Assert-Refused 'filesystem root' { Assert-PlaywrightMcpProfileSafe $fileSystemRoot } 'PROFILE SAFETY:*'
    Assert-Refused 'home root' { Assert-PlaywrightMcpProfileSafe $HOME } 'PROFILE SAFETY:*'
    Assert-Refused 'blank path' { Assert-PlaywrightMcpProfileSafe '   ' } 'PROFILE SAFETY:*'
    Assert-Refused 'sensitive storage' { Assert-PlaywrightMcpProfileSafe (Join-Path $env:ECC_SENSITIVE_STORAGE_ROOT 'profile') } 'PROFILE SAFETY:*'
    Assert-True 'dedicated profile accepted' ((Assert-PlaywrightMcpProfileSafe $safeProfile) -eq $safeProfile)

    if ($IsLinux) {
        $linked = Join-Path $sandbox 'linked-home'
        New-Item -Path $linked -ItemType SymbolicLink -Target $HOME | Out-Null
        Assert-Refused 'link ancestor' { Assert-PlaywrightMcpProfileSafe (Join-Path $linked 'profile') } 'PROFILE SAFETY:*'
    }

    $env:PATH = $sandbox
    try {
        Assert-Refused 'missing Node' { Test-PlaywrightMcpNode } 'Node.js was not found*'
        Assert-Refused 'unsupported JS runtime' { Resolve-PlaywrightMcpJsRuntime -Preference 'deno' } 'Unsupported JavaScript runtime preference*'
    }
    finally { $env:PATH = $oldPath }
    if (Get-Command npm -ErrorAction SilentlyContinue) {
        $env:npm_config_registry = 'https://registry.npmjs.org/'
        $feed = Test-PlaywrightMcpNpmFeed
        Assert-True 'public registry is reported' ($feed.Configured -and $feed.Registry -eq $env:npm_config_registry)
    }

    $pkgDir = Join-EccPath $sandbox 'node_modules' '@playwright' 'mcp'
    New-EccDirectory $pkgDir
    $manifest = @{
        name = '@playwright/mcp'
        author = 'Microsoft Corporation'
        version = Get-PlaywrightMcpDefaultVersion
        repository = @{ url = 'git+https://github.com/microsoft/playwright-mcp.git' }
    }
    $manifestPath = Join-EccPath $pkgDir 'package.json'
    Write-EccTextFile -Path (Join-EccPath $pkgDir 'cli.js') -Content '// fixture'
    $manifest.author = 'Totally Not Microsoft Corporation'
    Write-EccJsonFile -Path $manifestPath -Value $manifest
    Assert-Refused 'wrong publisher' { Assert-PlaywrightMcpInstalledIsMicrosoft -InstallDir $sandbox } 'SOURCE VALIDATION FAILED*'
    $manifest.author = 'Microsoft Corporation'
    $manifest.repository.url = 'https://example.test/github.com/microsoft/playwright-mcp'
    Write-EccJsonFile -Path $manifestPath -Value $manifest
    Assert-Refused 'wrong repository' { Assert-PlaywrightMcpInstalledIsMicrosoft -InstallDir $sandbox } 'SOURCE VALIDATION FAILED*'
    $manifest.repository.url = 'git+https://github.com/microsoft/playwright-mcp.git'
    Write-EccJsonFile -Path $manifestPath -Value $manifest
    Assert-True 'expected package metadata' (Assert-PlaywrightMcpInstalledIsMicrosoft -InstallDir $sandbox).IsOfficialMicrosoft

    $fakeEdge = Join-Path $sandbox 'msedge.exe'
    & $module {
        param($install, $edge)
        $script:PlaywrightMcpInstallDir = $install
        $script:PlaywrightMcpOutputDir = Join-Path $install 'output with spaces'
        $script:EdgeDefaultPaths = @($edge)
    } $sandbox $fakeEdge
    Assert-Refused 'missing Edge' { Install-PlaywrightMcpEdge } 'Microsoft Edge*was not found*'
    Set-Content -LiteralPath $fakeEdge -Value 'fixture'
    Assert-True 'installed Edge is reused' ((Install-PlaywrightMcpEdge -InstallIfMissing).Path -eq $fakeEdge)

    $hasJsRuntime = $false
    try {
        [void](Resolve-PlaywrightMcpJsRuntime)
        $hasJsRuntime = $true
    }
    catch {
        $hasJsRuntime = $false
    }
    if ($hasJsRuntime) {
        $settingsPath = Join-EccPath $sandbox 'launcher.json'
        [void](Get-PlaywrightMcpArg -ExecutablePath $fakeEdge)
        $settings = Read-EccJsonFile $settingsPath
        Assert-True 'default isolated profile' ($settings.Arguments -contains '--isolated')
        Assert-True 'default browser is headed' ($settings.Arguments -notcontains '--headless')
        Assert-True 'output path with spaces is one argument' ($settings.Arguments -contains "--output-dir=$($settings.OutputDir)")
        [void](Get-PlaywrightMcpArg -ExecutablePath $fakeEdge -UsePersistentManagedProfile)
        $settings = Read-EccJsonFile $settingsPath
        Assert-True 'managed profile is opt-in' ($settings.Arguments -notcontains '--isolated')
        Assert-Refused 'conflicting profile flags' {
            Get-PlaywrightMcpArg -ExecutablePath $fakeEdge -Isolated -UsePersistentManagedProfile
        } 'Choose only one browser profile mode*'
    }
}
finally {
    $env:PATH = $oldPath
    $env:ECC_SENSITIVE_STORAGE_ROOT = $oldRoot
    $env:npm_config_registry = $oldRegistry
    Remove-EccPathIfExists $sandbox -Recurse
}
