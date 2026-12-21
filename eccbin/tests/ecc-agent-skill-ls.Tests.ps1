#requires -Version 7.0

BeforeAll {
    $binRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $binRoot 'lib-ecc-agent-skill-ls.psm1') -Force
    Import-Module (Join-Path $binRoot 'lib-ecc-std.psm1') -Force -Global
    $oldAlias = $env:ECC_USER_ALIAS
    $env:ECC_USER_ALIAS = 'catalog-user'

    function New-SkillTestRepository {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        & git init --quiet $root
        if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the disposable skill fixture.' }
        & git -C $root config --local core.autocrlf false
        if ($LASTEXITCODE -ne 0) { throw 'Could not configure line endings for the disposable skill fixture.' }
        return $root
    }

    function Add-SkillTestFile {
        param(
            [string] $Root,
            [string] $RelativePath = 'skills/sample/SKILL.md',
            [string] $Content = "---`nname: sample`ndescription: A sample skill.`n---`n# Instructions",
            [switch] $Untracked
        )
        $path = Join-Path $Root $RelativePath
        New-Item -ItemType Directory -Path (Split-Path $path -Parent) -Force | Out-Null
        Set-Content -LiteralPath $path -Value $Content -Encoding utf8 -NoNewline
        if (-not $Untracked) {
            & git -C $Root add -- $RelativePath
            if ($LASTEXITCODE -ne 0) { throw "Could not stage fixture '$RelativePath'." }
        }
        return $path
    }

    function Add-SkillTestLink {
        param([string] $Path, [string] $Target, [switch] $Junction)
        New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
        try {
            $type = if ($Junction) { 'Junction' } else { 'SymbolicLink' }
            New-Item -ItemType $type -Path $Path -Target $Target -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'This host does not permit the required filesystem link.'
            return $false
        }
        return $true
    }

    function Copy-SkillTestCommands {
        param([string] $Root)
        $destination = Join-Path $Root 'eccbin'
        New-Item -ItemType Directory -Path $destination | Out-Null
        foreach ($name in @(
            'lib-ecc-agent-skill-ls.psm1', 'lib-ecc-std.psm1',
            'lib-ecc-users.psm1', 'lib-ecc-topics.psm1', 'lib-ecc-skills.psm1',
            'ecc-agent-skill-ls.ps1', 'ecc-agent-skill-ls-all.ps1',
            'ecc-agent-skill-ls', 'ecc-agent-skill-ls-all',
            'ecc-agent-skill-ls.cmd', 'ecc-agent-skill-ls-all.cmd'
        )) {
            Copy-Item -LiteralPath (Join-Path $binRoot $name) -Destination $destination
        }
    }
}

AfterAll {
    $env:ECC_USER_ALIAS = $oldAlias
}

Describe 'ECC agent skill discovery' {
    BeforeEach {
        $root = New-SkillTestRepository
    }

    It 'lists initialized roots in precedence order and all mode retains other scopes and duplicate names' {
        $null = Add-SkillTestFile $root 'user/catalog-user/skills/same/SKILL.md'
        $null = Add-SkillTestFile $root 'topic/joined/skills/same/SKILL.md'
        $null = Add-SkillTestFile $root 'topic/joined/skills/topic-only/SKILL.md'
        $null = Add-SkillTestFile $root 'skills/same/SKILL.md'
        $null = Add-SkillTestFile $root 'skills/shared-only/SKILL.md'
        $null = Add-SkillTestFile $root 'topic/not-joined/skills/hidden/SKILL.md'
        $null = Add-SkillTestFile $root 'user/other/skills/hidden/SKILL.md'
        $null = Add-SkillTestFile $root 'examples/nested/skill/SKILL.md'
        $null = Add-SkillTestFile $root 'skills/nested/not-initialized/SKILL.md'
        "TopicName,JoinDate`njoined,2026-01-01" |
            Set-Content -LiteralPath (Join-Path $root 'user/catalog-user/ecc-topics.csv')

        $default = @(Get-EccAgentSkillCatalog $root)
        $default.Path | Should -Be @(
            'user/catalog-user/skills/same/SKILL.md'
            'topic/joined/skills/topic-only/SKILL.md'
            'skills/shared-only/SKILL.md'
        )
        $default.Owner | Should -Be @('user/catalog-user', 'topic/joined', '(ecc)')
        $all = @(Get-EccAgentSkillCatalog $root -All)
        $all.Count | Should -Be 9
        @($all | Where-Object Folder -eq 'same').Count | Should -Be 3
        ($all | Where-Object Path -eq 'user/other/skills/hidden/SKILL.md').Owner | Should -Be 'user/other'
        ($all | Where-Object Path -eq 'topic/not-joined/skills/hidden/SKILL.md').Owner | Should -Be 'topic/not-joined'
        ($all | Where-Object Path -eq 'examples/nested/skill/SKILL.md').Owner | Should -Be '(ecc)'
    }

    It 'includes staged additions and working-tree edits but excludes untracked files' {
        $path = Add-SkillTestFile $root 'skills/with space/SKILL.md'
        $null = Add-SkillTestFile $root 'skills/untracked/SKILL.md' -Untracked
        Set-Content -LiteralPath $path -Value "---`nname: edited`ndescription: Working tree.`n---"
        $before = & git -C $root status --porcelain=v1

        $result = @(Get-EccAgentSkillCatalog $root -All)

        $result.Count | Should -Be 1
        $result[0].Name | Should -Be 'edited'
        $result[0].Path | Should -Be 'skills/with space/SKILL.md'
        (& git -C $root status --porcelain=v1) | Should -Be $before
    }

    It 'rejects literal backslashes rather than inspecting a different Linux path' -Skip:$IsWindows {
        $relative = 'skills/back\slash/SKILL.md'
        $path = [IO.Path]::Combine($root, $relative)
        $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        [IO.File]::WriteAllText($path, "---`nname: odd`ndescription: unsafe path`n---")
        & git -C $root add -- $relative
        $LASTEXITCODE | Should -Be 0
        $warnings = @()
        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)
        $result.Count | Should -Be 0
        $warnings -join ' ' | Should -Match 'literal backslash.*Rename'
    }

    It 'warns about a deleted tracked file without hiding the next valid skill' {
        $path = Add-SkillTestFile $root 'skills/deleted/SKILL.md'
        $null = Add-SkillTestFile $root 'skills/valid/SKILL.md'
        Remove-Item -LiteralPath $path
        $warnings = @()

        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)

        $result.Count | Should -Be 1
        $warnings -join ' ' | Should -Match 'missing.*Restore the file'
        $warnings -join ' ' | Should -Match 'skills/deleted/SKILL.md'
    }

    It 'excludes a staged deletion without warning about its missing working-tree file' {
        $path = Add-SkillTestFile $root
        & git -C $root rm --cached --quiet -- skills/sample/SKILL.md
        $LASTEXITCODE | Should -Be 0
        Remove-Item -LiteralPath $path
        $warnings = @()

        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings.Count | Should -Be 0
    }

    It 'reports file inspection permissions separately from a missing file' {
        $null = Add-SkillTestFile $root
        Mock Get-Item { throw [UnauthorizedAccessException]::new('Denied') } -ModuleName lib-ecc-agent-skill-ls
        $warnings = @()

        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings -join ' ' | Should -Match 'could not be inspected.*permissions'
        $warnings -join ' ' | Should -Not -Match 'directory is missing'
    }

    It 'deduplicates tracked file symlinks and does not descend into a tracked directory link' {
        $target = Add-SkillTestFile $root 'skills/original/SKILL.md'
        $alias = Join-Path $root 'skills/alias/SKILL.md'
        if (-not (Add-SkillTestLink $alias $target)) { return }
        $directoryLink = Join-Path $root 'skills/directory-link'
        if (-not (Add-SkillTestLink $directoryLink (Split-Path $target -Parent))) { return }
        & git -C $root add -- skills/alias/SKILL.md skills/directory-link

        $result = @(Get-EccAgentSkillCatalog $root -All)

        $result.Count | Should -Be 1
    }

    It 'rejects external targets even when their directory shares the repository name prefix' {
        $null = Add-SkillTestFile $root
        $outside = "$root-outside"
        New-Item -ItemType Directory -Path $outside | Out-Null
        $target = Join-Path $outside 'SKILL.md'
        Set-Content -LiteralPath $target -Value 'Not a skill and must not be read.'
        $alias = Join-Path $root 'skills/external/SKILL.md'
        if (-not (Add-SkillTestLink $alias $target)) { return }
        & git -C $root add -- skills/external/SKILL.md
        $warnings = @()

        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)

        $result.Count | Should -Be 1
        $warnings -join ' ' | Should -Match 'outside this ECC checkout.*tracked file inside'
        $warnings -join ' ' | Should -Not -Match 'opening YAML'
    }

    It 'rejects links to untracked files inside the checkout' {
        $target = Add-SkillTestFile $root 'skills/untracked/SKILL.md' -Untracked
        $alias = Join-Path $root 'skills/alias/SKILL.md'
        if (-not (Add-SkillTestLink $alias $target)) { return }
        & git -C $root add -- skills/alias/SKILL.md
        $warnings = @()

        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings -join ' ' | Should -Match 'not a Git-tracked SKILL.md.*Track'
    }

    It 'rejects a linked parent replaced after indexing' {
        $path = Add-SkillTestFile $root 'skills/replaced/SKILL.md'
        $outside = "$root-outside"
        New-Item -ItemType Directory -Path $outside | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'SKILL.md') -Value 'Do not read.'
        Remove-Item -LiteralPath $path
        Remove-Item -LiteralPath (Split-Path $path -Parent)
        if (-not (Add-SkillTestLink (Split-Path $path -Parent) $outside)) { return }
        $warnings = @()

        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings -join ' ' | Should -Match 'outside this ECC checkout'
    }

    It 'handles a cyclic skill link without hanging or reading another file' {
        $null = Add-SkillTestFile $root 'skills/valid/SKILL.md'
        $first = Join-Path $root 'skills/cycle/SKILL.md'
        $second = Join-Path $root 'skills/cycle/other.md'
        if (-not (Add-SkillTestLink $first $second)) { return }
        if (-not (Add-SkillTestLink $second $first)) { return }
        & git -C $root add -- skills/cycle/SKILL.md
        $warnings = @()

        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 1
        $warnings -join ' ' | Should -Match 'cycle|missing'
    }

    It 'handles exactly <LinkCount> link hops at the traversal boundary' -TestCases @(
        @{ LinkCount = 39 }
        @{ LinkCount = 40 }
        @{ LinkCount = 41 }
    ) {
        param($LinkCount)
        $target = Add-SkillTestFile $root 'skills/target/SKILL.md'
        for ($index = $LinkCount - 2; $index -ge 0; $index--) {
            $path = Join-Path $root "links/hop-$index"
            if (-not (Add-SkillTestLink $path $target)) { return }
            $target = $path
        }
        $alias = Join-Path $root 'skills/alias/SKILL.md'
        if (-not (Add-SkillTestLink $alias $target)) { return }
        & git -C $root add -- skills/alias/SKILL.md
        $warnings = @()

        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)
        $result.Count | Should -Be 1
        if ($LinkCount -gt 40) {
            $warnings -join ' ' | Should -Match 'exceeds 40 hops.*Simplify'
            $result[0].Folder | Should -Be 'target'
        }
        else {
            $warnings.Count | Should -Be 0
            $result[0].Folder | Should -Be 'alias'
        }
    }

    It 'handles Windows junction parents with the same repository boundary rule' -Skip:(-not $IsWindows) {
        $path = Add-SkillTestFile $root
        $outside = "$root-outside"
        New-Item -ItemType Directory -Path $outside | Out-Null
        Remove-Item -LiteralPath $path
        Remove-Item -LiteralPath (Split-Path $path -Parent)
        if (-not (Add-SkillTestLink (Split-Path $path -Parent) $outside -Junction)) { return }
        $warnings = @()
        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings -join ' ' | Should -Match 'outside this ECC checkout'
    }
}

Describe 'Bounded skill frontmatter' {
    BeforeEach {
        $root = New-SkillTestRepository
    }

    It 'reads <Kind> strings and ignores body fields' -TestCases @(
        @{ Kind = 'plain'; Name = 'plain'; Description = "plain # comment"; Expected = 'plain' }
        @{ Kind = 'single quoted'; Name = "'it''s a name'"; Description = "'a # literal'"; Expected = 'a # literal' }
        @{ Kind = 'double quoted'; Name = '"quoted"'; Description = '"first\nsecond"'; Expected = 'first second' }
        @{ Kind = 'folded'; Name = ">-`n  folded`n  name"; Description = ">-`n  first`n  second"; Expected = 'first second' }
        @{ Kind = 'literal'; Name = "|+`n  literal`n  name"; Description = "|`n  first`n  second"; Expected = 'first second' }
        @{ Kind = 'block with comment text'; Name = 'plain'; Description = "|`n  first`n  # not a comment"; Expected = 'first # not a comment' }
        @{ Kind = 'multiline quoted'; Name = "'multi`n  name'"; Description = '"first' + "`n  second" + '"'; Expected = 'first second' }
        @{ Kind = 'multiline plain'; Name = 'plain'; Description = "first`n  second"; Expected = 'first second' }
    ) {
        param($Name, $Description, $Expected)
        $content = "---`nname: $Name`ndescription: $Description`n---`nname: body-is-not-metadata"
        $null = Add-SkillTestFile $root -Content $content

        $result = @(Get-EccAgentSkillCatalog $root -All)

        $result.Count | Should -Be 1
        $result[0].Description | Should -Be $Expected
        $result[0].Name | Should -Not -Be 'body-is-not-metadata'
    }

    It 'bounds long values and strips terminal and direction controls' {
        $name = 'n' * 100
        $description = ([string][char]27) + '[31m' + ('d' * 1100) + [char]0x202e
        $null = Add-SkillTestFile $root -Content "---`nname: $name`ndescription: $description`n---"

        $result = @(Get-EccAgentSkillCatalog $root -All)

        $result[0].Name.Length | Should -Be 64
        $result[0].Description.Length | Should -Be 1024
        $result[0].Name | Should -Match '\.\.\.$'
        $result[0].Description | Should -Not -Match '[\p{Cc}\p{Cf}]'
        $result[0].Description | Should -Not -Match '\[31m'
    }

    It 'reports invalid fields individually with usable fallbacks' {
        $null = Add-SkillTestFile $root -Content "---`nname: [not, a, string]`ndescription: *alias`n---"
        $warnings = @()

        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)

        $result[0].Name | Should -Be 'sample'
        $result[0].Description | Should -Be 'No valid description is available.'
        $warnings.Count | Should -Be 2
        $warnings[0] | Should -Match 'name:.*not a supported string'
        $warnings[1] | Should -Match 'description:.*not a supported string'
    }

    It 'reports strings with no printable characters instead of displaying blank fields' {
        $content = @'
---
name: "\u001b"
description: "\u202e"
---
'@
        $null = Add-SkillTestFile $root -Content $content
        $warnings = @()
        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)

        $result[0].Name | Should -Be 'sample'
        $result[0].Description | Should -Be 'No valid description is available.'
        $warnings.Count | Should -Be 2
        $warnings -join ' ' | Should -Match 'no printable text.*visible characters'
    }

    It 'reports a missing name separately from an empty description' {
        $null = Add-SkillTestFile $root -Content "---`ndescription: ''`n---"
        $warnings = @()
        $null = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)

        $warnings.Count | Should -Be 2
        $warnings[0] | Should -Match 'name:.*missing.*Add a top-level'
        $warnings[1] | Should -Match 'description:.*empty.*Supply'
    }

    It 'rejects duplicate keys instead of silently choosing a value' {
        $null = Add-SkillTestFile $root -Content "---`nname: first`nname: second`ndescription: okay`n---"
        $warnings = @()
        $result = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)

        $result[0].Name | Should -Be 'sample'
        $warnings -join ' ' | Should -Match 'repeated.*exactly one'
    }

    It 'distinguishes malformed values: <Issue>' -TestCases @(
        @{ Issue = 'unclosed single quote'; Value = "'not closed"; Message = 'single-quoted string is not closed' }
        @{ Issue = 'unclosed double quote'; Value = '"not closed'; Message = 'double-quoted string is not closed' }
        @{ Issue = 'unsupported escape'; Value = '"bad\q"'; Message = 'unsupported escape' }
        @{ Issue = 'plain mapping'; Value = 'key: value'; Message = 'colon followed by whitespace' }
        @{ Issue = 'list entry'; Value = "`n  - item"; Message = 'collection entry' }
        @{ Issue = 'boolean'; Value = 'true'; Message = 'not a string.*Quote' }
        @{ Issue = 'null'; Value = 'null'; Message = 'not a string.*Quote' }
        @{ Issue = 'number'; Value = '42'; Message = 'not a string.*Quote' }
    ) {
        param($Value, $Message)
        $null = Add-SkillTestFile $root -Content "---`nname: $Value`ndescription: okay`n---"
        $warnings = @()
        $null = @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue)
        $warnings -join ' ' | Should -Match $Message
    }

    It 'reports distinct header failures: <Issue>' -TestCases @(
        @{ Issue = 'opening delimiter'; Content = 'name: nope'; Message = 'no opening.*Add ---' }
        @{ Issue = 'closing delimiter'; Content = "---`nname: nope"; Message = 'no closing.*Add it' }
        @{ Issue = 'oversized frontmatter'; Content = "---`nname: " + ('x' * 65536) + "`n---"; Message = 'exceeds.*limit.*Shorten' }
    ) {
        param($Content, $Message)
        $null = Add-SkillTestFile $root -Content $Content
        $warnings = @()
        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings -join ' ' | Should -Match $Message
    }

    It 'does not reject a large Markdown body after a short valid header' {
        $null = Add-SkillTestFile $root -Content ("---`nname: sample`ndescription: fine`n---`n" + ('x' * 100000))
        @(Get-EccAgentSkillCatalog $root -All).Count | Should -Be 1
    }

    It 'handles many short continuation lines within the read bound' {
        $null = Add-SkillTestFile $root -Content ("---`nname: sample`ndescription: >`n" + ("  x`n" * 8000) + '---')
        $result = @(Get-EccAgentSkillCatalog $root -All)
        $result.Count | Should -Be 1
        $result[0].Description.Length | Should -Be 1024
    }

    It 'accepts the exact header limit for <NewlineKind> but rejects the next character' -TestCases @(
        @{ NewlineKind = 'LF'; Newline = "`n" }
        @{ NewlineKind = 'CRLF'; Newline = "`r`n" }
    ) {
        param($Newline)
        $prefix = "---${Newline}name: sample${Newline}description: "
        $suffix = "${Newline}---"
        $padding = 'd' * (65536 - $prefix.Length - $suffix.Length)
        $path = Add-SkillTestFile $root -Content ($prefix + $padding + $suffix)
        @(Get-EccAgentSkillCatalog $root -All).Count | Should -Be 1
        Set-Content -LiteralPath $path -NoNewline -Value ($prefix + $padding + 'd' + $suffix)
        $warnings = @()
        @(Get-EccAgentSkillCatalog $root -All -WarningVariable warnings -WarningAction SilentlyContinue).Count |
            Should -Be 0
        $warnings -join ' ' | Should -Match 'exceeds.*limit'
    }
}

Describe 'Actionable skill catalog failures' {
    BeforeEach {
        $root = New-SkillTestRepository
    }

    It 'explains a missing checkout' {
        { Get-EccAgentSkillCatalog (Join-Path $root 'missing') -All } |
            Should -Throw '*directory is missing*Restore the checkout*'
    }

    It 'explains an unavailable Git executable' {
        Mock Test-EccCommandAvailable { $false } -ModuleName lib-ecc-agent-skill-ls
        { Get-EccAgentSkillCatalog $root -All } | Should -Throw '*Git was not found*Install Git*'
    }

    It 'explains an installation without Git metadata' {
        $directory = Join-Path $TestDrive 'not-a-checkout'
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        { Get-EccAgentSkillCatalog $directory -All } | Should -Throw '*not an accessible Git checkout*Use a Git clone*'
    }

    It 'rejects a nested installation rather than cataloging its parent repository' {
        $nested = Join-Path $root 'nested'
        New-Item -ItemType Directory -Path $nested | Out-Null
        { Get-EccAgentSkillCatalog $nested -All } | Should -Throw '*not the Git checkout root*own clone*'
    }

    It 'explains an unreadable index separately from repository detection' {
        Mock Invoke-EccNativeCommand {
            if ($Arguments -contains 'ls-files') { return @{ ExitCode = 128; Output = @('bad index') } }
            return @{ ExitCode = 0; Output = @($root) }
        } -ModuleName lib-ecc-agent-skill-ls
        { Get-EccAgentSkillCatalog $root -All } | Should -Throw '*could not read the ECC index*Run git status*'
    }

    It 'explains an invalid alias without breaking all mode' {
        try {
            $env:ECC_USER_ALIAS = '../outside'
            { Get-EccAgentSkillCatalog $root } | Should -Throw '*ECC_USER_ALIAS is invalid*unset it*'
            @(Get-EccAgentSkillCatalog $root -All).Count | Should -Be 0
        }
        finally { $env:ECC_USER_ALIAS = 'catalog-user' }
    }

    It 'explains malformed topic membership' {
        $profile = Join-Path $root 'user/catalog-user'
        New-Item -ItemType Directory -Path $profile -Force | Out-Null
        "WrongColumn`ninvalid" | Set-Content -LiteralPath (Join-Path $profile 'ecc-topics.csv')
        { Get-EccAgentSkillCatalog $root } | Should -Throw '*topic membership could not be read*TopicName and JoinDate*'
    }

    It 'rejects external topic membership before reading it' {
        $outside = "$root-outside"
        New-Item -ItemType Directory -Path $outside | Out-Null
        $target = Join-Path $outside 'ecc-topics.csv'
        "TopicName,JoinDate`nexternal,2026-01-01" | Set-Content -LiteralPath $target
        $membership = Join-Path $root 'user/catalog-user/ecc-topics.csv'
        if (-not (Add-SkillTestLink $membership $target)) { return }
        Mock Get-EccUserTopics { throw 'Must not read external membership.' } -ModuleName lib-ecc-agent-skill-ls

        { Get-EccAgentSkillCatalog $root } | Should -Throw '*topic membership path is unsafe*inside this checkout*'
        Should -Invoke Get-EccUserTopics -ModuleName lib-ecc-agent-skill-ls -Times 0
    }
}

Describe 'Skill command entry points and rendering' {
    BeforeEach {
        $root = New-SkillTestRepository
        Copy-SkillTestCommands $root
    }

    It 'renders useful plain text and an actionable empty-state message' {
        $empty = Show-EccAgentSkillCatalog $root 6>&1 | Out-String
        $empty | Should -Match 'No Git-tracked skills matched.*git add'
        $null = Add-SkillTestFile $root

        $output = Show-EccAgentSkillCatalog $root 6>&1 | Out-String

        $output | Should -Match 'Name: sample'
        $output | Should -Match 'Name: sample\r?\n  Owner: \(ecc\)\r?\n  File:'
        $output | Should -Match 'File: skills/sample/SKILL.md'
        $output | Should -Match 'A sample skill'
        $output | Should -Not -Match ([string][char]27)
    }

    It 'uses native foreground colors only when the host capability check allows them' {
        $null = Add-SkillTestFile $root
        Mock Write-Host {} -ModuleName lib-ecc-agent-skill-ls
        Mock Test-EccSkillCatalogColor { $true } -ModuleName lib-ecc-agent-skill-ls
        Show-EccAgentSkillCatalog $root
        Should -Invoke Write-Host -ModuleName lib-ecc-agent-skill-ls -ParameterFilter { $ForegroundColor -eq 'Yellow' } -Times 1
        Mock Test-EccSkillCatalogColor { $false } -ModuleName lib-ecc-agent-skill-ls
        Show-EccAgentSkillCatalog $root
        Should -Invoke Write-Host -ModuleName lib-ecc-agent-skill-ls -ParameterFilter { -not $PSBoundParameters.ContainsKey('ForegroundColor') } -Times 8
    }

    It 'places the <Owner> owner immediately after Name in all mode' -TestCases @(
        @{ RelativePath = 'user/other/skills/sample/SKILL.md'; Owner = 'user/other' }
        @{ RelativePath = 'topic/not-joined/skills/sample/SKILL.md'; Owner = 'topic/not-joined' }
    ) {
        param($RelativePath, $Owner)
        $null = Add-SkillTestFile $root $RelativePath
        $output = Show-EccAgentSkillCatalog $root -All 6>&1 | Out-String
        $ownerPattern = [regex]::Escape($Owner)
        $output | Should -Match "Name: sample\r?\n  Owner: $ownerPattern\r?\n  File:"
    }

    It 'honors NO_COLOR and TERM=dumb' {
        InModuleScope lib-ecc-agent-skill-ls {
            $oldNoColor = $env:NO_COLOR
            $oldTerm = $env:TERM
            try {
                $env:NO_COLOR = '1'
                Test-EccSkillCatalogColor | Should -BeFalse
                Remove-Item Env:NO_COLOR
                $env:TERM = 'dumb'
                Test-EccSkillCatalogColor | Should -BeFalse
            }
            finally {
                $env:NO_COLOR = $oldNoColor
                $env:TERM = $oldTerm
            }
        }
    }

    It 'runs both PowerShell commands independently of cwd and produces no redirected ANSI' {
        $null = Add-SkillTestFile $root
        $null = Add-SkillTestFile $root 'user/other/skills/other/SKILL.md'
        Push-Location $TestDrive
        try {
            $output = & pwsh -NoLogo -NoProfile -File (Join-Path $root 'eccbin/ecc-agent-skill-ls.ps1') 2>&1
            $LASTEXITCODE | Should -Be 0
            $output -join "`n" | Should -Match '1 skill\(s\)'
            $output -join "`n" | Should -Not -Match ([string][char]27)
            $output = & pwsh -NoLogo -NoProfile -File (Join-Path $root 'eccbin/ecc-agent-skill-ls-all.ps1') 2>&1
            $LASTEXITCODE | Should -Be 0
            $output -join "`n" | Should -Match '2 skill\(s\)'
        }
        finally { Pop-Location }
    }

    It 'rejects unexpected arguments with a short command-specific error' {
        foreach ($command in @('ecc-agent-skill-ls', 'ecc-agent-skill-ls-all')) {
            $output = & pwsh -NoLogo -NoProfile -File (Join-Path $root "eccbin/$command.ps1") unexpected 2>&1
            $LASTEXITCODE | Should -Be 1
            $output -join "`n" | Should -Match "${command}: This command takes no arguments"
            $output -join "`n" | Should -Not -Match 'At line|Exception:|StackTrace'
        }
    }

    It 'runs the executable Bash launchers' -Skip:$IsWindows {
        $null = Add-SkillTestFile $root
        foreach ($command in @('ecc-agent-skill-ls', 'ecc-agent-skill-ls-all')) {
            $launcher = Join-Path $binRoot $command
            & bash -n $launcher
            $LASTEXITCODE | Should -Be 0
            $output = & (Join-Path $root "eccbin/$command") 2>&1
            $LASTEXITCODE | Should -Be 0
            $output -join "`n" | Should -Match '1 skill\(s\)'
        }
    }

    It 'runs the CMD launchers' -Skip:(-not $IsWindows) {
        $null = Add-SkillTestFile $root
        foreach ($command in @('ecc-agent-skill-ls', 'ecc-agent-skill-ls-all')) {
            $output = & (Join-Path $root "eccbin/$command.cmd") 2>&1
            $LASTEXITCODE | Should -Be 0
            $output -join "`n" | Should -Match '1 skill\(s\)'
        }
    }

    It 'exposes comment-based help for both commands' {
        (Get-Help (Join-Path $binRoot 'ecc-agent-skill-ls.ps1')).Synopsis |
            Should -Be "Lists Git-tracked skills in the current user's initialized ECC scope."
        (Get-Help (Join-Path $binRoot 'ecc-agent-skill-ls-all.ps1')).Synopsis |
            Should -Be 'Lists all Git-tracked agent skills in this ECC checkout.'
    }
}
