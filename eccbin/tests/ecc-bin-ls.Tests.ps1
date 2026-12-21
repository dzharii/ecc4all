#requires -Version 7.0

$global:EccBinLsTestBinRoot = Split-Path $PSScriptRoot -Parent
$modulePath = Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-command-catalog.psm1'
Import-Module -Name $modulePath -Force
Import-Module (Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-std.psm1') -Force -Global

function global:New-EccBinLsTestCommand {
    param(
        [Parameter(Mandatory)]
        [string] $Directory,

        [Parameter(Mandatory)]
        [string] $Name,

        [string] $Synopsis = 'Test command.',

        [switch] $CmdShim
    )

    New-EccDirectory $Directory
    $scriptPath = Join-Path $Directory "$Name.ps1"
    @"
<#
.SYNOPSIS
$Synopsis
#>
param()
"@ | Set-Content -LiteralPath $scriptPath -Encoding utf8

    if ($CmdShim) {
        '@echo off' | Set-Content -LiteralPath (Join-Path $Directory "$Name.cmd") -Encoding ascii
    }
}

Describe 'ECC command catalog' {
    It 'deduplicates script and CMD entry points within one source' {
        $userBin = Join-Path $TestDrive 'user-bin'
        New-EccBinLsTestCommand -Directory $userBin -Name 'ecc-demo-tool' -Synopsis 'Runs the demo.' -CmdShim

        $sources = @(
            [pscustomobject]@{
                Id = 'user'
                Kind = 'User'
                Label = 'User'
                Path = $userBin
                Priority = 1
                Order = 0
            }
        )

        $result = @(Get-EccCommandCatalog -Source $sources -RawPath $userBin)

        $result.Count | Should -Be 1
        $result[0].Name | Should -Be 'ecc-demo-tool'
        $result[0].Synopsis | Should -Be 'Runs the demo.'
        $result[0].Entrypoints | Should -Be @('ecc-demo-tool.ps1', 'ecc-demo-tool.cmd')
        $result[0].OnPath | Should -Be $true
    }

    It 'orders user, topic, and shared sources and identifies lower-priority duplicates' {
        $userBin = Join-Path $TestDrive 'user'
        $topicBin = Join-Path $TestDrive 'topic'
        $sharedBin = Join-Path $TestDrive 'shared'

        New-EccBinLsTestCommand -Directory $userBin -Name 'ecc-same-command'
        New-EccBinLsTestCommand -Directory $topicBin -Name 'ecc-same-command'
        New-EccBinLsTestCommand -Directory $sharedBin -Name 'ecc-same-command'

        $sources = @(
            [pscustomobject]@{ Id = 'user'; Kind = 'User'; Label = 'User'; Path = $userBin; Priority = 1; Order = 0 }
            [pscustomobject]@{ Id = 'topic'; Kind = 'Topic'; Label = 'Topic'; Path = $topicBin; Priority = 2; Order = 0 }
            [pscustomobject]@{ Id = 'ecc'; Kind = 'ECC'; Label = 'Shared ECC'; Path = $sharedBin; Priority = 3; Order = 0 }
        )

        $result = @(Get-EccCommandCatalog -Source $sources -RawPath '')

        $result.SourceKind | Should -Be @('User', 'Topic', 'ECC')
        $result[0].HigherPrioritySource | Should -BeNullOrEmpty
        $result[1].HigherPrioritySource | Should -Be 'User'
        $result[2].HigherPrioritySource | Should -Be 'User'
    }

    It 'supports wildcard and fuzzy command-name searches' {
        Test-EccCommandNameMatch -Name 'ecc-util-tenant-check' -Filter '*tenant*' |
            Should -Be $true
        Test-EccCommandNameMatch -Name 'ecc-util-tenant-check' -Filter 'tenant check' |
            Should -Be $true
        Test-EccCommandNameMatch -Name 'ecc-util-git-check-repository-status' -Filter 'git status' |
            Should -Be $true
        Test-EccCommandNameMatch -Name 'ecc-util-tenant-check' -Filter 'mail send' |
            Should -Be $false
    }

    It 'normalizes trailing separators and applies filesystem case rules' {
        $commandBin = Join-Path $TestDrive 'CommandBin'
        New-EccDirectory $commandBin
        $rawPath = $commandBin + [IO.Path]::DirectorySeparatorChar
        Test-EccCommandDirectoryOnPath -Path $commandBin -RawPath $rawPath | Should -BeTrue
        Test-EccCommandDirectoryOnPath -Path $commandBin -RawPath $rawPath.ToUpperInvariant() |
            Should -Be $IsWindows
    }
}

Describe 'ecc-bin-ls command' {
    It 'renders prioritized colored sections without ANSI sequences' {
        $fakeRoot = Join-Path $TestDrive 'repo'
        $fakeBin = Join-Path $fakeRoot 'eccbin'
        $fakeUser = Join-Path $fakeRoot 'user\test-user'
        $fakeUserBin = Join-Path $fakeUser 'eccbin'
        $fakeTopic = Join-Path $fakeRoot 'topic\sample-topic'
        $fakeTopicBin = Join-Path $fakeTopic 'eccbin'

        New-EccDirectory $fakeBin
        New-EccDirectory $fakeUserBin
        New-EccDirectory $fakeTopicBin
        Copy-Item -LiteralPath (Join-Path $global:EccBinLsTestBinRoot 'ecc-bin-ls.ps1') -Destination $fakeBin
        Copy-Item -LiteralPath (Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-std.psm1') -Destination $fakeBin
        Copy-Item -LiteralPath (Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-command-catalog.psm1') -Destination $fakeBin
        Copy-Item -LiteralPath (Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-users.psm1') -Destination $fakeBin
        Copy-Item -LiteralPath (Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-topics.psm1') -Destination $fakeBin
        Copy-Item -LiteralPath (Join-Path $global:EccBinLsTestBinRoot 'lib-ecc-skills.psm1') -Destination $fakeBin

        New-EccBinLsTestCommand -Directory $fakeUserBin -Name 'ecc-user-tenant-check' -Synopsis 'User tenant helper.'
        New-EccBinLsTestCommand -Directory $fakeTopicBin -Name 'ecc-topic-tenant-check' -Synopsis 'Topic tenant helper.'
        New-EccBinLsTestCommand -Directory $fakeBin -Name 'ecc-shared-tenant-check' -Synopsis 'Shared tenant helper.'

        [pscustomobject]@{
            TopicName = 'sample-topic'
            JoinDate = '2026-10-19'
        } | Export-Csv -LiteralPath (Join-Path $fakeUser 'ecc-topics.csv') -NoTypeInformation

        $originalAlias = $env:ECC_USER_ALIAS
        $originalPath = $env:PATH
        try {
            $env:ECC_USER_ALIAS = 'test-user'
            $env:PATH = @($fakeUserBin, $fakeBin) -join [IO.Path]::PathSeparator

            $output = & (Join-Path $fakeBin 'ecc-bin-ls.ps1') tenant check 6>&1 | Out-String
        }
        finally {
            $env:ECC_USER_ALIAS = $originalAlias
            $env:PATH = $originalPath
        }

        $output | Should -Match '1\. User commands'
        $output | Should -Match '2\. Topic commands'
        $output | Should -Match '3\. Shared ECC commands'
        $output | Should -Match 'ecc-user-tenant-check'
        $output | Should -Match 'ecc-topic-tenant-check'
        $output | Should -Match 'ecc-shared-tenant-check'
        $output | Should -Match (ConvertTo-EccRegexLiteral "$fakeUserBin [on PATH]")
        $output.IndexOf('1. User commands') | Should -BeLessThan $output.IndexOf('2. Topic commands')
        $output.IndexOf('2. Topic commands') | Should -BeLessThan $output.IndexOf('3. Shared ECC commands')
        $output | Should -Not -Match (ConvertTo-EccRegexLiteral ([string] [char] 27))

        $scriptContent = Read-EccTextFile (Join-Path $global:EccBinLsTestBinRoot 'ecc-bin-ls.ps1')
        $scriptContent | Should -Match 'Write-Host'
        $scriptContent | Should -Match '-ForegroundColor'

        $help = Get-Help (Join-Path $global:EccBinLsTestBinRoot 'ecc-bin-ls.ps1')
        $help.Synopsis | Should -Be 'Lists ECC commands by user, joined topic, and shared priority.'

        $sharedOnlyOutput = & (Join-Path $fakeBin 'ecc-bin-ls.ps1') '*shared*' 6>&1 | Out-String
        $sharedOnlyOutput | Should -Not -Match '1\. User commands'
        $sharedOnlyOutput | Should -Not -Match '2\. Topic commands'
        $sharedOnlyOutput | Should -Match '3\. Shared ECC commands'
        $sharedOnlyOutput | Should -Match 'ecc-shared-tenant-check'

        $emptyOutput = & (Join-Path $fakeBin 'ecc-bin-ls.ps1') '*no-match*' 6>&1 | Out-String
        $emptyOutput | Should -Not -Match '1\. User commands'
        $emptyOutput | Should -Not -Match '2\. Topic commands'
        $emptyOutput | Should -Not -Match '3\. Shared ECC commands'
        $emptyOutput | Should -Match 'No ECC commands matched\.'
    }
}

AfterAll {
    Remove-Item -Path Function:\New-EccBinLsTestCommand -ErrorAction SilentlyContinue
    Remove-Variable -Name EccBinLsTestBinRoot -Scope Global -ErrorAction SilentlyContinue
}
