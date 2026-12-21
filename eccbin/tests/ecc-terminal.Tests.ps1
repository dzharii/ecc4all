#requires -Version 7.0

Describe 'ECC terminal-safe startup terminal selection' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        $repositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2
        $modulePath = Join-Path $repositoryRoot 'eccbin/lib-ecc-terminal.psm1'
        Import-Module -Name $modulePath -Force
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    BeforeEach {
        $PreviousTerminal = $env:TERMINAL
        if ($IsLinux) {
            $PreviousDisplay = $env:DISPLAY
            $PreviousWaylandDisplay = $env:WAYLAND_DISPLAY
            $env:DISPLAY = ':ecc-test'
            $env:WAYLAND_DISPLAY = $null
        }
        $Profile = Join-Path $TestDrive 'profile'
        New-EccDirectory $Profile
        Remove-Item -LiteralPath (Join-Path $Profile 'ecc.user.settings.ps1') -Force -ErrorAction SilentlyContinue
    }

    AfterEach {
        $env:TERMINAL = $PreviousTerminal
        if ($IsLinux) {
            $env:DISPLAY = $PreviousDisplay
            $env:WAYLAND_DISPLAY = $PreviousWaylandDisplay
        }
    }

    It 'uses an available platform-specific terminal and preserves spaces' {
        $platformKey = if ($IsWindows) {
            'ecc.startup.terminal.windows'
        }
        else {
            'ecc.startup.terminal.linux'
        }
        $terminalId = if ($IsWindows) { 'windows-terminal' } else { 'ghostty' }
        "@{ '$platformKey' = '$terminalId' }" |
            Set-Content -LiteralPath (Join-Path $Profile 'ecc.user.settings.ps1') -Encoding utf8

        $command = @('/path to/pwsh', '-File', '/path to/ecc-launch.ps1', 'argument with spaces')
        $resolver = {
            param($Id)
            if ($Id -eq $terminalId) {
                @{
                    Id = $terminalId
                    Platform = $(if ($IsWindows) { 'Windows' } else { 'Linux' })
                    Executable = '/terminal path/executable'
                }
            }
        }

        $parameters = @{
            UserProfilePath = $Profile
            WorkingDirectory = '/working directory'
            Command = $command
            TerminalResolver = $resolver
        }
        $plan = Get-EccTerminalPlan @parameters

        $plan.Kind | Should -Be 'Terminal'
        $plan.TerminalId | Should -Be $terminalId
        $plan.Executable | Should -Be '/terminal path/executable'
        $plan.Arguments | Should -Contain '/path to/pwsh'
        $plan.Arguments | Should -Contain 'argument with spaces'
        $plan.WorkingDirectory | Should -Be '/working directory'
    }

    It 'falls back from an unavailable explicit terminal to automatic discovery' {
        $platformKey = if ($IsWindows) {
            'ecc.startup.terminal.windows'
        }
        else {
            'ecc.startup.terminal.linux'
        }
        $requested = if ($IsWindows) { 'windows-terminal' } else { 'ghostty' }
        $fallback = if ($IsWindows) { 'pwsh-console' } else { 'xterm' }
        "@{ '$platformKey' = '$requested' }" |
            Set-Content -LiteralPath (Join-Path $Profile 'ecc.user.settings.ps1') -Encoding utf8

        $resolver = {
            param($Id)
            if ($Id -eq $fallback) {
                @{
                    Id = $fallback
                    Platform = $(if ($IsWindows) { 'Windows' } else { 'Linux' })
                    Executable = '/fallback terminal'
                }
            }
        }

        $parameters = @{
            UserProfilePath = $Profile
            WorkingDirectory = '/work'
            Command = @('pwsh')
            TerminalResolver = $resolver
        }
        $plan = Get-EccTerminalPlan @parameters

        $plan.TerminalId | Should -Be $fallback
        $plan.Warnings -join "`n" | Should -BeLike "*'$requested' is not installed*"
    }

    It 'uses the generic preference when the platform preference is auto' {
        $preferred = if ($IsWindows) { 'windows-terminal' } else { 'kitty' }
        "@{ 'ecc.startup.terminal.default' = '$preferred' }" |
            Set-Content -LiteralPath (Join-Path $Profile 'ecc.user.settings.ps1') -Encoding utf8

        $resolver = {
            param($Id)
            if ($Id -eq $preferred) {
                @{
                    Id = $preferred
                    Platform = $(if ($IsWindows) { 'Windows' } else { 'Linux' })
                    Executable = '/preferred terminal'
                }
            }
        }

        $parameters = @{
            UserProfilePath = $Profile
            WorkingDirectory = '/work'
            Command = @('pwsh')
            TerminalResolver = $resolver
        }
        (Get-EccTerminalPlan @parameters).TerminalId | Should -Be $preferred
    }

    It 'returns direct mode for none, relaunch false, or caller override' {
        @'
@{
    'ecc.startup.terminal.relaunch' = $false
}
'@ | Set-Content -LiteralPath (Join-Path $Profile 'ecc.user.settings.ps1') -Encoding utf8

        $parameters = @{
            UserProfilePath = $Profile
            WorkingDirectory = '/work'
            Command = @('pwsh')
        }
        (Get-EccTerminalPlan @parameters).Kind | Should -Be 'Direct'
        $parameters.DisableRelaunch = $true
        (Get-EccTerminalPlan @parameters).Kind | Should -Be 'Direct'
    }

    It 'reports unavailable rather than starting a process on headless Linux' -Skip:(-not $IsLinux) {
        $env:DISPLAY = $null
        $env:WAYLAND_DISPLAY = $null

        $parameters = @{
            UserProfilePath = $Profile
            WorkingDirectory = '/work'
            Command = @('pwsh')
        }
        $plan = Get-EccTerminalPlan @parameters

        $plan.Kind | Should -Be 'Unavailable'
        $plan.Reason | Should -Match 'No graphical Linux display'
    }

    It 'starts the plan through the injectable process boundary' {
        $capture = @{ Value = $null }
        $plan = @{
            Kind = 'Terminal'
            TerminalId = 'test'
            Executable = '/terminal'
            WorkingDirectory = '/work'
            Arguments = @('one', 'two')
            Warnings = @()
            Reason = 'test'
        }

        Start-EccTerminal -Plan $plan -ProcessStarter { param($Actual) $capture.Value = $Actual }

        $capture.Value.TerminalId | Should -Be 'test'
    }

    It 'quotes Windows console fallback arguments without losing spaces or quotes' {
        InModuleScope lib-ecc-terminal {
            ConvertTo-EccWindowsCommandLineArgument -Value 'plain' | Should -Be 'plain'
            ConvertTo-EccWindowsCommandLineArgument -Value 'path with spaces' |
                Should -Be '"path with spaces"'
            ConvertTo-EccWindowsCommandLineArgument -Value 'a"b' |
                Should -Be '"a\"b"'
        }
    }
}
