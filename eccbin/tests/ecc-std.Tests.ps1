#requires -Version 7.0

Describe 'ECC standard PowerShell library' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    }

    It 'tests blank strings consistently' {
        Test-EccStringBlank $null | Should -BeTrue
        Test-EccStringBlank '  ' | Should -BeTrue
        Test-EccStringBlank 'value' | Should -BeFalse
    }

    It 'joins arbitrary path segments and resolves parents' {
        $path = Join-EccPath $TestDrive 'one' 'two' 'three.txt'

        $path | Should -Be ([IO.Path]::Combine($TestDrive, 'one', 'two', 'three.txt'))
        Get-EccParentPath $path -Levels 2 | Should -Be (
            [IO.Path]::Combine($TestDrive, 'one')
        )
    }

    It 'resolves full paths, roots, and qualification' {
        $path = Get-EccFullPath (Join-Path $TestDrive 'sample')

        Get-EccPathRoot $path | Should -Be ([IO.Path]::GetPathRoot($path))
        Test-EccPathFullyQualified $path | Should -BeTrue
        Test-EccPathFullyQualified 'relative/path' | Should -BeFalse
    }

    It 'compares normalized paths using platform casing rules' {
        $path = Join-Path $TestDrive 'same'
        $variant = if ($IsWindows) { $path.ToUpperInvariant() } else { $path }

        Test-EccPathEqual $path $variant | Should -BeTrue
        Test-EccPathEqual $path (Join-Path $TestDrive 'different') | Should -BeFalse
    }

    It 'distinguishes files, directories, and missing paths' {
        $file = Join-Path $TestDrive 'file.txt'
        $directory = Join-Path $TestDrive 'directory'
        New-EccDirectory $directory
        Write-EccTextFile -Path $file -Content 'sample'

        Test-EccFilePath $file | Should -BeTrue
        Test-EccDirectoryPath $file | Should -BeFalse
        Test-EccDirectoryPath $directory | Should -BeTrue
        Test-EccFilePath (Join-Path $TestDrive 'missing') | Should -BeFalse
    }

    It 'creates directories and parent directories idempotently' {
        $file = Join-Path $TestDrive 'nested/parent/file.txt'

        New-EccParentDirectory $file
        New-EccParentDirectory $file

        Test-EccDirectoryPath (Get-EccParentPath $file) | Should -BeTrue
    }

    It 'removes existing paths without failing on missing paths' {
        $directory = Join-Path $TestDrive 'remove'
        New-EccDirectory $directory

        Remove-EccPathIfExists $directory -Recurse
        Remove-EccPathIfExists $directory

        Test-Path -LiteralPath $directory | Should -BeFalse
    }

    It 'resolves symbolic link targets to absolute paths' -Skip:(-not $IsLinux -and -not $IsMacOS) {
        $target = Join-Path $TestDrive 'target'
        $link = Join-Path $TestDrive 'link'
        New-EccDirectory $target
        New-Item -ItemType SymbolicLink -Path $link -Target 'target' | Out-Null

        Get-EccSymbolicLinkTarget $link | Should -Be (Get-EccFullPath $target)
        Get-EccSymbolicLinkTarget $target | Should -BeNullOrEmpty
    }

    It 'reads and writes exact text with atomic replacement' {
        $path = Join-Path $TestDrive 'text.txt'
        $content = "first`nsecond"

        Write-EccTextFile -Path $path -Content $content -Atomic

        Read-EccTextFile $path | Should -BeExactly $content
        Get-ChildItem -LiteralPath $TestDrive -Filter 'text.txt.tmp-*' | Should -BeNullOrEmpty
    }

    It 'reads and writes JSON documents' {
        $path = Join-Path $TestDrive 'data.json'
        $value = @{
            Name = 'sample'
            Enabled = $true
        }

        Write-EccJsonFile -Path $path -Value $value -Compress -Atomic
        $actual = Read-EccJsonFile -Path $path -AsHashtable

        $actual.Name | Should -Be 'sample'
        $actual.Enabled | Should -BeTrue
    }

    It 'finds commands and reports command availability' {
        $command = Find-EccCommand -Name 'pwsh' -Application

        $command | Should -Not -BeNullOrEmpty
        Test-EccCommandAvailable -Name 'pwsh' -Application | Should -BeTrue
        Test-EccCommandAvailable -Name 'ecc-command-that-does-not-exist' -Application |
            Should -BeFalse
    }

    It 'imports multiple modules with one call' {
        $modulePath = Join-Path $TestDrive 'sample-module.psm1'
        Write-EccTextFile -Path $modulePath -Content @'
function Get-EccStdTestValue { 'loaded' }
Export-ModuleMember -Function Get-EccStdTestValue
'@

        Import-EccModules @($modulePath)

        Get-EccStdTestValue | Should -Be 'loaded'
    }

    It 'captures native output and asserts exit codes separately' {
        $result = Invoke-EccNativeCommand -Command 'pwsh' -Arguments @(
            '-NoLogo', '-NoProfile', '-Command', 'Write-Output sample; exit 7'
        )

        $result.ExitCode | Should -Be 7
        $result.Output | Should -Contain 'sample'
        { Assert-EccExitCode -ExitCode 0 } | Should -Not -Throw
        {
            Assert-EccExitCode -ExitCode $result.ExitCode -Output $result.Output -Message 'probe failed.'
        } | Should -Throw '*probe failed.*sample*7*'
    }

    It 'normalizes whitespace and extracts the first nonblank line' {
        ConvertTo-EccSingleLine " one`r`n  two   three " | Should -Be 'one two three'
        Get-EccFirstNonBlankLine @('', "  first`nsecond") | Should -Be 'first'
    }

    It 'escapes regex literals and creates disposable directories' {
        $literal = 'path.with+[tokens]'
        ConvertTo-EccRegexLiteral $literal | Should -Be ([regex]::Escape($literal))

        $directory = New-EccTemporaryDirectory -Prefix 'ecc-std-test-'
        try {
            Test-EccDirectoryPath $directory | Should -BeTrue
            Get-EccParentPath $directory | Should -Be ([IO.Path]::GetTempPath().TrimEnd(
                [IO.Path]::DirectorySeparatorChar,
                [IO.Path]::AltDirectorySeparatorChar
            ))
        }
        finally {
            Remove-EccPathIfExists $directory -Recurse
        }
    }
}
