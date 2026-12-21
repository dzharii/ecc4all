#requires -Version 7.0

Describe 'Linux voice notifications' -Skip:(-not $IsLinux) {
    BeforeAll {
        $tool = Join-Path $PSScriptRoot '../ecc-util-notify-say.ps1'
        $pwsh = Join-Path $PSHOME 'pwsh'
    }

    BeforeEach {
        $oldPath = $env:PATH
        $oldOutput = $env:ECC_NOTIFY_TEST_OUTPUT
        $fixture = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -Path $fixture -ItemType Directory | Out-Null
        $env:PATH = $fixture
        $env:ECC_NOTIFY_TEST_OUTPUT = Join-Path $fixture 'arguments.txt'
    }

    AfterEach {
        $env:PATH = $oldPath
        $env:ECC_NOTIFY_TEST_OUTPUT = $oldOutput
    }

    It 'prints and speaks one cleaned message with the requested pitch and rate' {
        $executable = Join-Path $fixture 'spd-say'
        @'
#!/bin/sh
printf '%s\n' "$@" > "$ECC_NOTIFY_TEST_OUTPUT"
'@ | Set-Content -LiteralPath $executable
        & /bin/chmod +x $executable
        $output = & $pwsh -NoProfile -File $tool 'The task' "has`nbeen completed." 'No errors' 2>&1
        $LASTEXITCODE | Should -Be 0
        ($output -join "`n") | Should -Be 'The task has been completed. No errors'
        $arguments = Get-Content -LiteralPath $env:ECC_NOTIFY_TEST_OUTPUT
        $arguments | Should -Be @('-w', '-p', '30', '-r', '30', '--', 'The task has been completed. No errors')
    }

    It 'prints successfully when spd-say is missing' {
        $output = & $pwsh -NoProfile -File $tool 'The task has been completed.' 2>&1
        $LASTEXITCODE | Should -Be 0
        ($output -join "`n") | Should -Be 'The task has been completed.'
    }

    It 'prints successfully when the speech service fails' {
        $executable = Join-Path $fixture 'spd-say'
        @'
#!/bin/sh
echo 'speech service unavailable' >&2
exit 1
'@ | Set-Content -LiteralPath $executable
        & /bin/chmod +x $executable
        $output = & $pwsh -NoProfile -File $tool 'The task has been completed.' 2>&1
        $LASTEXITCODE | Should -Be 0
        ($output -join "`n") | Should -Be 'The task has been completed.'
    }

    It 'bounds long messages and keeps option-like text a literal speech argument' {
        $executable = Join-Path $fixture 'spd-say'
        @'
#!/bin/sh
printf '%s\n' "$@" > "$ECC_NOTIFY_TEST_OUTPUT"
'@ | Set-Content -LiteralPath $executable
        & /bin/chmod +x $executable
        $output = & $pwsh -NoProfile -File $tool ('--help ' + ('word ' * 100)) 2>&1
        $LASTEXITCODE | Should -Be 0
        $arguments = Get-Content -LiteralPath $env:ECC_NOTIFY_TEST_OUTPUT
        $arguments.Count | Should -Be 7
        $arguments[5] | Should -Be '--'
        $arguments[6] | Should -BeLike '--help *...'
        $arguments[6].Length | Should -BeLessOrEqual 223
        ($output -join "`n") | Should -Be $arguments[6]
    }
}
