#requires -Version 7.0

Describe 'ECC agent skill discovery projections' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-codex-skills.psm1') -Force
    }

    BeforeEach {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    It 'links the first same-named skill by user, topic, system order' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $roots = @(
            (Join-Path $testRoot 'user-skills')
            (Join-Path $testRoot 'topic-skills')
            (Join-Path $testRoot 'system-skills')
        )
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'

        foreach ($index in 0..2) {
            $skill = Join-Path $roots[$index] 'shared-skill'
            New-EccDirectory $skill
            Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value $index -Encoding utf8
        }

        $arguments = @{
            SkillPaths = $roots
            CodexSkillsPath = $codexSkills
        }
        Publish-EccSkillsToCodex @arguments
        Publish-EccSkillsToCodex @arguments

        $linkPath = Join-Path $codexSkills 'shared-skill'
        $link = Get-Item -LiteralPath $linkPath -Force
        @('SymbolicLink', 'Junction') | Should -Contain $link.LinkType
        Get-EccSymbolicLinkTarget -Path $linkPath |
            Should -Be (Join-Path $roots[0] 'shared-skill')
        if (-not $IsWindows) {
            [System.IO.Path]::IsPathRooted([string] $link.Target) |
                Should -BeFalse
        }
        @(
            '.gitignore',
            'ecc-note.md',
            'ecc-warning-do-not-create-skills-here.md'
        ) | ForEach-Object {
            Test-EccFilePath (Join-Path $codexSkills $_) | Should -BeTrue
        }
    }

    It 'preserves an unrelated directory at a desired skill path' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $root = Join-Path $testRoot 'skills'
        $skill = Join-Path $root 'conflict-skill'
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        $conflict = Join-Path $codexSkills 'conflict-skill'
        New-EccDirectory $skill
        New-EccDirectory $conflict
        Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value 'source' -Encoding utf8
        Set-Content -LiteralPath (Join-Path $conflict 'owner.txt') -Value 'manual' -Encoding utf8

        $arguments = @{
            SkillPaths = @($root)
            CodexSkillsPath = $codexSkills
            WarningAction = 'SilentlyContinue'
        }
        Publish-EccSkillsToCodex @arguments

        (Read-EccTextFile (Join-Path $conflict 'owner.txt')).Trim() | Should -Be 'manual'
        (Read-EccTextFile (Join-Path $skill 'SKILL.md')).Trim() | Should -Be 'source'
        (Get-Item -LiteralPath $conflict -Force).LinkType | Should -BeNullOrEmpty
    }

    It 'preserves an unrelated file at a desired skill path' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $root = Join-Path $testRoot 'skills'
        $skill = Join-Path $root 'file-conflict'
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        $conflict = Join-Path $codexSkills 'file-conflict'
        New-EccDirectory $skill
        New-EccDirectory $codexSkills
        Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value 'source' -Encoding utf8
        Set-Content -LiteralPath $conflict -Value 'manual file' -Encoding utf8

        $arguments = @{
            SkillPaths = @($root)
            CodexSkillsPath = $codexSkills
            WarningAction = 'SilentlyContinue'
        }
        Publish-EccSkillsToCodex @arguments

        (Read-EccTextFile $conflict).Trim() | Should -Be 'manual file'
        Test-EccFilePath $conflict | Should -BeTrue
    }

    It 'unlinks a stale projection link and leaves its source intact' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $root = Join-Path $testRoot 'skills'
        $skill = Join-Path $root 'stale-skill'
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        New-EccDirectory $skill
        Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value 'source' -Encoding utf8

        Publish-EccSkillsToCodex -SkillPaths @($root) -CodexSkillsPath $codexSkills
        Publish-EccSkillsToCodex -SkillPaths @() -CodexSkillsPath $codexSkills

        $link = Get-Item -LiteralPath (Join-Path $codexSkills 'stale-skill') -Force -ErrorAction SilentlyContinue
        $link | Should -BeNullOrEmpty
        (Read-EccTextFile (Join-Path $skill 'SKILL.md')).Trim() | Should -Be 'source'
    }

    It 'unlinks a broken projection link without touching a source path' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        $missingTarget = Join-Path $testRoot 'missing-skill'
        $linkPath = Join-Path $codexSkills 'broken-skill'
        New-EccDirectory $codexSkills
        New-Item -ItemType SymbolicLink -Path $linkPath -Target $missingTarget | Out-Null

        Publish-EccSkillsToCodex -SkillPaths @() -CodexSkillsPath $codexSkills

        Get-Item -LiteralPath $linkPath -Force -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
        Test-Path -LiteralPath $missingTarget | Should -BeFalse
    }

    It 'recreates a manually deleted managed link' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $root = Join-Path $testRoot 'skills'
        $skill = Join-Path $root 'restored-skill'
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        New-EccDirectory $skill
        Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value 'source' -Encoding utf8

        $arguments = @{
            SkillPaths = @($root)
            CodexSkillsPath = $codexSkills
        }
        Publish-EccSkillsToCodex @arguments
        Remove-Item -LiteralPath (Join-Path $codexSkills 'restored-skill') -Force
        Publish-EccSkillsToCodex @arguments

        Get-EccSymbolicLinkTarget (Join-Path $codexSkills 'restored-skill') |
            Should -Be $skill
    }

    It 'replaces a conflicting symlink with the desired link without touching either source' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $root = Join-Path $testRoot 'skills'
        $manualRoot = Join-Path $testRoot 'manual'
        $skill = Join-Path $root 'conflict-link'
        $manualTarget = Join-Path $manualRoot 'conflict-link'
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        New-EccDirectory $skill
        New-EccDirectory $manualTarget
        New-EccDirectory $codexSkills
        Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value 'ecc' -Encoding utf8
        Set-Content -LiteralPath (Join-Path $manualTarget 'owner.txt') -Value 'manual' -Encoding utf8
        $linkPath = Join-Path $codexSkills 'conflict-link'
        New-Item -ItemType SymbolicLink -Path $linkPath -Target $manualTarget | Out-Null

        $arguments = @{
            SkillPaths = @($root)
            CodexSkillsPath = $codexSkills
            WarningAction = 'SilentlyContinue'
        }
        Publish-EccSkillsToCodex @arguments

        Get-EccSymbolicLinkTarget -Path $linkPath | Should -Be $skill
        (Read-EccTextFile (Join-Path $skill 'SKILL.md')).Trim() | Should -Be 'ecc'
        (Read-EccTextFile (Join-Path $manualTarget 'owner.txt')).Trim() | Should -Be 'manual'
    }

    It 'refuses to use a symlink as the projection root' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $realRoot = Join-Path $testRoot 'real-projection'
        $projectionParent = Join-Path $testRoot 'profile/.agents'
        $projection = Join-Path $projectionParent 'skills'
        New-EccDirectory $realRoot
        New-EccDirectory $projectionParent
        New-Item -ItemType SymbolicLink -Path $projection -Target $realRoot | Out-Null

        {
            Publish-EccSkillsToCodex -SkillPaths @() -CodexSkillsPath $projection
        } | Should -Throw '*must be a real directory*'
        (Get-Item -LiteralPath $realRoot).FullName | Should -Be (Get-EccFullPath $realRoot)
    }

    It 'unlinks a valid projection link that is no longer desired' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $codexSkills = Join-Path $testRoot 'profile/.agents/skills'
        $manualSource = Join-Path $testRoot 'manual-source'
        $linkPath = Join-Path $codexSkills 'manual-skill'
        New-EccDirectory $manualSource
        New-EccDirectory $codexSkills
        Set-Content -LiteralPath (Join-Path $manualSource 'owner.txt') -Value 'manual' -Encoding utf8
        New-Item -ItemType SymbolicLink -Path $linkPath -Target $manualSource | Out-Null

        Publish-EccSkillsToCodex -SkillPaths @() -CodexSkillsPath $codexSkills

        Get-Item -LiteralPath $linkPath -Force -ErrorAction SilentlyContinue |
            Should -BeNullOrEmpty
        (Read-EccTextFile (Join-Path $manualSource 'owner.txt')).Trim() |
            Should -Be 'manual'
    }

    It 'publishes an Antigravity manifest with ECC priority and no duplicate names' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $roots = @(
            (Join-Path $testRoot 'user-skills')
            (Join-Path $testRoot 'topic-skills')
            (Join-Path $testRoot 'system-skills')
        )
        $manifestPath = Join-Path $testRoot 'profile/.agents/skills.json'
        foreach ($index in 0..2) {
            foreach ($name in @('shared-skill', "scope-$index-skill")) {
                $skill = Join-Path $roots[$index] $name
                New-EccDirectory $skill
                Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value $name -Encoding utf8
            }
        }

        $arguments = @{
            SkillPaths = $roots
            AntigravityManifestPath = $manifestPath
        }
        Publish-EccSkillsToAntigravity @arguments
        $first = Read-EccTextFile $manifestPath
        Publish-EccSkillsToAntigravity @arguments
        Read-EccTextFile $manifestPath | Should -Be $first

        $manifest = $first | ConvertFrom-Json
        @($manifest.entries).Count | Should -Be 3
        @($manifest.entries[0].include_only) | Should -Contain 'shared-skill'
        @($manifest.entries[1].include_only) | Should -Contain 'scope-1-skill'
        @($manifest.entries[1].include_only) | Should -Not -Contain 'shared-skill'
        @($manifest.entries[2].include_only) | Should -Contain 'scope-2-skill'
        @($manifest.entries[2].include_only) | Should -Not -Contain 'shared-skill'
    }

    It 'refuses to replace a directory at the Antigravity manifest path' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $manifestPath = Join-Path $testRoot 'profile/.agents/skills.json'
        New-EccDirectory $manifestPath

        {
            Publish-EccSkillsToAntigravity -SkillPaths @() -AntigravityManifestPath $manifestPath
        } | Should -Throw '*must be a regular file*'
    }

    It 'preserves custom Antigravity manifest entries after ECC owns the file' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $root = Join-Path $testRoot 'skills'
        $skill = Join-Path $root 'ecc-skill'
        $manifestPath = Join-Path $testRoot 'profile/.agents/skills.json'
        New-EccDirectory $skill
        Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value 'ecc' -Encoding utf8

        $arguments = @{
            SkillPaths = @($root)
            AntigravityManifestPath = $manifestPath
        }
        Publish-EccSkillsToAntigravity @arguments

        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -AsHashtable
        $manifest.entries += @{
            path = Join-Path $testRoot 'custom-skills'
        }
        $manifest | ConvertTo-Json -Depth 10 |
            Set-Content -LiteralPath $manifestPath -Encoding utf8

        Publish-EccSkillsToAntigravity @arguments
        $updated = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        @($updated.entries).Count | Should -Be 2
        @($updated.entries.path) | Should -Contain (Join-Path $testRoot 'custom-skills')
    }

    It 'does not overwrite an existing manual Antigravity manifest' {
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $manifestPath = Join-Path $testRoot 'profile/.agents/skills.json'
        New-EccDirectory (Get-EccParentPath $manifestPath)
        @{
            entries = @(
                @{
                    path = Join-Path $testRoot 'manual-skills'
                }
            )
        } | ConvertTo-Json -Depth 5 |
            Set-Content -LiteralPath $manifestPath -Encoding utf8

        {
            Publish-EccSkillsToAntigravity -SkillPaths @() -AntigravityManifestPath $manifestPath
        } | Should -Throw '*is not ECC-managed*'
    }
}
