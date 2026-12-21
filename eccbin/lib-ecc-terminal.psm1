Set-StrictMode -Version Latest

Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-std.psm1') -Force
Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'lib-ecc-settings.psm1') -Force

<#
Feature component: Terminal selection and fallback.

Converts per-user preferences into an argument-safe Windows or Linux terminal
launch plan. Explicit choices fall back to automatic discovery when unavailable,
so ECC remains usable without requiring a particular terminal installation.

Terminal startup policy is intentionally split from user settings:
1. lib-ecc-settings.psm1 validates what the user requested.
2. This module resolves that preference against the current OS and installed
    commands, then builds an argument-safe launch plan.
3. ecc-launch.ps1 starts the plan and prevents child-session recursion.

The registered terminal IDs are the public values accepted by
ecc.startup.terminal.default, .windows, and .linux. Emulator-specific command
line syntax lives here instead of being duplicated in each ECC launcher.
#>

function Get-EccTerminalRegistry {
    param()

    @(
        @{ Id = 'windows-terminal'; Platform = 'Windows'; Commands = @('wt.exe', 'wt') }
        @{ Id = 'pwsh-console'; Platform = 'Windows'; Commands = @('pwsh.exe', 'pwsh') }
        @{ Id = 'ghostty'; Platform = 'Linux'; Commands = @('ghostty') }
        @{ Id = 'kitty'; Platform = 'Linux'; Commands = @('kitty') }
        @{ Id = 'wezterm'; Platform = 'Linux'; Commands = @('wezterm') }
        @{ Id = 'alacritty'; Platform = 'Linux'; Commands = @('alacritty') }
        @{ Id = 'gnome-terminal'; Platform = 'Linux'; Commands = @('gnome-terminal') }
        @{ Id = 'konsole'; Platform = 'Linux'; Commands = @('konsole') }
        @{ Id = 'xfce4-terminal'; Platform = 'Linux'; Commands = @('xfce4-terminal') }
        @{ Id = 'xterm'; Platform = 'Linux'; Commands = @('xterm') }
        @{ Id = 'xdg-terminal-exec'; Platform = 'Linux'; Commands = @('xdg-terminal-exec') }
        @{ Id = 'x-terminal-emulator'; Platform = 'Linux'; Commands = @('x-terminal-emulator') }
    )
}

function Resolve-EccTerminalExecutable {
    param(
        [Parameter(Mandatory)]
        [string] $TerminalId
    )

    $registry = Get-EccTerminalRegistry
    $entry = $registry | Where-Object {
        $_.Id -eq $TerminalId
    } | Select-Object -First 1

    if ($null -eq $entry) {
        throw "No ECC terminal profile is registered for '$TerminalId'."
    }

    $configuredTerminal = $env:TERMINAL
    if (-not (Test-EccStringBlank $configuredTerminal)) {
        $configuredLeaf = [IO.Path]::GetFileName($configuredTerminal)
        if ($configuredLeaf -ilike '*.exe') {
            $configuredLeaf = $configuredLeaf.Substring(0, $configuredLeaf.Length - 4)
        }
        if (
            $configuredLeaf -ieq $entry.Id -and
            (Test-EccFilePath $configuredTerminal)
        ) {
            return @{
                Id = $entry.Id
                Platform = $entry.Platform
                Executable = Get-EccFullPath $configuredTerminal
            }
        }
    }

    foreach ($commandName in $entry.Commands) {
        $command = Find-EccCommand -Name $commandName -Application
        if ($null -ne $command) {
            return @{
                Id = $entry.Id
                Platform = $entry.Platform
                Executable = $command.Source
            }
        }
    }

    return $null
}

function Get-EccTerminalArguments {
    param(
        [Parameter(Mandatory)]
        [string] $TerminalId,

        [Parameter(Mandatory)]
        [string] $WorkingDirectory,

        [Parameter(Mandatory)]
        [string[]] $Command
    )

    switch ($TerminalId) {
        'windows-terminal' {
            return @(
                'new-tab'
                '--startingDirectory'
                $WorkingDirectory
                '--inheritEnvironment'
            ) + $Command
        }
        'pwsh-console' {
            return @($Command | Select-Object -Skip 1)
        }
        'ghostty' {
            return @("--working-directory=$WorkingDirectory", '-e') + $Command
        }
        'kitty' {
            return @('--directory', $WorkingDirectory) + $Command
        }
        'wezterm' {
            return @('start', '--cwd', $WorkingDirectory, '--') + $Command
        }
        'alacritty' {
            return @('--working-directory', $WorkingDirectory, '-e') + $Command
        }
        'gnome-terminal' {
            return @("--working-directory=$WorkingDirectory", '--') + $Command
        }
        'konsole' {
            return @('--workdir', $WorkingDirectory, '-e') + $Command
        }
        'xfce4-terminal' {
            return @("--working-directory=$WorkingDirectory", '--execute') + $Command
        }
        'xterm' {
            return @('-e') + $Command
        }
        'xdg-terminal-exec' {
            return @('--') + $Command
        }
        'x-terminal-emulator' {
            return @('-e') + $Command
        }
        default {
            throw "No ECC terminal argument profile is registered for '$TerminalId'."
        }
    }
}

function Get-EccAutoTerminalIds {
    param(
        [Parameter(Mandatory)]
        [string] $Platform
    )

    $configuredTerminal = $env:TERMINAL
    $configuredId = $null
    if (-not (Test-EccStringBlank $configuredTerminal)) {
        $leaf = [IO.Path]::GetFileName($configuredTerminal)
        $leaf = if ($leaf -ilike '*.exe') {
            $leaf.Substring(0, $leaf.Length - 4)
        }
        else {
            $leaf
        }

        $configuredEntry = Get-EccTerminalRegistry | Where-Object {
            $_.Platform -eq $Platform -and $_.Id -eq $leaf
        } | Select-Object -First 1
        if ($null -ne $configuredEntry) {
            $configuredId = $configuredEntry.Id
        }
    }

    $ids = @()
    if (-not (Test-EccStringBlank $configuredId)) {
        $ids += $configuredId
    }

    foreach ($id in $(if ($Platform -eq 'Windows') {
        @('windows-terminal', 'pwsh-console')
    }
    else {
        @(
            'xdg-terminal-exec'
            'x-terminal-emulator'
            'ghostty'
            'kitty'
            'wezterm'
            'alacritty'
            'gnome-terminal'
            'konsole'
            'xfce4-terminal'
            'xterm'
        )
    })) {
        if ($id -notin $ids) {
            $ids += $id
        }
    }

    return @($ids)
}

function New-EccTerminalPlan {
    param(
        [Parameter(Mandatory)]
        [string] $Kind,

        [Parameter(Mandatory)]
        [string] $Reason,

        [string] $TerminalId,

        [string] $Executable,

        [string[]] $Arguments = @(),

        [string[]] $Warnings = @(),

        [string] $WorkingDirectory
    )

    @{
        Kind = $Kind
        Reason = $Reason
        TerminalId = $TerminalId
        Executable = $Executable
        Arguments = $Arguments
        Warnings = $Warnings
        WorkingDirectory = $WorkingDirectory
    }
}

function Get-EccTerminalPlan {
    <#
    .SYNOPSIS
        Resolves effective ECC terminal settings into a side-effect-free launch plan.

    .DESCRIPTION
        A platform-specific setting is preferred. Explicit unavailable values
        fall back to the generic terminal.default setting and then to auto
        discovery. No process is started by this function.
    #>
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [Parameter(Mandatory)]
        [string] $WorkingDirectory,

        [Parameter(Mandatory)]
        [string[]] $Command,

        [switch] $DisableRelaunch,

        [scriptblock] $TerminalResolver
    )

    $platform = if ($IsWindows) { 'Windows' } elseif ($IsLinux) { 'Linux' } else {
        throw 'ECC terminal launching supports Windows and Linux only.'
    }

    if ($DisableRelaunch) {
        return New-EccTerminalPlan -Kind Direct -Reason 'Relaunch disabled by the caller.'
    }

    $settings = Get-EccSettings -UserProfilePath $UserProfilePath
    $relaunch = $settings['ecc.startup.terminal.relaunch']
    if (-not $relaunch) {
        return New-EccTerminalPlan -Kind Direct -Reason 'Disabled by ecc.startup.terminal.relaunch.'
    }

    $platformKey = 'ecc.startup.terminal.' + $platform.ToLowerInvariant()
    $platformPreference = [string] $settings[$platformKey]
    $defaultPreference = [string] $settings['ecc.startup.terminal.default']

    if ($platformPreference -ieq 'none') {
        return New-EccTerminalPlan -Kind Direct -Reason "Disabled by $platformKey."
    }
    if ($platformPreference -ieq 'auto' -and $defaultPreference -ieq 'none') {
        return New-EccTerminalPlan -Kind Direct -Reason 'Disabled by ecc.startup.terminal.default.'
    }

    if (
        $platform -eq 'Linux' -and
        (Test-EccStringBlank $env:DISPLAY) -and
        (Test-EccStringBlank $env:WAYLAND_DISPLAY)
    ) {
        return New-EccTerminalPlan -Kind Unavailable -Reason 'No graphical Linux display is available.'
    }

    $resolveTerminal = if ($null -ne $TerminalResolver) {
        $TerminalResolver
    }
    else {
        { param($TerminalId) Resolve-EccTerminalExecutable -TerminalId $TerminalId }
    }

    $warnings = @()
    $explicitPreferences = @()
    if ($platformPreference -ine 'auto') {
        $explicitPreferences += $platformPreference
    }
    if ($defaultPreference -ine 'auto' -and
        $defaultPreference -ine $platformPreference -and
        $defaultPreference -ine 'none') {
        $explicitPreferences += $defaultPreference
    }

    foreach ($preference in $explicitPreferences) {
        $resolved = & $resolveTerminal $preference
        if ($null -ne $resolved) {
            if ($resolved.Platform -ne $platform) {
                $warnings += "Configured terminal '$preference' is not supported on $platform; falling back."
                continue
            }
            $argumentParameters = @{
                TerminalId = $resolved.Id
                WorkingDirectory = $WorkingDirectory
                Command = $Command
            }
            $arguments = @(Get-EccTerminalArguments @argumentParameters)
            $planParameters = @{
                Kind = 'Terminal'
                Reason = "Selected by ECC terminal settings: $preference."
                TerminalId = $resolved.Id
                Executable = $resolved.Executable
                Arguments = $arguments
                Warnings = $warnings
                WorkingDirectory = $WorkingDirectory
            }
            return New-EccTerminalPlan @planParameters
        }

        $warnings += "Configured terminal '$preference' is not installed; falling back."
    }

    foreach ($terminalId in Get-EccAutoTerminalIds -Platform $platform) {
        if ($terminalId -in $explicitPreferences) {
            continue
        }

        $resolved = & $resolveTerminal $terminalId
        if ($null -eq $resolved) {
            continue
        }

        $argumentParameters = @{
            TerminalId = $resolved.Id
            WorkingDirectory = $WorkingDirectory
            Command = $Command
        }
        $arguments = @(Get-EccTerminalArguments @argumentParameters)
        $planParameters = @{
            Kind = 'Terminal'
            Reason = "Selected by automatic $platform terminal discovery."
            TerminalId = $resolved.Id
            Executable = $resolved.Executable
            Arguments = $arguments
            Warnings = $warnings
            WorkingDirectory = $WorkingDirectory
        }
        return New-EccTerminalPlan @planParameters
    }

    $unavailableParameters = @{
        Kind = 'Unavailable'
        Reason = "No registered $platform terminal executable was found."
        Warnings = $warnings
    }
    return New-EccTerminalPlan @unavailableParameters
}

function ConvertTo-EccWindowsCommandLineArgument {
    param(
        [AllowEmptyString()]
        [Parameter(Mandatory)]
        [string] $Value
    )

    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') {
        return $Value
    }

    $builder = [Text.StringBuilder]::new()
    [void]$builder.Append('"')
    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') {
            $backslashes++
            continue
        }

        if ($character -eq '"') {
            [void]$builder.Append(('\' * (($backslashes * 2) + 1)))
            [void]$builder.Append('"')
            $backslashes = 0
            continue
        }

        if ($backslashes -gt 0) {
            [void]$builder.Append('\' * $backslashes)
            $backslashes = 0
        }
        [void]$builder.Append($character)
    }

    if ($backslashes -gt 0) {
        [void]$builder.Append('\' * ($backslashes * 2))
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Start-EccTerminal {
    <#
    .SYNOPSIS
        Starts a validated ECC terminal plan as an argument-safe detached process.

    .DESCRIPTION
        ProcessStarter is an injection point for tests; production callers omit it.
    #>
    param(
        [Parameter(Mandatory)]
        [object] $Plan,

        [scriptblock] $ProcessStarter
    )

    if ($Plan.Kind -ne 'Terminal') {
        throw "Cannot start an ECC terminal plan with kind '$($Plan.Kind)'."
    }

    if ($null -ne $ProcessStarter) {
        & $ProcessStarter $Plan
        return
    }

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.WorkingDirectory = $Plan.WorkingDirectory

    if ($IsWindows) {
        $startInfo.FileName = $Plan.Executable
        $startInfo.UseShellExecute = $true
        $startInfo.WindowStyle = [Diagnostics.ProcessWindowStyle]::Normal
        $startInfo.Arguments = @(foreach ($argument in $Plan.Arguments) {
            ConvertTo-EccWindowsCommandLineArgument -Value ([string] $argument)
        }) -join ' '

        $process = [Diagnostics.Process]::Start($startInfo)
        if ($null -eq $process) {
            throw "Could not start terminal '$($Plan.TerminalId)'."
        }
        return
    }

    $detachedCommand = @($Plan.Executable) + @($Plan.Arguments)
    $setsid = Find-EccCommand -Name setsid -Application
    $nohup = Find-EccCommand -Name nohup -Application
    if ($null -ne $setsid) {
        $detachedCommand = @($setsid.Source, '-f') + $detachedCommand
    }
    elseif ($null -ne $nohup) {
        $detachedCommand = @($nohup.Source) + $detachedCommand
    }

    $shell = Find-EccCommand -Name 'sh' -Application
    if ($null -eq $shell) {
        throw "Required shell command 'sh' was not found."
    }
    $startInfo.FileName = $shell.Source
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $false
    $detachedArguments = @(
        '-c'
        'exec "$@" </dev/null >/dev/null 2>&1'
        'ecc-terminal-detach'
    ) + $detachedCommand
    foreach ($argument in $detachedArguments) {
        $startInfo.ArgumentList.Add([string] $argument)
    }

    $process = [Diagnostics.Process]::Start($startInfo)
    if ($null -eq $process) {
        throw "Could not start terminal '$($Plan.TerminalId)'."
    }
}

Export-ModuleMember -Function @(
    'Get-EccTerminalPlan'
    'Start-EccTerminal'
)
