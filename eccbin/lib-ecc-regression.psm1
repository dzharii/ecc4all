#requires -Version 7.0

Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

function Get-EccRegressionPlatformName {
    if ($IsWindows) {
        return 'Windows'
    }
    if ($IsLinux) {
        return 'Linux'
    }
    if ($IsMacOS) {
        return 'macOS'
    }
    return 'unknown'
}

function Get-EccRegressionSuitePlan {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    @(
        [pscustomobject]@{
            Name = 'ECC PowerShell'
            Kind = 'Pester'
            Path = Join-EccPath $RepositoryRoot 'eccbin' 'tests'
        }
        [pscustomobject]@{
            Name = 'Playwright MCP safety'
            Kind = 'Script'
            Path = Join-EccPath $RepositoryRoot 'mcp' 'playwright' 'tools' 'Test-PlaywrightMcpFailures.ps1'
        }
        [pscustomobject]@{
            Name = 'Playwright MCP PowerShell'
            Kind = 'Pester'
            Path = Join-EccPath $RepositoryRoot 'mcp' 'playwright' 'tests'
        }
    )
}

function Get-EccRegressionGitOutput {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string[]] $ArgumentList
    )

    $output = & git -C $RepositoryRoot @ArgumentList 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Git could not inspect the regression workspace: $($output -join [Environment]::NewLine)"
    }
    return @($output)
}

function Get-EccRegressionRepositoryFingerprint {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    $status = Get-EccRegressionGitOutput -RepositoryRoot $RepositoryRoot -ArgumentList @(
        'status'
        '--porcelain=v1'
        '-z'
        '--untracked-files=all'
    )
    $diff = Get-EccRegressionGitOutput -RepositoryRoot $RepositoryRoot -ArgumentList @(
        'diff'
        '--binary'
        'HEAD'
    )
    $ignored = Get-EccRegressionGitOutput -RepositoryRoot $RepositoryRoot -ArgumentList @(
        'ls-files'
        '--others'
        '--ignored'
        '--exclude-standard'
        '-z'
    )

    $content = @(
        ($status -join "`n")
        ($diff -join "`n")
        ($ignored -join "`n")
    ) -join "`n--ecc-regression-snapshot--`n"
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($content)
    $hash = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return [Convert]::ToHexString($hash)
}

function Invoke-EccRegressionProcessWithTimeout {
    param(
        [Parameter(Mandatory)]
        [string] $FilePath,

        [Parameter(Mandatory)]
        [string[]] $ArgumentList,

        [Parameter(Mandatory)]
        [ValidateRange(1, 3600)]
        [int] $TimeoutSeconds,

        [Parameter(Mandatory)]
        [string] $SuiteName
    )

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -NoNewWindow -PassThru
    try {
        $completed = $process.WaitForExit($TimeoutSeconds * 1000)
        $stopwatch.Stop()
        $elapsedSeconds = [math]::Round($stopwatch.Elapsed.TotalSeconds, 1)

        if (-not $completed) {
            try {
                $process.Kill($true)
            }
            catch {
                # Ignore exit races if the process terminated between WaitForExit and Kill.
            }
            $null = $process.WaitForExit(5000)
            throw "$SuiteName timed out after ${TimeoutSeconds}s (elapsed: ${elapsedSeconds}s). A test may be stuck or waiting for interactive input."
        }

        Write-Host "  Completed in ${elapsedSeconds}s (exit code $($process.ExitCode))." -ForegroundColor DarkGray
        if ($process.ExitCode -ne 0) {
            throw "$SuiteName failed (exit code $($process.ExitCode), elapsed: ${elapsedSeconds}s)."
        }
    }
    finally {
        $process.Dispose()
    }
}

function Invoke-EccRegressionPesterSuite {
    param(
        [Parameter(Mandatory)]
        [pscustomobject] $Suite,

        [int] $TimeoutSeconds = 300
    )

    $command = @'
$config = New-PesterConfiguration
$config.Run.Path = $env:ECC_REGRESSION_SUITE_PATH
$config.Run.Exit = $true
$config.Output.Verbosity = 'Detailed'
$config.TestResult.Enabled = $false
Invoke-Pester -Configuration $config
'@
    $encoded = [Convert]::ToBase64String(
        [System.Text.Encoding]::Unicode.GetBytes($command)
    )
    $oldPath = $env:ECC_REGRESSION_SUITE_PATH
    $env:ECC_REGRESSION_SUITE_PATH = $Suite.Path
    try {
        $arguments = @{
            FilePath = (Get-Process -Id $PID).Path
            ArgumentList = @('-NoLogo', '-NoProfile', '-OutputFormat', 'Text', '-EncodedCommand', $encoded)
            TimeoutSeconds = $TimeoutSeconds
            SuiteName = $Suite.Name
        }
        Invoke-EccRegressionProcessWithTimeout @arguments
    }
    finally {
        $env:ECC_REGRESSION_SUITE_PATH = $oldPath
    }
}

function Invoke-EccRegressionScriptSuite {
    param(
        [Parameter(Mandatory)]
        [pscustomobject] $Suite,

        [int] $TimeoutSeconds = 300
    )

    $command = @'
& $env:ECC_REGRESSION_SCRIPT_PATH
exit $LASTEXITCODE
'@
    $encoded = [Convert]::ToBase64String(
        [System.Text.Encoding]::Unicode.GetBytes($command)
    )
    $oldPath = $env:ECC_REGRESSION_SCRIPT_PATH
    $env:ECC_REGRESSION_SCRIPT_PATH = $Suite.Path
    try {
        $arguments = @{
            FilePath = (Get-Process -Id $PID).Path
            ArgumentList = @('-NoLogo', '-NoProfile', '-OutputFormat', 'Text', '-EncodedCommand', $encoded)
            TimeoutSeconds = $TimeoutSeconds
            SuiteName = $Suite.Name
        }
        Invoke-EccRegressionProcessWithTimeout @arguments
    }
    finally {
        $env:ECC_REGRESSION_SCRIPT_PATH = $oldPath
    }
}

function Invoke-EccRegressionTests {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [ValidateRange(1, 3600)]
        [int] $TimeoutSeconds = 300
    )

    if (-not (Test-EccDirectoryPath $RepositoryRoot)) {
        throw "ECC repository directory was not found: $RepositoryRoot"
    }
    if (-not (Test-EccCommandAvailable git)) {
        throw 'Git was not found on PATH. Install Git before running the ECC regression suite.'
    }

    $pester = Get-Module Pester -ListAvailable |
        Where-Object { $_.Version -eq [version]'5.7.1' } |
        Select-Object -First 1
    if ($null -eq $pester) {
        throw 'Pester 5.7.1 is required. Install it with: Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser'
    }

    $plan = @(Get-EccRegressionSuitePlan -RepositoryRoot $RepositoryRoot)
    foreach ($suite in $plan) {
        if (-not (Test-Path -LiteralPath $suite.Path)) {
            throw "Regression suite path is missing: $($suite.Path)"
        }
    }

    $before = Get-EccRegressionRepositoryFingerprint -RepositoryRoot $RepositoryRoot
    $temporaryRoot = New-EccTemporaryDirectory -Prefix 'ecc-regression-'
    $temporaryVariables = @('TMP', 'TEMP', 'TMPDIR')
    $originalValues = @{}
    foreach ($name in $temporaryVariables) {
        $originalValues[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $temporaryRoot, 'Process')
    }

    $failures = [System.Collections.Generic.List[string]]::new()
    $platform = Get-EccRegressionPlatformName
    Push-Location -LiteralPath $RepositoryRoot
    try {
        Write-Host "ECC regression tests ($platform): $($plan.Count) suites (timeout: ${TimeoutSeconds}s per suite)" -ForegroundColor Cyan
        $index = 0
        foreach ($suite in $plan) {
            $index++
            Write-Host "`n[$index/$($plan.Count)] $($suite.Name)" -ForegroundColor Yellow
            try {
                if ($suite.Kind -eq 'Pester') {
                    Invoke-EccRegressionPesterSuite -Suite $suite -TimeoutSeconds $TimeoutSeconds
                }
                elseif ($suite.Kind -eq 'Script') {
                    Invoke-EccRegressionScriptSuite -Suite $suite -TimeoutSeconds $TimeoutSeconds
                }
                else {
                    throw "Unsupported regression suite kind: $($suite.Kind)"
                }
            }
            catch {
                $failures.Add("[$($suite.Name)] $($_.Exception.Message)")
            }
        }

        $after = Get-EccRegressionRepositoryFingerprint -RepositoryRoot $RepositoryRoot
        if ($after -ne $before) {
            $failures.Add('The repository changed while regression tests were running. Review tracked, untracked, and ignored artifacts.')
        }
    }
    finally {
        Pop-Location
        foreach ($name in $temporaryVariables) {
            [Environment]::SetEnvironmentVariable($name, $originalValues[$name], 'Process')
        }
        Remove-EccPathIfExists $temporaryRoot -Recurse
    }

    if ($failures.Count -gt 0) {
        throw "Regression tests failed:`n- " + ($failures -join "`n- ")
    }

    Write-Host "`nRegression tests passed on $platform. Repository artifacts are unchanged." -ForegroundColor Green
}

Export-ModuleMember -Function @(
    'Get-EccRegressionPlatformName'
    'Get-EccRegressionSuitePlan'
    'Get-EccRegressionRepositoryFingerprint'
    'Invoke-EccRegressionProcessWithTimeout'
    'Invoke-EccRegressionTests'
)
