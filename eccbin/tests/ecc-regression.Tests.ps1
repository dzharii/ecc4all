#requires -Version 7.0

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '../lib-ecc-regression.psm1') -Force
}

Describe 'ECC regression runner' {
    It 'defines the three CI regression suites in order' {
        $root = Join-Path $TestDrive 'repo'
        $plan = @(Get-EccRegressionSuitePlan -RepositoryRoot $root)

        $plan.Name | Should -Be @(
            'ECC PowerShell'
            'Playwright MCP safety'
            'Playwright MCP PowerShell'
        )
        $plan.Kind | Should -Be @('Pester', 'Script', 'Pester')
        $plan.Path | Should -Be @(
            (Join-Path $root 'eccbin/tests')
            (Join-Path $root 'mcp/playwright/tools/Test-PlaywrightMcpFailures.ps1')
            (Join-Path $root 'mcp/playwright/tests')
        )
    }

    It 'detects new ignored files in a disposable repository' {
        $root = Join-Path $TestDrive 'git-repo'
        New-Item -ItemType Directory -Path $root | Out-Null
        & git -C $root init --quiet
        & git -C $root config user.email test@example.test
        & git -C $root config user.name 'ECC Test'
        Set-Content -LiteralPath (Join-Path $root '.gitignore') -Value 'generated/'
        Set-Content -LiteralPath (Join-Path $root 'tracked.txt') -Value 'baseline'
        & git -C $root add .gitignore tracked.txt
        & git -C $root commit --quiet -m baseline

        $before = Get-EccRegressionRepositoryFingerprint -RepositoryRoot $root
        New-Item -ItemType Directory -Path (Join-Path $root 'generated') | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'generated/output.txt') -Value 'artifact'
        $after = Get-EccRegressionRepositoryFingerprint -RepositoryRoot $root

        $after | Should -Not -Be $before
    }

    It 'refuses a missing repository before starting child suites' {
        $missing = Join-Path $TestDrive 'missing-repository'

        { Invoke-EccRegressionTests -RepositoryRoot $missing } |
            Should -Throw '*directory was not found*'
    }

    It 'provides Linux and Windows launchers for the PowerShell command' {
        $binRoot = Join-Path $PSScriptRoot '..'
        Test-Path -LiteralPath (Join-Path $binRoot 'ecc-sys-run-regression-tests.ps1') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $binRoot 'ecc-sys-run-regression-tests') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $binRoot 'ecc-sys-run-regression-tests.cmd') |
            Should -BeTrue

        $launcher = Get-Content -LiteralPath (
            Join-Path $binRoot 'ecc-sys-run-regression-tests.ps1'
        ) -Raw
        $launcher | Should -Match '\$SuiteTimeoutSeconds\s*=\s*300'
    }

    It 'terminates a hanging suite process and reports timeout elapsed time' {
        $pwsh = (Get-Process -Id $PID).Path
        $arguments = @{
            FilePath = $pwsh
            ArgumentList = @('-NoLogo', '-NoProfile', '-Command', 'Start-Sleep -Seconds 30')
            TimeoutSeconds = 1
            SuiteName = 'Hanging suite'
        }
        { Invoke-EccRegressionProcessWithTimeout @arguments } |
            Should -Throw '*Hanging suite timed out after 1s*'
    }

    It 'passes fast suites and reports non-zero exit codes with elapsed time' {
        $pwsh = (Get-Process -Id $PID).Path
        $okArguments = @{
            FilePath = $pwsh
            ArgumentList = @('-NoLogo', '-NoProfile', '-Command', 'exit 0')
            TimeoutSeconds = 10
            SuiteName = 'Fast suite'
        }
        { Invoke-EccRegressionProcessWithTimeout @okArguments } |
            Should -Not -Throw

        $failArguments = @{
            FilePath = $pwsh
            ArgumentList = @('-NoLogo', '-NoProfile', '-Command', 'exit 7')
            TimeoutSeconds = 10
            SuiteName = 'Failing suite'
        }
        { Invoke-EccRegressionProcessWithTimeout @failArguments } |
            Should -Throw '*Failing suite failed (exit code 7*'
    }

    It 'runs script suites from paths containing spaces' {
        $scriptRoot = Join-Path $TestDrive 'directory with spaces'
        New-Item -ItemType Directory -Path $scriptRoot | Out-Null
        $scriptPath = Join-Path $scriptRoot 'suite.ps1'
        'exit 0' | Set-Content -LiteralPath $scriptPath -Encoding utf8

        InModuleScope lib-ecc-regression -Parameters @{ ScriptPath = $scriptPath } {
            param($ScriptPath)

            $suite = [pscustomobject]@{
                Name = 'Script path suite'
                Kind = 'Script'
                Path = $ScriptPath
            }
            { Invoke-EccRegressionScriptSuite -Suite $suite } | Should -Not -Throw
        }
    }
}
