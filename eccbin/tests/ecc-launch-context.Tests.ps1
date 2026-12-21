#requires -Version 7.0

Describe 'ECC launcher placement and launch context' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        $RepositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2
        $sysInfoModule = Join-Path $RepositoryRoot 'eccbin\lib-ecc-sysinfo.psm1'
        Import-Module -Name $sysInfoModule -Force
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    AfterEach {
        Remove-Item Env:\ECC_LAUNCH_DIRECTORY -ErrorAction SilentlyContinue
        Remove-Item Env:\ECC_INVOCATION_DIRECTORY -ErrorAction SilentlyContinue
        Remove-Item Env:\HC_TERMINAL_ID -ErrorAction SilentlyContinue
    }

    BeforeEach {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    It 'keeps only the CMD launcher at the repository root' {
        Test-Path -LiteralPath (Join-Path $RepositoryRoot 'ecc.ps1') | Should -BeFalse
        Test-EccFilePath (Join-Path $RepositoryRoot 'eccbin\ecc.ps1') | Should -BeTrue
        Test-EccFilePath (Join-Path $RepositoryRoot 'eccbin\ecc-launch.ps1') | Should -BeTrue
    }

    It 'captures launch context before delegating to the terminal broker' {
        $launcher = Read-EccTextFile (Join-Path $RepositoryRoot 'ecc.cmd')

        $captureIndex = $launcher.IndexOf('set "ECC_INVOCATION_DIRECTORY=%CD%"')
        $terminalIndex = $launcher.IndexOf('-File "%ECC_ROOT%eccbin\ecc-launch.ps1"')

        $captureIndex | Should -BeGreaterThan -1
        $terminalIndex | Should -BeGreaterThan $captureIndex
        $launcher | Should -Not -Match 'set "ECC_LAUNCH_DIRECTORY=%CD%"'
        $launcher | Should -Not -Match 'wt new-tab'
        $launcher | Should -Not -Match 'pwsh -NoLogo -NoExit'
        $launcher | Should -Match 'eccbin\\ecc-launch\.ps1'
    }

    It 'keeps NoExit in the new terminal and not the original launcher' {
        $linuxLauncher = Read-EccTextFile (Join-Path $RepositoryRoot 'ecc')
        $broker = Read-EccTextFile (Join-Path $RepositoryRoot 'eccbin\ecc-launch.ps1')

        $linuxLauncher | Should -Not -Match 'exec pwsh.*-NoExit'
        $broker | Should -Match "'-NoExit'"
    }

    It 'includes sparse documented settings in newly copied starter profiles' {
        $profile = Join-Path $TestDrive 'starter-profile'
        $current = Join-Path $profile 'ecc.user.settings.ps1'
        $template = Join-Path $RepositoryRoot 'user\template-user-home\ecc.user.settings.ps1'

        Test-EccFilePath $template | Should -BeTrue
        Import-Module -Name (Join-Path $RepositoryRoot 'eccbin\lib-ecc-bootstrap-templates.psm1') -Force
        Get-EccUserHomeTemplateManifest | Should -Contain 'ecc.user.settings.ps1'
        Copy-EccUserHomeTemplate -TemplateRoot (Join-Path $RepositoryRoot 'user/template-user-home') -DestinationRoot $profile | Out-Null
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        Test-EccFilePath $current | Should -BeTrue
        Read-EccTextFile $current | Should -Be (Read-EccTextFile $template)
    }

    It 'resolves launch context before bootstrap and removes temporary invocation state' {
        $startup = Read-EccTextFile (Join-Path $RepositoryRoot 'eccbin\ecc.ps1')

        $resolutionIndex = $startup.IndexOf('Set-EccResolvedLaunchContext -RepositoryRoot $repositoryRoot')
        $startupScriptIndex = $startup.IndexOf('$startupScript = Join-EccPath')

        $resolutionIndex | Should -BeGreaterThan -1
        $startupScriptIndex | Should -BeGreaterThan $resolutionIndex
        $startup | Should -Match 'Resolve-EccLaunchDirectory'
        $startup | Should -Match 'Remove-Item Env:\\ECC_INVOCATION_DIRECTORY'
    }

    It 'uses the invocation directory for a first launch' {
        $invocation = Join-Path $TestDrive 'task'
        $userProfile = Join-Path $TestDrive 'ecc-user'

        $arguments = @{
            InvocationDirectory = $invocation
            InheritedLaunchDirectory = $null
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $invocation)
        $result.Source | Should -Be 'Invocation'
    }

    It 'uses the user workspace when no earlier launch context exists' {
        $userProfile = Join-Path $TestDrive 'ecc-user'

        $arguments = @{
            InvocationDirectory = $userProfile
            InheritedLaunchDirectory = $null
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $userProfile)
        $result.Source | Should -Be 'Invocation'
    }

    It 'preserves inherited task context when nested ECC starts from the user workspace' {
        $userProfile = Join-Path $TestDrive 'ecc-user'
        $originalTask = Join-Path $TestDrive 'original task'

        $arguments = @{
            InvocationDirectory = $userProfile
            InheritedLaunchDirectory = $originalTask
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $originalTask)
        $result.Source | Should -Be 'Inherited'
    }

    It 'preserves an inherited user-workspace context when both paths are equivalent' {
        $userProfile = Join-Path $TestDrive 'ecc-user'
        $invocationVariant = $(if ($IsWindows) { $userProfile.ToUpperInvariant() } else { $userProfile }) + [IO.Path]::DirectorySeparatorChar

        $arguments = @{
            InvocationDirectory = $invocationVariant
            InheritedLaunchDirectory = $userProfile
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $userProfile)
        $result.Source | Should -Be 'Inherited'
    }

    It 'uses a new non-user directory after an intentional directory change' {
        $userProfile = Join-Path $TestDrive 'ecc-user'
        $originalTask = Join-Path $TestDrive 'original'
        $newTask = Join-Path $TestDrive 'new task'

        $arguments = @{
            InvocationDirectory = $newTask
            InheritedLaunchDirectory = $originalTask
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $newTask)
        $result.Source | Should -Be 'Invocation'
    }

    It 'falls back to a usable inherited path when invocation context is malformed' {
        $userProfile = Join-Path $TestDrive 'ecc-user'
        $originalTask = Join-Path $TestDrive 'original'

        $arguments = @{
            InvocationDirectory = 'relative\invocation'
            InheritedLaunchDirectory = $originalTask
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $originalTask)
        $result.Source | Should -Be 'Inherited'
        $result.InvocationError | Should -Match 'absolute'
    }

    It 'uses invocation context when inherited context is malformed' {
        $userProfile = Join-Path $TestDrive 'ecc-user'

        $arguments = @{
            InvocationDirectory = $userProfile
            InheritedLaunchDirectory = 'relative\inherited'
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -Be (Get-EccFullPath $userProfile)
        $result.Source | Should -Be 'Invocation'
        $result.InheritedError | Should -Match 'absolute'
    }

    It 'leaves launch context unavailable when neither value is usable' {
        $userProfile = Join-Path $TestDrive 'ecc-user'

        $arguments = @{
            InvocationDirectory = 'relative\invocation'
            InheritedLaunchDirectory = 'relative\inherited'
            UserProfilePath = $userProfile
        }
        $result = Resolve-EccLaunchDirectory @arguments

        $result.Path | Should -BeNullOrEmpty
        $result.Source | Should -Be 'Unavailable'
    }

    It 'normalizes and reports a present launch directory' {
        $path = Join-Path $TestDrive 'folder with spaces'
        New-EccDirectory $path
        $env:ECC_LAUNCH_DIRECTORY = $path

        $context = Get-EccLaunchContext

        $context.RawValue | Should -Be $path
        $context.Path | Should -Be (Get-EccFullPath $path)
        $context.Exists | Should -BeTrue
        $context.Error | Should -BeNullOrEmpty
    }

    It 'reports missing and absent launch directories without throwing' {
        $env:ECC_LAUNCH_DIRECTORY = Join-Path $TestDrive 'missing'
        $missing = Get-EccLaunchContext
        Remove-Item Env:\ECC_LAUNCH_DIRECTORY
        $absent = Get-EccLaunchContext

        $missing.Exists | Should -BeFalse
        $missing.Error | Should -BeNullOrEmpty
        $absent.Path | Should -BeNullOrEmpty
        $absent.Exists | Should -BeFalse
        $absent.Error | Should -BeNullOrEmpty
    }

    It 'keeps a filesystem root as a root path' {
        $root = Get-EccPathRoot $TestDrive
        $env:ECC_LAUNCH_DIRECTORY = $root

        (Get-EccLaunchContext).Path | Should -Be $root
    }

    It 'treats malformed relative context as non-fatal metadata' {
        $env:ECC_LAUNCH_DIRECTORY = 'relative\folder'

        $context = Get-EccLaunchContext

        $context.Path | Should -BeNullOrEmpty
        $context.Exists | Should -BeFalse
        $context.Error | Should -Match 'absolute'
    }

    It 'renders the launch context section in whoami output' {
        $path = Join-Path $TestDrive 'whoami launch'
        New-EccDirectory $path
        $env:ECC_LAUNCH_DIRECTORY = $path

        $output = & (Join-Path $RepositoryRoot 'eccbin\ecc-sys-user-whoami.ps1') | Out-String

        $output | Should -Match '## ECC launch context'
        $output | Should -Match (ConvertTo-EccRegexLiteral $path)
        $output | Should -Match 'agentic instruction files'
        $output | Should -Match 'including `AGENTS\.md`'
        $output | Should -Match 'take precedence over general ECC user and topic guidance'
        $output | Should -Match 'does not grant permission for broader inspection'
    }

    It 'marks current-terminal launches and suppresses the provider overlay' {
        $broker = Read-EccTextFile (Join-Path $RepositoryRoot 'eccbin\ecc-launch.ps1')

        $broker | Should -Match "ECC_LAUNCHED_IN_CURRENT_TERMINAL\s*=\s*'1'"
        $broker | Should -Match 'Remove-Item Env:\\ECC_LAUNCHED_IN_CURRENT_TERMINAL'

        foreach ($launcherName in @(
            'vibe-copilot-cli.ps1'
            'vibe-codex-cli.ps1'
            'vibe-antigravity-cli.ps1'
        )) {
            $launcher = Read-EccTextFile (
                Join-Path $RepositoryRoot "user\template-user-home\$launcherName"
            )

            $launcher | Should -Match "ECC_LAUNCHED_IN_CURRENT_TERMINAL\s+-ine\s+'1'"
            $launcher | Should -Match 'terminal-border animation will not start'
        }
    }

    It 'reports Herdr guidance only when a Herdr terminal address is present' {
        $environment = Get-EccEnvironmentDetails
        $environment.HerdrTerminalId | Should -BeNullOrEmpty

        $env:HC_TERMINAL_ID = 'terminal:test-address'
        $environment = Get-EccEnvironmentDetails
        $output = & (Join-Path $RepositoryRoot 'eccbin\ecc-sys-user-whoami.ps1') | Out-String

        $environment.HerdrTerminalId | Should -BeExactly 'terminal:test-address'
        $output | Should -Match 'Terminal host:\*\* Herdr'
        $output | Should -Match 'herdr-app --skill'
        $output | Should -Match 'hc --skill'
        $output | Should -Match 'ecc --here'
    }

    It 'prompts new sessions to load task-local launch instructions with bounded precedence' {
        foreach ($launcherName in @(
            'vibe-copilot-cli.ps1'
            'vibe-codex-cli.ps1'
            'vibe-antigravity-cli.ps1'
        )) {
            $templateVibe = Get-Content -LiteralPath (
                Join-Path $RepositoryRoot "user\template-user-home\$launcherName"
            ) -Raw

            $templateVibe | Should -Match 'ECC_LAUNCH_DIRECTORY'
            $templateVibe | Should -Match 'recognized instruction files'
            $templateVibe | Should -Match 'including AGENTS\.md'
            $templateVibe | Should -Match 'Task-local instructions take precedence'
            $templateVibe | Should -Match 'do not infer work or grant broader access'
        }
    }

    It 'does not prompt new sessions to inventory or health-check MCPs' {
        foreach ($launcherName in @(
            'vibe-copilot-cli.ps1'
            'vibe-codex-cli.ps1'
            'vibe-antigravity-cli.ps1'
        )) {
            $templateVibe = Get-Content -LiteralPath (
                Join-Path $RepositoryRoot "user\template-user-home\$launcherName"
            ) -Raw

            $templateVibe | Should -Not -Match 'identify the currently available MCP capabilities'
            $templateVibe | Should -Not -Match 'report and list all available MCPs'
            $templateVibe | Should -Not -Match 'MCP health checks'
        }
    }
}
