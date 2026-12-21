#requires -Version 7.0

Describe 'ECC agent skill directories' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        $repositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-topics.psm1') -Force
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-bootstrap-templates.psm1') -Force
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-skills.psm1') -Force
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    It 'discovers user, topic, and repository skills directories in priority order' {
        $root = Join-Path $TestDrive 'repo'
        $userProfile = Join-Path $root 'user/alice'
        $topicPath = Join-Path $root 'topic/research'

        $expectedPaths = @(
            (Join-Path $userProfile 'skills')
            (Join-Path $topicPath 'skills')
            (Join-Path $root 'skills')
        )
        foreach ($path in $expectedPaths) {
            New-EccDirectory $path
        }

        $topic = [PSCustomObject]@{
            TopicName = 'research'
            TopicPath = $topicPath
        }
        $pathArguments = @{
            RepositoryRoot = $root
            UserProfilePath = $userProfile
            Topics = @($topic)
        }
        $paths = @(Get-EccExistingSkillsDirectoryPaths @pathArguments)

        $paths | Should -Be $expectedPaths
    }

    It 'creates canonical and projection skill directories for a new topic' {
        $root = Join-Path $TestDrive 'topic-repo'
        $topicArguments = @{
            RepositoryRoot = $root
            TopicName = 'research-team'
        }
        New-EccTopicStructure @topicArguments

        $topicPath = Join-Path $root 'topic/research-team'
        Test-EccFilePath (Join-Path $topicPath 'skills/.gitignore') |
            Should -BeTrue
        foreach ($file in @(
            '.gitignore',
            'ecc-note.md',
            'ecc-warning-do-not-create-skills-here.md'
        )) {
            Test-EccFilePath (Join-Path $topicPath ".agents/skills/$file") |
                Should -BeTrue
        }
    }

    It 'copies canonical and projection skill metadata for new profiles' {
        Get-EccUserHomeTemplateManifest |
            Should -Contain 'skills/ecc-note.md'
        Get-EccUserHomeTemplateManifest |
            Should -Contain '.agents/skills/ecc-note.md'
        Get-EccUserHomeTemplateManifest |
            Should -Contain '.agents/skills/ecc-warning-do-not-create-skills-here.md'
        Get-EccUserHomeTemplateManifest |
            Should -Contain '.agents/skills/.gitignore'
    }

    It 'publishes Copilot skill roots through COPILOT_SKILLS_DIRS' {
        $oldValue = $env:COPILOT_SKILLS_DIRS
        try {
            $env:COPILOT_SKILLS_DIRS = 'existing-skill-root'
            $publishArguments = @{
                ExistingValue = $env:COPILOT_SKILLS_DIRS
                AdditionalDirs = @('user-skills', 'system-skills')
            }
            Publish-EccSkillsToCopilot @publishArguments

            $env:COPILOT_SKILLS_DIRS |
                Should -Be 'existing-skill-root,user-skills,system-skills'
        }
        finally {
            $env:COPILOT_SKILLS_DIRS = $oldValue
        }
    }

}
