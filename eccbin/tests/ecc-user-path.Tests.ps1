#requires -Version 7.0

Describe 'ECC current-user PATH persistence' -Skip:(-not $IsWindows) {
    BeforeAll {
        $script:ModulePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'lib-ecc-path.psm1'
        Import-Module -Name $script:ModulePath -Force
        Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'lib-ecc-std.psm1') -Force -Global

        function New-TestRepository {
            param(
                [Parameter(Mandatory)]
                [string] $Path
            )

            New-EccDirectory $Path
            Set-Content -LiteralPath (Join-Path $Path 'ecc.cmd') -Value '@echo off' -Encoding ascii
            return Get-EccFullPath $Path
        }

        function New-TestRegistrySubKey {
            $subKey = "Software\ECC-Path-Test-$([guid]::NewGuid().ToString('N'))"
            $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($subKey, $true)
            $key.Dispose()
            return $subKey
        }

        function Remove-TestRegistrySubKey {
            param([string] $SubKey)

            if (-not (Test-EccStringBlank $SubKey)) {
                [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($SubKey, $false)
            }
        }

        function Set-TestPathValue {
            param(
                [Parameter(Mandatory)]
                [string] $SubKey,

                [Parameter(Mandatory)]
                $Value,

                [Parameter(Mandatory)]
                [Microsoft.Win32.RegistryValueKind] $Kind
            )

            $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($SubKey, $true)
            try {
                $key.SetValue('Path', $Value, $Kind)
            }
            finally {
                $key.Dispose()
            }
        }
    }

    BeforeEach {
        $script:RegistrySubKey = New-TestRegistrySubKey
        $script:RepositoryPath = New-TestRepository -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
    }

    AfterEach {
        Remove-TestRegistrySubKey -SubKey $script:RegistrySubKey
        Remove-Item Env:\ECC_PATH_TEST_ROOT -ErrorAction SilentlyContinue
    }

    It 'creates a missing Path as REG_EXPAND_SZ' {
        $result = Add-EccUserPathEntry -TargetPath $script:RepositoryPath -RegistrySubKey $script:RegistrySubKey
        $state = Get-EccUserPathState -RegistrySubKey $script:RegistrySubKey

        $result.Changed | Should -BeTrue
        $result.AlreadyPresent | Should -BeFalse
        $state.RawPath | Should -Be $script:RepositoryPath
        $state.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::ExpandString)
    }

    It 'preserves raw expandable references and REG_EXPAND_SZ while appending' {
        $rawPath = '%USERPROFILE%\bin;%ECC_PATH_TEST_ROOT%\tools'
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value $rawPath -Kind ExpandString

        $result = Add-EccUserPathEntry -TargetPath $script:RepositoryPath -RegistrySubKey $script:RegistrySubKey

        $result.After | Should -Be "$rawPath;$($script:RepositoryPath)"
        $result.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::ExpandString)
    }

    It 'preserves REG_SZ while appending' {
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value 'C:\Tools' -Kind String

        $result = Add-EccUserPathEntry -TargetPath $script:RepositoryPath -RegistrySubKey $script:RegistrySubKey

        $result.After | Should -Be "C:\Tools;$($script:RepositoryPath)"
        $result.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::String)
    }

    It 'does not write exact, case-different, trailing-separator, or expanded-equivalent duplicates' -ForEach @(
        @{ Name = 'exact'; Existing = { param($path) $path } }
        @{ Name = 'case-different'; Existing = { param($path) $path.ToUpperInvariant() } }
        @{ Name = 'trailing-separator'; Existing = { param($path) "$path\" } }
        @{ Name = 'expanded-equivalent'; Existing = {
                param($path)
                $parent = Split-Path $path -Parent
                $leaf = Split-Path $path -Leaf
                $env:ECC_PATH_TEST_ROOT = $parent
                "%ECC_PATH_TEST_ROOT%\$leaf"
            }
        }
    ) {
        $existingValue = & $Existing $script:RepositoryPath
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value $existingValue -Kind ExpandString

        $result = Add-EccUserPathEntry -TargetPath $script:RepositoryPath -RegistrySubKey $script:RegistrySubKey
        $state = Get-EccUserPathState -RegistrySubKey $script:RegistrySubKey

        $result.AlreadyPresent | Should -BeTrue -Because $Name
        $result.Changed | Should -BeFalse -Because $Name
        $state.RawPath | Should -Be $existingValue -Because $Name
    }

    It 'rejects unsupported registry types without rewriting them' {
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value 7 -Kind DWord

        {
            Add-EccUserPathEntry -TargetPath $script:RepositoryPath -RegistrySubKey $script:RegistrySubKey
        } | Should -Throw '*unsupported registry type*'

        $state = Get-EccUserPathState -RegistrySubKey $script:RegistrySubKey
        $state.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::DWord)
    }

    It 'rejects blank and semicolon-containing targets' {
        {
            Add-EccUserPathEntry -TargetPath ' ' -RegistrySubKey $script:RegistrySubKey
        } | Should -Throw '*blank PATH entry*'

        {
            Add-EccUserPathEntry -TargetPath 'C:\bad;path' -RegistrySubKey $script:RegistrySubKey
        } | Should -Throw '*semicolon*'
    }

    It 'rejects a result beyond the Windows environment limit' {
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value ('x' * 32760) -Kind String

        {
            Add-EccUserPathEntry -TargetPath $script:RepositoryPath -RegistrySubKey $script:RegistrySubKey
        } | Should -Throw '*environment-variable length limit*'
    }

    It 'makes no registry write under WhatIf' {
        $arguments = @{
            TargetPath = $script:RepositoryPath
            RegistrySubKey = $script:RegistrySubKey
            WhatIf = $true
        }
        $result = Add-EccUserPathEntry @arguments

        $result.Changed | Should -BeFalse
        $result.Warning | Should -Be 'WhatIf'
        (Get-EccUserPathState -RegistrySubKey $script:RegistrySubKey).Exists | Should -BeFalse
    }

    It 'restores the original value when its own write fails type verification' {
        $rawPath = '%USERPROFILE%\bin'
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value $rawPath -Kind ExpandString

        {
            $arguments = @{
                TargetPath = $script:RepositoryPath
                RegistrySubKey = $script:RegistrySubKey
                AfterWriteTestHook = {
                    param($key, $newPath)
                    $key.SetValue('Path', $newPath, [Microsoft.Win32.RegistryValueKind]::String)
                }
            }
            Add-EccUserPathEntry @arguments
        } | Should -Throw '*original value was restored*'

        $state = Get-EccUserPathState -RegistrySubKey $script:RegistrySubKey
        $state.RawPath | Should -Be $rawPath
        $state.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::ExpandString)
    }

    It 'does not overwrite a newer value written after its attempted update' {
        Set-TestPathValue -SubKey $script:RegistrySubKey -Value 'C:\Original' -Kind String

        {
            $arguments = @{
                TargetPath = $script:RepositoryPath
                RegistrySubKey = $script:RegistrySubKey
                AfterWriteTestHook = {
                    param($key)
                    $key.SetValue('Path', 'C:\NewerWriter', [Microsoft.Win32.RegistryValueKind]::String)
                }
            }
            Add-EccUserPathEntry @arguments
        } | Should -Throw '*another writer changed the value*'

        (Get-EccUserPathState -RegistrySubKey $script:RegistrySubKey).RawPath | Should -Be 'C:\NewerWriter'
    }

    It 'classifies every command-discovery and user-PATH combination' -ForEach @(
        @{ Name = 'nothing found and absent'; Discovered = @(); InPath = $false; Outcome = 'Continue' }
        @{ Name = 'target found and present'; Discovered = @('C:\ECC\ecc.cmd'); InPath = $true; Outcome = 'AlreadyInstalled' }
        @{ Name = 'target found only in process'; Discovered = @('C:\ECC\ecc.cmd'); InPath = $false; Outcome = 'Continue' }
        @{ Name = 'target persisted but stale process'; Discovered = @(); InPath = $true; Outcome = 'AlreadyInstalled' }
        @{ Name = 'alternate found'; Discovered = @('C:\Other\ecc.cmd'); InPath = $false; Outcome = 'Conflict' }
        @{ Name = 'target and alternate found'; Discovered = @('C:\ECC\ecc.cmd', 'C:\Other\ecc.cmd'); InPath = $true; Outcome = 'Conflict' }
    ) {
        $arguments = @{
            DiscoveredLauncherPaths = $Discovered
            TargetLauncherPath = 'C:\ECC\ecc.cmd'
            TargetInUserPath = $InPath
        }
        $result = Get-EccLauncherDiscoveryClassification @arguments

        $result.Outcome | Should -Be $Outcome -Because $Name
    }

    It 'implements default-Yes confirmation without treating invalid input as approval' -ForEach @(
        @{ Response = $null; Expected = 'Accept'; Name = 'Enter represented as null' }
        @{ Response = ''; Expected = 'Accept'; Name = 'Enter' }
        @{ Response = 'y'; Expected = 'Accept'; Name = 'y' }
        @{ Response = 'YES'; Expected = 'Accept'; Name = 'yes in any casing' }
        @{ Response = 'n'; Expected = 'Decline'; Name = 'n' }
        @{ Response = 'No'; Expected = 'Decline'; Name = 'no in any casing' }
        @{ Response = 'maybe'; Expected = 'Invalid'; Name = 'invalid response' }
    ) {
        Get-EccUserPathConfirmationDecision -Response $Response |
            Should -Be $Expected -Because $Name
    }
}
