#requires -Version 7.0

Describe 'Linux ecc launchers' -Skip:(-not $IsLinux) {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
        $repository = Get-EccParentPath $PSScriptRoot -Levels 2
        $checkout = Join-Path $TestDrive 'checkout with spaces'
        New-EccDirectory $checkout
        foreach ($name in 'ecc', 'add-ecc-to-user-path', 'check-software-requirements', 'eccbin', 'user/template-user-home') {
            $destination = Join-Path $checkout $name
            New-EccDirectory (Get-EccParentPath $destination)
            Copy-Item -LiteralPath (Join-Path $repository $name) -Destination $destination -Recurse
        }
        $task = Join-Path $TestDrive 'task directory'
        $homeDir = Join-Path $TestDrive 'home directory'
        New-EccDirectory $task
        New-EccDirectory $homeDir
        $launcher = Join-Path $checkout 'ecc'
        $installer = Join-Path $checkout 'add-ecc-to-user-path'
        $oldAlias = $env:ECC_USER_ALIAS
        $oldHome = $env:HOME
        $oldPath = $env:PATH
        $env:HOME = $homeDir
        $env:PATH = $PSHOME + [IO.Path]::PathSeparator + '/usr/bin:/bin'
    }

    AfterAll {
        $env:ECC_USER_ALIAS = $oldAlias
        $env:HOME = $oldHome
        $env:PATH = $oldPath
    }

    It 'initializes separate profiles and keeps existing data on relaunch' {
        Push-Location -LiteralPath $task
        try {
            foreach ($alias in 'first-user', 'second-user') {
                $env:ECC_USER_ALIAS = $alias
                $output = & $launcher --no-interactive 2>&1 | Out-String
                $LASTEXITCODE | Should -Be 0 -Because $output
                $profile = Join-Path $checkout "user/$alias"
                $output | Should -Match (ConvertTo-EccRegexLiteral $profile)
                Test-Path -LiteralPath (Join-Path $profile '.gitignore') | Should -BeTrue
                Test-EccFilePath (Join-Path $profile 'on-after-ecc-init.ps1') | Should -BeTrue
                Get-Command -Name (Join-Path $profile 'vibe') -CommandType Application |
                    Should -Not -BeNullOrEmpty
                & stat -c '%a' -- $profile | Should -Be '700'
            }
            $env:ECC_USER_ALIAS = 'first-user'
            $personal = Join-Path $checkout 'user/first-user/AGENTS.md'
            Set-Content -LiteralPath $personal 'Local customization'
            $output = & $launcher --no-interactive 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            $output | Should -Not -Match 'Your personal ECC workspace has not been set up yet'
            (Read-EccTextFile $personal).TrimEnd() | Should -Be 'Local customization'
        }
        finally { Pop-Location }
    }

    It 'confirms before creating a missing profile and skips it on no' {
        $env:ECC_USER_ALIAS = 'prompt-user'
        $profile = Join-Path $checkout 'user/prompt-user'
        $hookMarker = Join-Path $TestDrive 'unexpected prompt-user hook'
        $templateHook = Join-Path $checkout 'user/template-user-home/on-after-ecc-init.ps1'
        "New-Item -ItemType File -Path '$hookMarker' -Force | Out-Null" |
            Add-Content -LiteralPath $templateHook
        $output = 'n' | & $launcher --here 2>&1 |
            Out-String

        $LASTEXITCODE | Should -Be 0 -Because $output
        $output | Should -Match 'Your personal ECC workspace has not been set up yet'
        $output | Should -Match 'user[/\\]prompt-user'
        $output | Should -Match 'Create your personal workspace now\? \[Y/n\]'
        $output | Should -Match 'Workspace creation skipped'
        $output | Should -Match 'ECC startup stopped'
        $output | Should -Not -Match 'ECC session is ready'
        Test-Path -LiteralPath $profile | Should -BeFalse
        Test-Path -LiteralPath $hookMarker | Should -BeFalse
    }

    It 'creates a missing profile when confirmation defaults to yes' {
        $env:ECC_USER_ALIAS = 'default-yes-user'
        $profile = Join-Path $checkout 'user/default-yes-user'
        $startupScript = Join-Path $checkout 'eccbin/ecc-sys-user-init-welcome.ps1'
        $output = '' | & pwsh -NoLogo -NoProfile -File $startupScript -RepositoryRoot $checkout 2>&1 |
            Out-String

        $LASTEXITCODE | Should -Be 0 -Because $output
        $output | Should -Match 'Created workspace with'
        Test-EccFilePath (Join-Path $profile 'AGENTS.md') | Should -BeTrue
    }

    It 'rejects aliases that collide with the template or escape the user tree' {
        foreach ($alias in 'template-user-home', '../outside') {
            $env:ECC_USER_ALIAS = $alias
            $output = & $launcher --no-interactive 2>&1 | Out-String
            $LASTEXITCODE | Should -Not -Be 0
            $output | Should -Match 'Invalid or reserved ecc user alias'
        }
    }

    It 'launches a configured terminal with new-terminal state and exits the original launcher' {
        $terminalBin = Join-Path $TestDrive 'terminal bin'
        New-EccDirectory $terminalBin
        $fakeGhostty = Join-Path $terminalBin 'ghostty'
        @'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$ECC_TEST_TERMINAL_ARGUMENTS"
printf '%s' "$ECC_STARTED_IN_NEW_TERMINAL" > "$ECC_TEST_TERMINAL_MARKER"
readlink /proc/$$/fd/0 /proc/$$/fd/1 /proc/$$/fd/2 > "$ECC_TEST_TERMINAL_STDIO"
ps -o sid= -p $$ > "$ECC_TEST_TERMINAL_SESSION"
'@ | Set-Content -LiteralPath $fakeGhostty -Encoding ascii
        & chmod +x -- $fakeGhostty
        $LASTEXITCODE | Should -Be 0

        $oldAlias = $env:ECC_USER_ALIAS
        $oldPath = $env:PATH
        $oldDisplay = $env:DISPLAY
        $oldWayland = $env:WAYLAND_DISPLAY
        $oldArguments = $env:ECC_TEST_TERMINAL_ARGUMENTS
        $oldMarker = $env:ECC_TEST_TERMINAL_MARKER
        $oldStdio = $env:ECC_TEST_TERMINAL_STDIO
        $oldSession = $env:ECC_TEST_TERMINAL_SESSION
        $oldParentSession = $env:ECC_TEST_PARENT_SESSION
        try {
            $env:ECC_USER_ALIAS = 'terminal-user'
            $env:PATH = $terminalBin + [IO.Path]::PathSeparator + $oldPath
            $env:DISPLAY = ':ecc-test'
            $env:WAYLAND_DISPLAY = $null
            & $launcher --no-interactive 2>&1 | Out-Null
            $LASTEXITCODE | Should -Be 0

            $profile = Join-Path $checkout 'user/terminal-user'
            "@{ 'ecc.startup.terminal.linux' = 'ghostty' }" |
                Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8

            $argumentRecord = Join-Path $TestDrive 'terminal arguments'
            $markerRecord = Join-Path $TestDrive 'terminal marker'
            $stdioRecord = Join-Path $TestDrive 'terminal standard handles'
            $sessionRecord = Join-Path $TestDrive 'terminal session'
            $env:ECC_TEST_TERMINAL_ARGUMENTS = $argumentRecord
            $env:ECC_TEST_TERMINAL_MARKER = $markerRecord
            $env:ECC_TEST_TERMINAL_STDIO = $stdioRecord
            $env:ECC_TEST_TERMINAL_SESSION = $sessionRecord
            $env:ECC_TEST_PARENT_SESSION = (& ps -o sid= -p $PID).Trim()

            $output = & $launcher 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0
            $output.Trim() | Should -Be 'Starting a new terminal for ECC...'

            $deadline = [DateTime]::UtcNow.AddSeconds(5)
            while ((-not (Test-Path -LiteralPath $markerRecord)) -and [DateTime]::UtcNow -lt $deadline) {
                Start-Sleep -Milliseconds 20
            }
            Test-Path -LiteralPath $markerRecord | Should -BeTrue
            Read-EccTextFile $markerRecord | Should -Be '1'
            Read-EccTextFile $argumentRecord | Should -Match 'ecc-launch\.ps1'
            @(Get-Content -LiteralPath $stdioRecord) | Should -Be @('/dev/null', '/dev/null', '/dev/null')
            (Read-EccTextFile $sessionRecord).Trim() |
                Should -Not -Be $env:ECC_TEST_PARENT_SESSION

            $env:DISPLAY = $null
            $failureOutput = & $launcher 2>&1 | Out-String
            $LASTEXITCODE | Should -Not -Be 0
            $failureOutput | Should -Match 'ECC could not start a new terminal'
            $failureOutput | Should -Not -Match 'PSConsoleReadLine'
        }
        finally {
            $env:ECC_USER_ALIAS = $oldAlias
            $env:PATH = $oldPath
            $env:DISPLAY = $oldDisplay
            $env:WAYLAND_DISPLAY = $oldWayland
            $env:ECC_TEST_TERMINAL_ARGUMENTS = $oldArguments
            $env:ECC_TEST_TERMINAL_MARKER = $oldMarker
            $env:ECC_TEST_TERMINAL_STDIO = $oldStdio
            $env:ECC_TEST_TERMINAL_SESSION = $oldSession
            $env:ECC_TEST_PARENT_SESSION = $oldParentSession
        }
    }

    It 'keeps <Flag> in the current terminal with or without a desktop' -ForEach @(
        @{ Flag = '--here' }
        @{ Flag = '-nw' }
        @{ Flag = '--no-window' }
        @{ Flag = '--no-terminal' }
    ) {
        $terminalBin = Join-Path $TestDrive 'no-window terminal bin'
        New-EccDirectory $terminalBin
        $fakeGhostty = Join-Path $terminalBin 'ghostty'
        @'
#!/usr/bin/env bash
printf 'Unexpected terminal launch\n' > "$ECC_TEST_TERMINAL_MARKER"
'@ | Set-Content -LiteralPath $fakeGhostty -Encoding ascii
        & chmod +x -- $fakeGhostty
        $LASTEXITCODE | Should -Be 0

        $oldPath = $env:PATH
        $oldDisplay = $env:DISPLAY
        $oldWayland = $env:WAYLAND_DISPLAY
        $oldMarker = $env:ECC_TEST_TERMINAL_MARKER
        $oldNewTerminalState = $env:ECC_STARTED_IN_NEW_TERMINAL
        Push-Location -LiteralPath $task
        try {
            $env:ECC_USER_ALIAS = 'no-window-user'
            $env:PATH = $terminalBin + [IO.Path]::PathSeparator + $oldPath
            $env:WAYLAND_DISPLAY = $null
            $env:ECC_STARTED_IN_NEW_TERMINAL = $null
            $env:ECC_TEST_TERMINAL_MARKER = Join-Path $TestDrive 'unexpected terminal'
            $profile = Join-Path $checkout 'user/no-window-user'
            New-EccDirectory $profile
            "@{ 'ecc.startup.terminal.linux' = 'ghostty' }" |
                Set-Content -LiteralPath (Join-Path $profile 'ecc.user.settings.ps1') -Encoding utf8

            foreach ($display in @(':ecc-test', '')) {
                $env:DISPLAY = $display
                $output = & $launcher $Flag 2>&1 | Out-String
                $LASTEXITCODE | Should -Be 0 -Because $output
                $output | Should -Match 'ECC session is ready'
                $output | Should -Not -Match 'Starting a new terminal|Command routing is not implemented'
                Test-Path -LiteralPath $env:ECC_TEST_TERMINAL_MARKER | Should -BeFalse
            }

            $output = & $launcher $Flag 'argument with spaces' 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            $output | Should -Match 'Received arguments: argument with spaces'
            $output | Should -Not -Match ([regex]::Escape($Flag))

            $output = & $launcher --no-interactive $Flag 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            $output | Should -Match 'ECC session is ready'
            $output | Should -Not -Match 'Starting a new terminal|Command routing is not implemented'
        }
        finally {
            Pop-Location
            $env:PATH = $oldPath
            $env:DISPLAY = $oldDisplay
            $env:WAYLAND_DISPLAY = $oldWayland
            $env:ECC_TEST_TERMINAL_MARKER = $oldMarker
            $env:ECC_STARTED_IN_NEW_TERMINAL = $oldNewTerminalState
        }
    }

    It 'installs an idempotent Bash PATH entry and launches from another directory' {
        $output = & $installer -WhatIf 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $output
        Test-Path -LiteralPath (Join-Path $homeDir '.local/bin/ecc') | Should -BeFalse
        foreach ($run in 1, 2) {
            $output = & $installer 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
        }
        @(Select-String -LiteralPath (Join-Path $homeDir '.bashrc') -SimpleMatch '# ecc PATH').Count | Should -Be 1
        $env:ECC_USER_ALIAS = 'path-user'
        Push-Location -LiteralPath $task
        try {
            $output = & bash -c '. "$HOME/.profile"; ecc --no-interactive' 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            $output | Should -Match 'user/path-user'
        }
        finally { Pop-Location }
    }
}
