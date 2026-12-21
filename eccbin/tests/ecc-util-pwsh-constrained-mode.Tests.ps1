#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    $script:CommandPath = Join-EccPath (Get-EccParentPath $PSScriptRoot) 'ecc-util-pwsh-constrained-mode.ps1'
    $script:PwshPath = (Find-EccCommand -Name pwsh -Application).Source
    $script:TestRoot = New-EccTemporaryDirectory -Prefix 'ecc-pwsh-clm-tests-'
    $script:TestLocalAppData = Join-Path $script:TestRoot 'LocalAppData'
    New-EccDirectory $script:TestLocalAppData

    function ConvertTo-EccSingleQuotedLiteral {
        param(
            [Parameter(Mandatory)]
            [string] $Value
        )

        return "'" + $Value.Replace("'", "''") + "'"
    }

    function Invoke-EccConstrainedTestProcess {
        param(
            [Parameter(Mandatory)]
            [string] $Invocation
        )

        $wrapperPath = Join-Path $script:TestRoot ([Guid]::NewGuid().ToString('N') + '.ps1')
        $localAppDataLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:TestLocalAppData
        $wrapperContent = @"
`$ErrorActionPreference = 'Stop'
`$env:LOCALAPPDATA = $localAppDataLiteral
$Invocation
if (`$null -ne `$LASTEXITCODE) {
    exit `$LASTEXITCODE
}
"@
        Set-Content -LiteralPath $wrapperPath -Value $wrapperContent -Encoding utf8NoBOM

        $output = & $script:PwshPath -NoLogo -NoProfile -NonInteractive -File $wrapperPath 2>&1 |
            Out-String

        return [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Output = $output.Trim()
        }
    }
}

AfterAll {
    Remove-EccPathIfExists $script:TestRoot -Recurse
}

Describe 'ecc-util-pwsh-constrained-mode' {
    It 'runs a script in ConstrainedLanguage without changing the parent mode' {
        $targetPath = Join-Path $script:TestRoot 'language-mode.ps1'
        Set-Content -LiteralPath $targetPath -Encoding utf8NoBOM -Value @'
"mode=$($ExecutionContext.SessionState.LanguageMode)"
'@
        $parentMode = [string] $ExecutionContext.SessionState.LanguageMode
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $targetLiteral = ConvertTo-EccSingleQuotedLiteral -Value $targetPath

        $result = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $targetLiteral"

        $result.ExitCode | Should -Be 0
        $result.Output | Should -Match 'mode=ConstrainedLanguage'
        [string] $ExecutionContext.SessionState.LanguageMode | Should -Be $parentMode
    }

    It 'imports a module in ConstrainedLanguage' {
        $targetPath = Join-Path $script:TestRoot 'language-mode.psm1'
        Set-Content -LiteralPath $targetPath -Encoding utf8NoBOM -Value @'
if ($ExecutionContext.SessionState.LanguageMode -ne 'ConstrainedLanguage') {
    throw "Expected ConstrainedLanguage but found $($ExecutionContext.SessionState.LanguageMode)."
}
'@
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $targetLiteral = ConvertTo-EccSingleQuotedLiteral -Value $targetPath
        $result = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $targetLiteral"
        $result = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $targetLiteral"
        $result.ExitCode | Should -Be 0
        $result.ExitCode | Should -Be 0
    }

    It 'passes named, switch, and positional script parameters' {
        $targetPath = Join-Path $script:TestRoot 'parameters.ps1'
        Set-Content -LiteralPath $targetPath -Encoding utf8NoBOM -Value @'
param(
    [Parameter(Position = 0)]
    [string] $Position,
    [string] $Name,
    [switch] $Enabled
)

"position=$Position;name=$Name;enabled=$Enabled"
'@
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $targetLiteral = ConvertTo-EccSingleQuotedLiteral -Value $targetPath
        $invocation = "& $commandLiteral -File $targetLiteral -Parameters @{ Name = 'sample'; Enabled = `$true } -ArgumentList @('first')"

        $result = Invoke-EccConstrainedTestProcess -Invocation $invocation

        $result.ExitCode | Should -Be 0
        $result.Output | Should -Match 'position=first;name=sample;enabled=True'
    }

    It 'propagates a target exit code' {
        $targetPath = Join-Path $script:TestRoot 'exit-code.ps1'
        Set-Content -LiteralPath $targetPath -Encoding utf8NoBOM -Value 'exit 7'
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $targetLiteral = ConvertTo-EccSingleQuotedLiteral -Value $targetPath

        $result = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $targetLiteral"

        $result.ExitCode | Should -Be 7
    }

    It 'rejects unsupported target extensions' {
        $targetPath = Join-Path $script:TestRoot 'unsupported.txt'
        Set-Content -LiteralPath $targetPath -Encoding utf8NoBOM -Value 'not PowerShell'
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $targetLiteral = ConvertTo-EccSingleQuotedLiteral -Value $targetPath

        $result = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $targetLiteral"

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'Unsupported target extension'
    }

    It 'rejects parameters for module targets' {
        $targetPath = Join-Path $script:TestRoot 'no-parameters.psm1'
        Set-Content -LiteralPath $targetPath -Encoding utf8NoBOM -Value '$null'
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $targetLiteral = ConvertTo-EccSingleQuotedLiteral -Value $targetPath
        $invocation = "& $commandLiteral -File $targetLiteral -Parameters @{ Name = 'sample' }"

        $result = Invoke-EccConstrainedTestProcess -Invocation $invocation

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'only with .ps1 script targets'
    }

    It 'removes invocation data after success and failure' {
        $successTarget = Join-Path $script:TestRoot 'cleanup-success.ps1'
        $failureTarget = Join-Path $script:TestRoot 'cleanup-failure.ps1'
        Set-Content -LiteralPath $successTarget -Encoding utf8NoBOM -Value '$null'
        Set-Content -LiteralPath $failureTarget -Encoding utf8NoBOM -Value 'throw "expected failure"'
        $commandLiteral = ConvertTo-EccSingleQuotedLiteral -Value $script:CommandPath
        $successLiteral = ConvertTo-EccSingleQuotedLiteral -Value $successTarget
        $failureLiteral = ConvertTo-EccSingleQuotedLiteral -Value $failureTarget

        $success = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $successLiteral"
        $failure = Invoke-EccConstrainedTestProcess -Invocation "& $commandLiteral -File $failureLiteral"
        $tempRoot = Join-Path $script:TestLocalAppData 'Temp'
        $remaining = if (Test-EccDirectoryPath $tempRoot) {
            @(Get-ChildItem -LiteralPath $tempRoot -Directory -Filter 'ecc-pwsh-clm-*')
        }
        else {
            @()
        }

        $success.ExitCode | Should -Be 0
        $failure.ExitCode | Should -Not -Be 0
        $remaining.Count | Should -Be 0
    }
}
