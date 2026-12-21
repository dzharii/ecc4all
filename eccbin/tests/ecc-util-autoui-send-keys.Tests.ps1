#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

BeforeAll {
    $script:BinRoot = Split-Path $PSScriptRoot -Parent
    $script:ScriptPath = Join-Path $script:BinRoot 'ecc-util-autoui-send-keys.ps1'
    $script:ModulePath = Join-Path $script:BinRoot 'lib-ecc-autoui-send-keys.psm1'
    Import-Module $script:ModulePath -Force
}

Describe 'Send-keys argument parsing' {
    It 'parses decimal and hexadecimal window handles' {
        ConvertFrom-EccAutoUiWindowHandle -WindowHandle '12345' | Should -Be 12345
        ConvertFrom-EccAutoUiWindowHandle -WindowHandle '0x2A' | Should -Be 42
        ConvertFrom-EccAutoUiWindowHandle -WindowHandle ' 0XfF ' | Should -Be 255
    }

    It 'rejects malformed and zero window handles' {
        foreach ($value in @('', '0', '0x0', '12no', '-1', '0x')) {
            { ConvertFrom-EccAutoUiWindowHandle -WindowHandle $value } | Should -Throw
        }
    }

    It 'keeps handle and process targeting mutually exclusive' {
        $arguments = @{
            Keys = 'x'
            WindowHandle = '123'
            ProcessId = 123
        }
        {
            & $script:ScriptPath @arguments
        } | Should -Throw
    }

    It 'validates process, delay, and wait ranges before execution' {
        { & $script:ScriptPath -Keys 'x' -ProcessId 0 } | Should -Throw
        { & $script:ScriptPath -Keys 'x' -DelayMs -1 } | Should -Throw
        { & $script:ScriptPath -Keys 'x' -WaitMs 60001 } | Should -Throw
    }
}

Describe 'SendKeys and X11 hotkey translation' {
    It 'maps common modifiers and special keys to xdotool key specifications' {
        $expression = '^l%{F4}+{TAB}{ENTER}{BACKSPACE}{UP}{PGDN}'
        $specs = @(ConvertTo-EccAutoUiX11KeySpecs -Expression $expression)

        ($specs -join '|') |
            Should -BeExactly 'ctrl+l|alt+F4|shift+Tab|Return|BackSpace|Up|Page_Down'
    }

    It 'maps punctuation and literal brace tokens explicitly' {
        $specs = @(ConvertTo-EccAutoUiX11KeySpecs -Expression '{@}{+}{%}{^}{{}}')

        ($specs -join '|') |
            Should -BeExactly 'at|plus|percent|asciicircum|braceleft|braceright'
    }

    It 'rejects incomplete or unsupported expressions' {
        { ConvertTo-EccAutoUiX11KeySpecs -Expression '^' } | Should -Throw
        { ConvertTo-EccAutoUiX11KeySpecs -Expression '{ENTER' } | Should -Throw
        { ConvertTo-EccAutoUiX11KeySpecs -Expression '{}' } | Should -Throw
        { ConvertTo-EccAutoUiX11KeySpecs -Expression '{NOT-A-KEY}' } | Should -Throw
    }
}

Describe 'Windows literal escaping' {
    It 'escapes every SendKeys metacharacter' {
        $escaped = ConvertTo-EccAutoUiWindowsEscapedText -Text '+^%~{}()[]'

        $escaped | Should -BeExactly '{+}{^}{%}{~}{{}{}}{(}{)}{[}{]}'
    }

    It 'maps literal control characters without interpreting ordinary text' {
        $keys = @(ConvertTo-EccAutoUiWindowsLiteralKeys -Text "a`r`nb`t+c")

        ($keys -join '|') | Should -BeExactly 'a|{ENTER}|b|{TAB}|{+}|c'
    }
}

Describe 'Wayland backend selection' {
    It 'rejects window targeting before attempting injection' {
        $handleArguments = @{
            XdgSessionType = 'wayland'
            WaylandDisplay = 'wayland-1'
            WindowTargetSpecified = $true
            AvailableCommands = @('wtype')
        }
        {
            Get-EccAutoUiLinuxBackend @handleArguments
        } | Should -Throw '*not supported on Wayland*'

        $processArguments = @{
            XdgSessionType = 'wayland'
            WaylandDisplay = 'wayland-1'
            ProcessTargetSpecified = $true
            AvailableCommands = @('dotool')
        }
        {
            Get-EccAutoUiLinuxBackend @processArguments
        } | Should -Throw '*not supported on Wayland*'
    }

    It 'selects installed backends in deterministic order' {
        $allBackends = @{
            XdgSessionType = 'wayland'
            AvailableCommands = @('ydotool', 'wtype', 'dotool')
        }
        Get-EccAutoUiLinuxBackend @allBackends | Should -BeExactly 'wayland-wtype'

        $ydotoolOnly = @{
            XdgSessionType = 'wayland'
            AvailableCommands = @('ydotool')
        }
        Get-EccAutoUiLinuxBackend @ydotoolOnly | Should -BeExactly 'wayland-ydotool'
    }

    It 'reports actionable failure when no supported injector exists' {
        $arguments = @{
            XdgSessionType = 'wayland'
            AvailableCommands = @()
        }
        {
            Get-EccAutoUiLinuxBackend @arguments
        } | Should -Throw '*requires wtype, dotool, or ydotool*'
    }
}

Describe 'Linux X11 execution' -Skip:(-not $IsLinux) {
    BeforeEach {
        $script:FakeBin = Join-Path $TestDrive 'fake-bin'
        New-Item -Path $script:FakeBin -ItemType Directory -Force | Out-Null
        $script:LogPath = Join-Path $TestDrive 'xdotool.log'
        $fakeXdotool = Join-Path $script:FakeBin 'xdotool'
        @'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ECC_AUTOU_TEST_XDOTOOL_LOG"
exit "${ECC_AUTOU_TEST_XDOTOOL_EXIT:-0}"
'@ | Set-Content -LiteralPath $fakeXdotool -Encoding utf8
        & chmod +x $fakeXdotool

        $script:OriginalPath = $env:PATH
        $script:OriginalSessionType = $env:XDG_SESSION_TYPE
        $script:OriginalWaylandDisplay = $env:WAYLAND_DISPLAY
        $script:OriginalLogPath = $env:ECC_AUTOU_TEST_XDOTOOL_LOG
        $script:OriginalExitCode = $env:ECC_AUTOU_TEST_XDOTOOL_EXIT
        $env:PATH = "$script:FakeBin$([IO.Path]::PathSeparator)$env:PATH"
        $env:XDG_SESSION_TYPE = 'x11'
        $env:WAYLAND_DISPLAY = ''
        $env:ECC_AUTOU_TEST_XDOTOOL_LOG = $script:LogPath
        $env:ECC_AUTOU_TEST_XDOTOOL_EXIT = '0'
    }

    AfterEach {
        $env:PATH = $script:OriginalPath
        $env:XDG_SESSION_TYPE = $script:OriginalSessionType
        $env:WAYLAND_DISPLAY = $script:OriginalWaylandDisplay
        $env:ECC_AUTOU_TEST_XDOTOOL_LOG = $script:OriginalLogPath
        $env:ECC_AUTOU_TEST_XDOTOOL_EXIT = $script:OriginalExitCode
    }

    It 'processes every pipeline item and literal line boundary' {
        @("alpha`nbeta", 'gamma') |
            & $script:ScriptPath -Literal -DelayMs 0

        $lines = @(Get-Content -LiteralPath $script:LogPath)
        $lines.Count | Should -Be 4
        $lines[0] | Should -Match 'type .* -- alpha$'
        $lines[1] | Should -Match 'key .* -- Return$'
        $lines[2] | Should -Match 'type .* -- beta$'
        $lines[3] | Should -Match 'type .* -- gamma$'
    }

    It 'surfaces a nonzero xdotool exit code' {
        $env:ECC_AUTOU_TEST_XDOTOOL_EXIT = '9'

        { 'alpha' | & $script:ScriptPath -Literal -DelayMs 0 } |
            Should -Throw '*exit code 9*'
    }

    It 'provides executable Linux and CMD launchers' {
        $linuxLauncher = Join-Path $script:BinRoot 'ecc-util-autoui-send-keys'
        $cmdLauncher = Join-Path $script:BinRoot 'ecc-util-autoui-send-keys.cmd'

        & bash -n $linuxLauncher
        $LASTEXITCODE | Should -Be 0
        (Get-Content -LiteralPath $cmdLauncher -Raw) |
            Should -Match 'ecc-util-autoui-send-keys\.ps1'
        & test -x $linuxLauncher
        $LASTEXITCODE | Should -Be 0
    }
}
