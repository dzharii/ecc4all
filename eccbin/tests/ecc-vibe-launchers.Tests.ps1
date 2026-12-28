#requires -Version 7.0

Describe 'ECC provider vibe launchers' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        $repositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2

        function New-EccVibeTestCheckout {
            param(
                [Parameter(Mandatory)]
                [string] $RepositoryRoot,
                [string] $SourceProfile = 'template-user-home'
            )

            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString())
            $profile = Join-Path $root 'user/tester'
            $eccBin = Join-Path $root 'eccbin'
            $homePath = Join-Path $root 'home'
            $skill = Join-Path $root 'skills/launcher-test-skill'
            $bin = Join-Path $root 'bin'
            $playwright = Join-Path $root 'mcp/playwright'

            New-EccDirectory $profile
            New-EccDirectory $eccBin
            New-EccDirectory $homePath
            New-EccDirectory $skill
            New-EccDirectory $bin
            New-EccDirectory $playwright
            Copy-Item -LiteralPath @(
                (Join-Path $RepositoryRoot 'eccbin/lib-ecc-std.psm1')
                (Join-Path $RepositoryRoot 'eccbin/lib-ecc-settings.psm1')
                (Join-Path $RepositoryRoot 'eccbin/lib-telemetry-logging-vibelog.psm1')
                (Join-Path $RepositoryRoot 'eccbin/lib-ecc-topics.psm1')
                (Join-Path $RepositoryRoot 'eccbin/lib-ecc-skills.psm1')
                (Join-Path $RepositoryRoot 'eccbin/lib-ecc-codex-skills.psm1')
                (Join-Path $RepositoryRoot 'eccbin/lib-ecc-agent-model.psm1')
            ) -Destination $eccBin
            Copy-Item -LiteralPath @(
                (Join-Path $RepositoryRoot "user/$SourceProfile/vibe-copilot-cli.ps1")
                (Join-Path $RepositoryRoot "user/$SourceProfile/vibe-codex-cli.ps1")
                (Join-Path $RepositoryRoot "user/$SourceProfile/vibe-antigravity-cli.ps1")
            ) -Destination $profile
            Copy-Item -LiteralPath @(
                (Join-Path $RepositoryRoot 'mcp/playwright/PlaywrightMcpEcc.psm1')
                (Join-Path $RepositoryRoot 'mcp/playwright/PlaywrightMcpLauncher.psm1')
                (Join-Path $RepositoryRoot 'mcp/playwright/PlaywrightMcpPool.psm1')
            ) -Destination $playwright
            Set-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Value @'
---
name: launcher-test-skill
description: Test launcher skill discovery.
---
'@ -Encoding utf8

            $fakeCommand = @'
#!/usr/bin/env sh
printf '%s\n' "$@" > "$ECC_TEST_ARGUMENTS"
printf '%s\n' "$#" > "$ECC_TEST_ARGUMENTS.count"
printf '%s\n' "${COPILOT_SKILLS_DIRS-}" > "$ECC_TEST_SKILLS"
exit "${ECC_TEST_EXIT_CODE:-0}"
'@
            foreach ($commandName in @('copilot', 'codex', 'agy')) {
                $commandPath = Join-Path $bin $commandName
                $fakeCommand | Set-Content -LiteralPath $commandPath -Encoding ascii
                & chmod +x -- $commandPath
            }

            return @{
                Root = $root
                Home = $homePath
                Bin = $bin
            }
        }

        function Get-EccVibeTestInitialPrompt {
            param([string] $Launcher)

            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile(
                $Launcher, [ref] $tokens, [ref] $parseErrors
            )
            $parseErrors.Count | Should -Be 0
            $prompt = $ast.Find({
                param($node)
                $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $node.StringConstantType -eq 'SingleQuotedHereString'
            }, $true)
            return $prompt.Value
        }

        function Invoke-EccVibeTestLauncher {
            param(
                [string] $Launcher,
                [string] $CommandName,
                [string] $ArgumentRecord,
                [string] $SkillsRecord = (Join-Path $TestDrive "$CommandName-skills.txt"),
                [string] $Checkout,
                [string] $HomePath,
                [string] $Workspace = $Checkout,
                [string[]] $LauncherArguments = @(),
                [int] $ExpectedExitCode = 0
            )

            $oldPath = $env:PATH
            $oldHome = $env:HOME
            $oldArguments = $env:ECC_TEST_ARGUMENTS
            $oldSkills = $env:ECC_TEST_SKILLS
            $oldExitCode = $env:ECC_TEST_EXIT_CODE
            try {
                $env:PATH = (Join-Path $Checkout 'bin') + [IO.Path]::PathSeparator + $oldPath
                $env:HOME = $HomePath
                $env:ECC_TEST_ARGUMENTS = $ArgumentRecord
                $env:ECC_TEST_SKILLS = $SkillsRecord
                $env:ECC_TEST_EXIT_CODE = [string] $ExpectedExitCode

                Push-Location -LiteralPath $Workspace
                try {
                    & pwsh -NoLogo -NoProfile -File $Launcher @LauncherArguments 2>&1 | Out-Null
                    $LASTEXITCODE | Should -Be $ExpectedExitCode
                }
                finally {
                    Pop-Location
                }
            }
            finally {
                $env:PATH = $oldPath
                $env:HOME = $oldHome
                $env:ECC_TEST_ARGUMENTS = $oldArguments
                $env:ECC_TEST_SKILLS = $oldSkills
                $env:ECC_TEST_EXIT_CODE = $oldExitCode
            }
        }
    }

    BeforeEach {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    It 'uses Copilot as the editable default selector' {
        $selector = Read-EccTextFile (Join-Path $repositoryRoot 'user/template-user-home/vibe.ps1')

        $selector | Should -Match 'vibe-copilot-cli\.ps1'
        $selector | Should -Match 'vibe-codex-cli\.ps1'
        $selector | Should -Match 'vibe-antigravity-cli\.ps1'
        $selector | Should -Match '& \$providerLauncher @args'
        $selector | Should -Match 'exit \$LASTEXITCODE'
    }

    It 'keeps provider command lookup and arguments fixed' {
        foreach ($provider in @(
            @{ Name = 'copilot'; File = 'vibe-copilot-cli.ps1' },
            @{ Name = 'codex'; File = 'vibe-codex-cli.ps1' }
            @{ Name = 'agy'; File = 'vibe-antigravity-cli.ps1' }
        )) {
            $launcher = Read-EccTextFile (
                Join-Path $repositoryRoot "user/template-user-home/$($provider.File)"
            )

            $launcher | Should -Match "Find-EccCommand -Name '$($provider.Name)'"
            if ($provider.Name -eq 'agy') {
                $launcher | Should -Match '\$agentArguments \+= ''--dangerously-skip-permissions'''
                $launcher | Should -Match 'https://antigravity\.google/download/#antigravity-cli'
            }
            else {
                $launcher | Should -Match '\$agentArguments \+= ''--yolo'''
            }
            $launcher | Should -Match '& \$agentCommand @agentArguments'
        }
    }

    It 'wires provider-specific model launch arguments without changing defaults' {
        foreach ($provider in @('copilot', 'codex', 'antigravity')) {
            $launcher = Read-EccTextFile (
                Join-Path $repositoryRoot "user/template-user-home/vibe-$provider-cli.ps1"
            )

            $launcher | Should -Match 'lib-ecc-agent-model\.psm1'
            $launcher | Should -Match "Get-EccAgentModelLaunchPlan -Provider $(
                (Get-Culture).TextInfo.ToTitleCase($provider)
            )"
            $launcher | Should -Match '\$modelPlan\.Arguments'
            $launcher | Should -Match "modelName\s*=\s*''"
            $launcher | Should -Match "updated\s*=\s*''"
        }
    }

    It 'copies template provider launchers unchanged into new profiles' {
        Import-Module (Join-Path $repositoryRoot 'eccbin/lib-ecc-bootstrap-templates.psm1') -Force
        $profile = Join-Path $TestDrive 'starter-launchers'
        Copy-EccUserHomeTemplate -TemplateRoot (Join-Path $repositoryRoot 'user/template-user-home') -DestinationRoot $profile | Out-Null
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        foreach ($file in @(
            'vibe.ps1'
            'vibe-copilot-cli.ps1'
            'vibe-codex-cli.ps1'
            'vibe-antigravity-cli.ps1'
        )) {
            $copied = Read-EccTextFile (Join-Path $profile $file)
            $template = Read-EccTextFile (
                Join-Path $repositoryRoot "user/template-user-home/$file"
            )

            $copied | Should -Be $template
        }
    }

    It 'includes provider launchers in the starter manifest' {
        Import-Module (
            Join-Path $repositoryRoot 'eccbin/lib-ecc-bootstrap-templates.psm1'
        ) -Force

        $manifest = @(Get-EccUserHomeTemplateManifest)
        $manifest | Should -Contain 'vibe-copilot-cli.ps1'
        $manifest | Should -Contain 'vibe-codex-cli.ps1'
        $manifest | Should -Contain 'vibe-antigravity-cli.ps1'
    }

    It 'forwards selector arguments and exit code' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $directory = Join-Path $TestDrive 'selector'
        New-EccDirectory $directory
        Copy-Item -LiteralPath (Join-Path $repositoryRoot 'user/template-user-home/vibe.ps1') -Destination $directory
        @'
Set-Content -LiteralPath $env:ECC_TEST_SELECTOR_ARGS -Value ($args -join '|') -Encoding utf8
exit 23
'@ | Set-Content -LiteralPath (Join-Path $directory 'vibe-copilot-cli.ps1') -Encoding utf8

        $argumentRecord = Join-Path $TestDrive 'selector-arguments.txt'
        $oldRecord = $env:ECC_TEST_SELECTOR_ARGS
        try {
            $env:ECC_TEST_SELECTOR_ARGS = $argumentRecord
            & pwsh -NoLogo -NoProfile -File (Join-Path $directory 'vibe.ps1') one two
            $LASTEXITCODE | Should -Be 23
            Read-EccTextFile $argumentRecord | Should -Be "one|two`n"
        }
        finally {
            $env:ECC_TEST_SELECTOR_ARGS = $oldRecord
        }
    }

    It 'launches Copilot from <Profile> with an intact interactive prompt and skill roots' -ForEach @(
        @{ Profile = 'template-user-home' }
    ) -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot -SourceProfile $Profile
        $argumentRecord = Join-Path $TestDrive 'copilot-arguments.txt'
        $skillsRecord = Join-Path $TestDrive 'copilot-skills.txt'
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-copilot-cli.ps1'

        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'copilot'
            ArgumentRecord = $argumentRecord
            SkillsRecord = $skillsRecord
            Checkout = $checkout.Root
            HomePath = $checkout.Home
        }
        Invoke-EccVibeTestLauncher @invokeArguments

        $prompt = Get-EccVibeTestInitialPrompt -Launcher $launcher
        $record = Read-EccTextFile $argumentRecord
        $record.StartsWith("--yolo`n", [StringComparison]::Ordinal) | Should -BeTrue
        $record.EndsWith("--interactive`n$prompt`n", [StringComparison]::Ordinal) | Should -BeTrue
        Read-EccTextFile $skillsRecord |
            Should -Match (ConvertTo-EccRegexLiteral (Join-Path $checkout.Root 'skills'))
    }

    It 'launches Codex from <Profile> with an intact positional prompt and managed skill links' -ForEach @(
        @{ Profile = 'template-user-home' }
    ) -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot -SourceProfile $Profile
        $argumentRecord = Join-Path $TestDrive 'codex-arguments.txt'
        $workspace = Join-Path $TestDrive 'external-workspace'
        New-EccDirectory $workspace
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-codex-cli.ps1'

        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'codex'
            ArgumentRecord = $argumentRecord
            Checkout = $checkout.Root
            HomePath = $checkout.Home
            Workspace = $workspace
        }
        Invoke-EccVibeTestLauncher @invokeArguments

        $prompt = Get-EccVibeTestInitialPrompt -Launcher $launcher
        Read-EccTextFile $argumentRecord | Should -Be "--yolo`n$prompt`n"
        [int](Read-EccTextFile "$argumentRecord.count") | Should -Be 2
        $link = Join-Path $checkout.Root 'user/tester/.agents/skills/launcher-test-skill'
        (Get-Item -LiteralPath $link -Force).LinkType | Should -Be 'SymbolicLink'
    }

    It 'launches Antigravity from <Profile> with an intact interactive prompt and managed skill links' -ForEach @(
        @{ Profile = 'template-user-home' }
    ) -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot -SourceProfile $Profile
        $argumentRecord = Join-Path $TestDrive 'antigravity-arguments.txt'
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-antigravity-cli.ps1'

        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'agy'
            ArgumentRecord = $argumentRecord
            Checkout = $checkout.Root
            HomePath = $checkout.Home
        }
        Invoke-EccVibeTestLauncher @invokeArguments

        $prompt = Get-EccVibeTestInitialPrompt -Launcher $launcher
        Read-EccTextFile $argumentRecord |
            Should -Be "--dangerously-skip-permissions`n--prompt-interactive`n$prompt`n"
        [int](Read-EccTextFile "$argumentRecord.count") | Should -Be 3
        $manifestPath = Join-Path $checkout.Root 'user/tester/.agents/skills.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        @($manifest.entries).Count | Should -Be 1
        @($manifest.entries[0].include_only) | Should -Contain 'launcher-test-skill'
    }

    It 'launches Copilot from <Profile> in interactive resume mode without the initial prompt' -ForEach @(
        @{ Profile = 'template-user-home' }
    ) -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot -SourceProfile $Profile
        $argumentRecord = Join-Path $TestDrive 'copilot-resume-arguments.txt'
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-copilot-cli.ps1'

        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'copilot'
            ArgumentRecord = $argumentRecord
            Checkout = $checkout.Root
            HomePath = $checkout.Home
            LauncherArguments = @('-Resume')
        }
        Invoke-EccVibeTestLauncher @invokeArguments

        $record = Read-EccTextFile $argumentRecord
        $record.StartsWith("--yolo`n", [StringComparison]::Ordinal) | Should -BeTrue
        $record.EndsWith("--resume`n", [StringComparison]::Ordinal) | Should -BeTrue
        $record | Should -Not -Match '--interactive'
        $record | Should -Not -Match 'reply ACK'
    }

    It 'launches Codex from <Profile> in interactive resume mode without the initial prompt' -ForEach @(
        @{ Profile = 'template-user-home' }
    ) -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot -SourceProfile $Profile
        $argumentRecord = Join-Path $TestDrive 'codex-resume-arguments.txt'
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-codex-cli.ps1'

        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'codex'
            ArgumentRecord = $argumentRecord
            Checkout = $checkout.Root
            HomePath = $checkout.Home
            LauncherArguments = @('-Resume')
        }
        Invoke-EccVibeTestLauncher @invokeArguments

        Read-EccTextFile $argumentRecord | Should -Be "--yolo`nresume`n"
        [int](Read-EccTextFile "$argumentRecord.count") | Should -Be 2
    }

    It 'launches Antigravity from <Profile> in interactive resume mode without the initial prompt' -ForEach @(
        @{ Profile = 'template-user-home' }
    ) -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot -SourceProfile $Profile
        $argumentRecord = Join-Path $TestDrive 'antigravity-resume-arguments.txt'
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-antigravity-cli.ps1'

        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'agy'
            ArgumentRecord = $argumentRecord
            Checkout = $checkout.Root
            HomePath = $checkout.Home
            LauncherArguments = @('-Resume')
        }
        Invoke-EccVibeTestLauncher @invokeArguments

        Read-EccTextFile $argumentRecord | Should -Be "--dangerously-skip-permissions`nagentview`n"
        [int](Read-EccTextFile "$argumentRecord.count") | Should -Be 2
    }

    It 'adds isolated Playwright launch configuration only when enabled' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot
        $runtime = Join-Path $TestDrive 'enabled-playwright-runtime'
        @"
@{
    'ecc.mcp.playwright.enabled' = `$true
    'ecc.mcp.playwright.profile.mode' = 'isolated'
    'ecc.mcp.playwright.runtime.root' = '$($runtime.Replace("'", "''"))'
}
"@ | Set-Content -LiteralPath (Join-Path $checkout.Root 'user/tester/ecc.user.settings.ps1') -Encoding utf8

        foreach ($provider in @('copilot', 'codex')) {
            $argumentRecord = Join-Path $TestDrive "$provider-enabled-arguments.txt"
            $launcher = Join-Path $checkout.Root "user/tester/vibe-$provider-cli.ps1"
            $invokeArguments = @{
                Launcher = $launcher
                CommandName = $provider
                ArgumentRecord = $argumentRecord
                Checkout = $checkout.Root
                HomePath = $checkout.Home
            }
            Invoke-EccVibeTestLauncher @invokeArguments
            $arguments = @(Get-Content -LiteralPath $argumentRecord)
            $arguments[0] | Should -Be '--yolo'
            if ($provider -eq 'copilot') {
                $arguments | Should -Contain '--additional-mcp-config'
            }
            else {
                $arguments | Should -Contain 'mcp_servers.ecc_playwright.args=[]'
            }
        }
    }

    It 'preserves the provider process exit code' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-copilot-cli.ps1'
        $invokeArguments = @{
            Launcher = $launcher
            CommandName = 'copilot'
            ArgumentRecord = (Join-Path $TestDrive 'exit-arguments.txt')
            Checkout = $checkout.Root
            HomePath = $checkout.Home
            ExpectedExitCode = 17
        }

        Invoke-EccVibeTestLauncher @invokeArguments
    }

    It 'fails clearly when the fixed provider command is missing' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot
        Remove-Item -LiteralPath (Join-Path $checkout.Bin 'codex') -Force
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-codex-cli.ps1'
        $oldPath = $env:PATH
        $oldHomePath = $env:HOME
        try {
            $env:PATH = $PSHOME + [IO.Path]::PathSeparator + '/usr/bin:/bin'
            $env:HOME = $checkout.Home
            $output = & pwsh -NoLogo -NoProfile -File $launcher 2>&1 | Out-String

            $LASTEXITCODE | Should -Not -Be 0
            $output | Should -Match "Agent command 'codex' was not found"
        }
        finally {
            $env:PATH = $oldPath
            $env:HOME = $oldHomePath
        }
    }

    It 'points to installation documentation when Antigravity is missing' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $checkout = New-EccVibeTestCheckout -RepositoryRoot $repositoryRoot
        Remove-Item -LiteralPath (Join-Path $checkout.Bin 'agy') -Force
        $launcher = Join-Path $checkout.Root 'user/tester/vibe-antigravity-cli.ps1'
        $oldPath = $env:PATH
        $oldHomePath = $env:HOME
        try {
            $env:PATH = $PSHOME + [IO.Path]::PathSeparator + '/usr/bin:/bin'
            $env:HOME = $checkout.Home
            $output = & pwsh -NoLogo -NoProfile -File $launcher 2>&1 | Out-String

            $LASTEXITCODE | Should -Not -Be 0
            $output | Should -Match "Agent command 'agy' was not found"
            $output | Should -Match 'https://antigravity\.google/download/#antigravity-cli'
        }
        finally {
            $env:PATH = $oldPath
            $env:HOME = $oldHomePath
        }
    }
}
