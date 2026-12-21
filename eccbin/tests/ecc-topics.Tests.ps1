#requires -Version 7.0

$global:EccTopicsTestBinRoot = Split-Path $PSScriptRoot -Parent

function global:New-EccTopicsTestRepository {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $bin = Join-Path $Path 'eccbin'
    $profile = Join-Path $Path 'user/alice'
    New-EccDirectory $bin
    New-EccDirectory $profile

    foreach ($file in @(
        'ecc-sys-topic-new.ps1'
        'ecc-sys-topic-join.ps1'
        'lib-ecc-console.psm1'
        'lib-ecc-topics.psm1'
        'lib-ecc-select.psm1'
        'lib-ecc-skills.psm1'
        'lib-ecc-std.psm1'
        'lib-ecc-users.psm1'
    )) {
        $copyArguments = @{
            LiteralPath = Join-Path $global:EccTopicsTestBinRoot $file
            Destination = $bin
        }
        Copy-Item @copyArguments
    }

    return @{
        Bin = $bin
        Profile = $profile
    }
}

Describe 'ECC topic management' {
    BeforeAll {
        Import-Module (Join-Path $global:EccTopicsTestBinRoot 'lib-ecc-topics.psm1') -Force
        Import-Module (Join-Path $global:EccTopicsTestBinRoot 'lib-ecc-std.psm1') -Force -Global
    }

    It 'validates cross-platform folder-name constraints' {
        Test-EccTopicNameValid -TopicName 'valid-topic' | Should -BeTrue
        Test-EccTopicNameValid -TopicName 'ab' | Should -BeFalse
        Test-EccTopicNameValid -TopicName 'a/b' | Should -BeFalse
        Test-EccTopicNameValid -TopicName 'trailing.' | Should -BeFalse
        Test-EccTopicNameValid -TopicName ('x' * 101) | Should -BeFalse
    }

    It 'resolves an existing topic directory case-insensitively' -Skip:(-not $IsLinux) {
        $root = Join-Path $TestDrive 'case-repository'
        New-EccDirectory (Join-Path $root 'topic/Research')

        Get-EccTopicPath -RepositoryRoot $root -TopicName 'research' |
            Should -Be (Join-Path $root 'topic/Research')
    }

    It 'creates the canonical topic structure and AGENTS content' {
        $root = Join-Path $TestDrive 'new-structure'

        New-EccTopicStructure -RepositoryRoot $root -TopicName 'research'

        $topicPath = Join-Path $root 'topic/research'
        foreach ($path in @(
            'AGENTS.md'
            'eccbin/.gitignore'
            'skills/.gitignore'
            'shadow-vibe/.gitignore'
            '.agents/skills/.gitignore'
            '.agents/skills/ecc-note.md'
            '.agents/skills/ecc-warning-do-not-create-skills-here.md'
        )) {
            Test-EccFilePath (Join-Path $topicPath $path) | Should -BeTrue
        }
        Get-Content -LiteralPath (Join-Path $topicPath 'AGENTS.md') -Raw |
            Should -Match '# research — Topic Workspace'
    }

    It 'adds a membership once and reads resolved records' {
        $root = Join-Path $TestDrive 'membership'
        $profile = Join-Path $root 'user/alice'
        New-EccDirectory $profile
        New-EccDirectory (Join-Path $root 'topic/research')

        Add-EccUserToTopic -UserProfilePath $profile -TopicName 'research' |
            Should -BeTrue
        Add-EccUserToTopic -UserProfilePath $profile -TopicName 'Research' |
            Should -BeFalse

        $records = @(Get-EccUserTopics -RepositoryRoot $root -UserProfilePath $profile)
        $records.Count | Should -Be 1
        $records[0].TopicName | Should -Be 'research'
        $records[0].TopicPath | Should -Be (Join-Path $root 'topic/research')
        $records[0].Exists | Should -BeTrue

        $csv = Import-Csv -LiteralPath (Join-Path $profile 'ecc-topics.csv')
        $csv.PSObject.Properties.Name | Should -Be @('TopicName', 'JoinDate')
        $csv.TopicName | Should -Be 'research'
    }

    It 'rejects malformed membership data before resolving a topic' {
        $root = Join-Path $TestDrive 'malformed-membership'
        $profile = Join-Path $root 'user/alice'
        New-EccDirectory $profile
        'WrongColumn','invalid' | Set-Content -LiteralPath (Join-Path $profile 'ecc-topics.csv')

        {
            Get-EccUserTopics -RepositoryRoot $root -UserProfilePath $profile
        } | Should -Throw
    }

    It 'creates and joins a topic through the command front end' {
        $fixture = New-EccTopicsTestRepository -Path (Join-Path $TestDrive 'command-new')
        $oldAlias = $env:ECC_USER_ALIAS
        try {
            $env:ECC_USER_ALIAS = 'alice'
            & (Join-Path $fixture.Bin 'ecc-sys-topic-new.ps1') -TopicName 'research' |
                Out-Null
        }
        finally {
            $env:ECC_USER_ALIAS = $oldAlias
        }

        Test-EccDirectoryPath (Join-Path $TestDrive 'command-new/topic/research') |
            Should -BeTrue
        @(Import-Csv -LiteralPath (Join-Path $fixture.Profile 'ecc-topics.csv')).TopicName |
            Should -Be @('research')
    }

    It 'does not create anything when the topic name is invalid' {
        $root = Join-Path $TestDrive 'command-invalid'
        $fixture = New-EccTopicsTestRepository -Path $root
        $oldAlias = $env:ECC_USER_ALIAS
        try {
            $env:ECC_USER_ALIAS = 'alice'
            {
                & (Join-Path $fixture.Bin 'ecc-sys-topic-new.ps1') -TopicName 'ab'
            } | Should -Throw
        }
        finally {
            $env:ECC_USER_ALIAS = $oldAlias
        }

        Test-EccDirectoryPath (Join-Path $root 'topic') | Should -BeFalse
        Test-EccFilePath (Join-Path $fixture.Profile 'ecc-topics.csv') | Should -BeFalse
    }

    It 'joins an existing topic through the command front end' {
        $fixture = New-EccTopicsTestRepository -Path (Join-Path $TestDrive 'command-join')
        New-EccTopicStructure -RepositoryRoot (Split-Path $fixture.Bin -Parent) -TopicName 'research'
        $oldAlias = $env:ECC_USER_ALIAS
        try {
            $env:ECC_USER_ALIAS = 'alice'
            & (Join-Path $fixture.Bin 'ecc-sys-topic-join.ps1') -TopicName 'research' |
                Out-Null
        }
        finally {
            $env:ECC_USER_ALIAS = $oldAlias
        }

        @(Import-Csv -LiteralPath (Join-Path $fixture.Profile 'ecc-topics.csv')).TopicName |
            Should -Be @('research')
    }

    It 'does not write membership when the requested topic is missing' {
        $fixture = New-EccTopicsTestRepository -Path (Join-Path $TestDrive 'command-missing')
        $oldAlias = $env:ECC_USER_ALIAS
        try {
            $env:ECC_USER_ALIAS = 'alice'
            {
                & (Join-Path $fixture.Bin 'ecc-sys-topic-join.ps1') -TopicName 'missing'
            } | Should -Throw
        }
        finally {
            $env:ECC_USER_ALIAS = $oldAlias
        }

        Test-EccFilePath (Join-Path $fixture.Profile 'ecc-topics.csv') | Should -BeFalse
    }

    It 'provides Linux and Windows launchers for both topic commands' {
        foreach ($command in @('ecc-sys-topic-new', 'ecc-sys-topic-join')) {
            Test-EccFilePath (Join-Path $global:EccTopicsTestBinRoot $command) |
                Should -BeTrue
            Test-EccFilePath (Join-Path $global:EccTopicsTestBinRoot "$command.ps1") |
                Should -BeTrue
            Test-EccFilePath (Join-Path $global:EccTopicsTestBinRoot "$command.cmd") |
                Should -BeTrue
        }
    }
}

AfterAll {
    Remove-Item -Path Function:\New-EccTopicsTestRepository -ErrorAction SilentlyContinue
    Remove-Variable -Name EccTopicsTestBinRoot -Scope Global -ErrorAction SilentlyContinue
}
