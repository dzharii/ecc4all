#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Sends hotkeys or literal text to the active or selected desktop window.

.DESCRIPTION
Sends keyboard input on Windows, Linux X11 with xdotool, and Linux Wayland
with wtype, dotool, or ydotool. SendKeys-style modifier expressions are used by
default. -Literal sends raw text, including URL and prompt punctuation.
Pipeline items are processed in order and focused only once per invocation.

Hotkey syntax: ^ is Ctrl, % is Alt, + is Shift, and ~ or {ENTER} sends Enter.
Common navigation, editing, and F1-F12 names are accepted in braces.

.PARAMETER Keys
Hotkey expression or literal text to send. Accepts pipeline input.

.PARAMETER Literal
Treat Keys as literal text instead of hotkey syntax.

.PARAMETER WindowHandle
Windows HWND or X11 window ID in decimal or 0x-prefixed hexadecimal form.
Window targeting is not supported on Wayland.

.PARAMETER ProcessId
Visible process whose window should receive input. Supported on Windows and X11
only.

.PARAMETER DelayMs
Delay in milliseconds between literal characters or hotkey specifications.

.PARAMETER WaitMs
Delay before the first send. When focusing a target and this is zero, the
command waits 150 milliseconds after focus.

.EXAMPLE
ecc-util-autoui-send-keys '^l'

.EXAMPLE
ecc-util-autoui-send-keys -Literal 'https://example.com?a=1+2'

.EXAMPLE
'https://example.com' | ecc-util-autoui-send-keys -Literal -ProcessId 12345
#>
[CmdletBinding(DefaultParameterSetName = 'Active')]
param(
    [Parameter(
        Mandatory,
        Position = 0,
        ValueFromPipeline,
        HelpMessage = 'Hotkey expression or literal text to send.'
    )]
    [AllowEmptyString()]
    [string] $Keys,

    [Parameter(HelpMessage = 'Treat Keys as raw text instead of hotkey syntax.')]
    [switch] $Literal,

    [Parameter(
        ParameterSetName = 'ByHandle',
        HelpMessage = 'Decimal or 0x hexadecimal Windows HWND or X11 window ID.'
    )]
    [string] $WindowHandle,

    [Parameter(
        ParameterSetName = 'ByProcessId',
        HelpMessage = 'Visible Windows or X11 process whose window should receive input.'
    )]
    [ValidateRange(1, 2147483647)]
    [int] $ProcessId,

    [Parameter(
        HelpMessage = 'Delay between literal characters or hotkey specifications, from 0 to 5000 ms.'
    )]
    [ValidateRange(0, 5000)]
    [int] $DelayMs = 15,

    [Parameter(
        HelpMessage = 'Delay before the first send, from 0 to 60000 ms.'
    )]
    [ValidateRange(0, 60000)]
    [int] $WaitMs = 0
)

begin {
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'

    Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force
    Import-Module (Join-Path $PSScriptRoot 'lib-ecc-autoui-send-keys.psm1') -Force

    function Initialize-EccAutoUiWindows {
        if (-not ('Ecc.AutoUi.SendKeysWin32' -as [type])) {
            Add-Type -Namespace Ecc.AutoUi -Name SendKeysWin32 -MemberDefinition @'
[DllImport("user32.dll")]
public static extern bool SetForegroundWindow(IntPtr hWnd);

[DllImport("user32.dll")]
public static extern IntPtr GetForegroundWindow();

[DllImport("user32.dll")]
public static extern bool IsIconic(IntPtr hWnd);

[DllImport("user32.dll")]
public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

[DllImport("user32.dll")]
public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

[DllImport("kernel32.dll")]
public static extern uint GetCurrentThreadId();

[DllImport("user32.dll")]
public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
'@
        }
        Add-Type -AssemblyName System.Windows.Forms
    }

    function Focus-EccAutoUiWindowsWindow {
        param(
            [Parameter(Mandatory)]
            [IntPtr] $WindowHandle
        )

        if ($WindowHandle -eq [IntPtr]::Zero) {
            throw 'Target window handle is zero; the process may not have a visible main window.'
        }
        if ([Ecc.AutoUi.SendKeysWin32]::IsIconic($WindowHandle)) {
            [void] [Ecc.AutoUi.SendKeysWin32]::ShowWindow($WindowHandle, 9)
        }

        $foregroundProcessId = [uint32] 0
        $foregroundHandle = [Ecc.AutoUi.SendKeysWin32]::GetForegroundWindow()
        $foregroundThread = [Ecc.AutoUi.SendKeysWin32]::GetWindowThreadProcessId(
            $foregroundHandle,
            [ref] $foregroundProcessId
        )
        $targetProcessId = [uint32] 0
        $targetThread = [Ecc.AutoUi.SendKeysWin32]::GetWindowThreadProcessId(
            $WindowHandle,
            [ref] $targetProcessId
        )
        $currentThread = [Ecc.AutoUi.SendKeysWin32]::GetCurrentThreadId()
        $attachedForeground = $false
        $attachedTarget = $false

        try {
            if ($foregroundThread -ne 0 -and $foregroundThread -ne $currentThread) {
                $attachedForeground = [Ecc.AutoUi.SendKeysWin32]::AttachThreadInput(
                    $currentThread,
                    $foregroundThread,
                    $true
                )
            }
            if (
                $targetThread -ne 0 -and
                $targetThread -ne $currentThread -and
                $targetThread -ne $foregroundThread
            ) {
                $attachedTarget = [Ecc.AutoUi.SendKeysWin32]::AttachThreadInput(
                    $currentThread,
                    $targetThread,
                    $true
                )
            }
            [void] [Ecc.AutoUi.SendKeysWin32]::SetForegroundWindow($WindowHandle)
        }
        finally {
            if ($attachedTarget) {
                [void] [Ecc.AutoUi.SendKeysWin32]::AttachThreadInput(
                    $currentThread,
                    $targetThread,
                    $false
                )
            }
            if ($attachedForeground) {
                [void] [Ecc.AutoUi.SendKeysWin32]::AttachThreadInput(
                    $currentThread,
                    $foregroundThread,
                    $false
                )
            }
        }

        Start-Sleep -Milliseconds 150
        if ([Ecc.AutoUi.SendKeysWin32]::GetForegroundWindow() -ne $WindowHandle) {
            throw "Failed to bring window handle $WindowHandle to the foreground."
        }
    }

    function Invoke-EccAutoUiNativeCommand {
        param(
            [Parameter(Mandatory)]
            [string] $Command,

            [Parameter(Mandatory)]
            [string[]] $Arguments,

            [Parameter(Mandatory)]
            [string] $FailureContext
        )

        & $Command @Arguments
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            throw "$FailureContext failed with exit code $exitCode."
        }
    }

    if ($IsWindows) {
        Initialize-EccAutoUiWindows
        $backend = 'windows'
    }
    elseif ($IsLinux) {
        $backendParameters = @{
            WindowTargetSpecified = $PSCmdlet.ParameterSetName -eq 'ByHandle'
            ProcessTargetSpecified = $PSCmdlet.ParameterSetName -eq 'ByProcessId'
        }
        $backend = Get-EccAutoUiLinuxBackend @backendParameters
    }
    else {
        throw 'ecc-util-autoui-send-keys supports Windows and Linux only.'
    }

    $prepared = $false
}

process {
    if (-not $prepared) {
        $focusedTarget = $false
        if ($backend -eq 'windows') {
            if ($PSCmdlet.ParameterSetName -eq 'ByHandle') {
                $parsedHandle = ConvertFrom-EccAutoUiWindowHandle -WindowHandle $WindowHandle
                if ($parsedHandle -gt [uint64] [long]::MaxValue) {
                    throw "WindowHandle '$WindowHandle' is outside the supported IntPtr range."
                }
                Focus-EccAutoUiWindowsWindow -WindowHandle ([IntPtr] [long] $parsedHandle)
                $focusedTarget = $true
            }
            elseif ($PSCmdlet.ParameterSetName -eq 'ByProcessId') {
                $process = Get-Process -Id $ProcessId -ErrorAction Stop
                Focus-EccAutoUiWindowsWindow -WindowHandle $process.MainWindowHandle
                $focusedTarget = $true
            }
        }
        elseif ($backend -eq 'x11-xdotool') {
            if ($PSCmdlet.ParameterSetName -eq 'ByHandle') {
                $parsedHandle = ConvertFrom-EccAutoUiWindowHandle -WindowHandle $WindowHandle
                & xdotool windowactivate --sync $parsedHandle
                $exitCode = $LASTEXITCODE
                if ($exitCode -ne 0) {
                    throw "xdotool failed to focus window ID $parsedHandle with exit code $exitCode."
                }
                $focusedTarget = $true
            }
            elseif ($PSCmdlet.ParameterSetName -eq 'ByProcessId') {
                $windowIds = @(
                    & xdotool search --onlyvisible --pid $ProcessId 2>$null |
                        ForEach-Object { ([string] $_).Trim() } |
                        Where-Object { -not (Test-EccStringBlank $_) }
                )
                $exitCode = $LASTEXITCODE
                if ($exitCode -ne 0 -or $windowIds.Count -eq 0) {
                    throw "No visible X11 window found for PID $ProcessId."
                }

                & xdotool windowactivate --sync $windowIds[0]
                $exitCode = $LASTEXITCODE
                if ($exitCode -ne 0) {
                    throw "xdotool failed to focus window $($windowIds[0]) for PID $ProcessId with exit code $exitCode."
                }
                $focusedTarget = $true
            }
        }

        if ($WaitMs -gt 0) {
            Start-Sleep -Milliseconds $WaitMs
        }
        elseif ($focusedTarget -and $backend -ne 'windows') {
            Start-Sleep -Milliseconds 150
        }
        $prepared = $true
    }

    if ([string]::IsNullOrEmpty($Keys)) {
        # Empty pipeline values still prepare focus once but do not send input.
    }
    elseif ($backend -eq 'windows') {
        if ($Literal) {
            foreach ($literalKey in @(ConvertTo-EccAutoUiWindowsLiteralKeys -Text $Keys)) {
                [System.Windows.Forms.SendKeys]::SendWait($literalKey)
                if ($DelayMs -gt 0) {
                    Start-Sleep -Milliseconds $DelayMs
                }
            }
        }
        else {
            [System.Windows.Forms.SendKeys]::SendWait($Keys)
        }
    }
    elseif ($backend -eq 'x11-xdotool') {
        if ($Literal) {
            foreach ($action in @(ConvertTo-EccAutoUiLiteralActions -Text $Keys)) {
                if ($action.Kind -eq 'Text') {
                    $commandArguments = @{
                        Command = 'xdotool'
                        Arguments = @(
                            'type',
                            '--clearmodifiers',
                            '--delay',
                            [string] $DelayMs,
                            '--',
                            $action.Text
                        )
                        FailureContext = 'xdotool literal typing'
                    }
                    Invoke-EccAutoUiNativeCommand @commandArguments
                }
                else {
                    $keyName = if ($action.Kind -eq 'Enter') { 'Return' } else { 'Tab' }
                    $commandArguments = @{
                        Command = 'xdotool'
                        Arguments = @('key', '--clearmodifiers', '--', $keyName)
                        FailureContext = "xdotool $($action.Kind.ToLowerInvariant()) key"
                    }
                    Invoke-EccAutoUiNativeCommand @commandArguments
                }
            }
        }
        else {
            $keySpecs = @(ConvertTo-EccAutoUiX11KeySpecs -Expression $Keys)
            foreach ($keySpec in $keySpecs) {
                $commandArguments = @{
                    Command = 'xdotool'
                    Arguments = @('key', '--clearmodifiers', '--', $keySpec)
                    FailureContext = "xdotool key '$keySpec'"
                }
                Invoke-EccAutoUiNativeCommand @commandArguments
                if ($DelayMs -gt 0) {
                    Start-Sleep -Milliseconds $DelayMs
                }
            }
        }
    }
    elseif ($backend -eq 'wayland-wtype') {
        if ($Literal) {
            foreach ($action in @(ConvertTo-EccAutoUiLiteralActions -Text $Keys)) {
                if ($action.Kind -eq 'Text') {
                    $commandArguments = @{
                        Command = 'wtype'
                        Arguments = @('-d', [string] $DelayMs, '--', $action.Text)
                        FailureContext = 'wtype literal typing'
                    }
                    Invoke-EccAutoUiNativeCommand @commandArguments
                }
                else {
                    $keyName = if ($action.Kind -eq 'Enter') { 'Return' } else { 'Tab' }
                    $commandArguments = @{
                        Command = 'wtype'
                        Arguments = @('-k', $keyName)
                        FailureContext = "wtype $($action.Kind.ToLowerInvariant()) key"
                    }
                    Invoke-EccAutoUiNativeCommand @commandArguments
                }
            }
        }
        else {
            $keySpecs = @(ConvertTo-EccAutoUiX11KeySpecs -Expression $Keys)
            foreach ($keySpec in $keySpecs) {
                $commandArguments = @{
                    Command = 'wtype'
                    Arguments = @(ConvertTo-EccAutoUiWtypeKeyArguments -KeySpec $keySpec)
                    FailureContext = "wtype hotkey '$keySpec'"
                }
                Invoke-EccAutoUiNativeCommand @commandArguments
                if ($DelayMs -gt 0) {
                    Start-Sleep -Milliseconds $DelayMs
                }
            }
        }
    }
    elseif ($backend -eq 'wayland-dotool') {
        if ($Literal) {
            $commands = [Collections.Generic.List[string]]::new()
            $commands.Add("typedelay $DelayMs")
            foreach ($action in @(ConvertTo-EccAutoUiLiteralActions -Text $Keys)) {
                if ($action.Kind -eq 'Text') {
                    $commands.Add("type $($action.Text)")
                }
                else {
                    $keyName = if ($action.Kind -eq 'Enter') { 'Return' } else { 'Tab' }
                    $commands.Add("key $keyName")
                }
            }
            ($commands -join [Environment]::NewLine) | & dotool
        }
        else {
            $keySpecs = @(ConvertTo-EccAutoUiX11KeySpecs -Expression $Keys)
            ($keySpecs | ForEach-Object { "key $_" }) -join [Environment]::NewLine | & dotool
        }
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            throw "dotool input failed with exit code $exitCode."
        }
    }
    elseif ($backend -eq 'wayland-ydotool') {
        if ($Literal) {
            foreach ($action in @(ConvertTo-EccAutoUiLiteralActions -Text $Keys)) {
                if ($action.Kind -eq 'Text') {
                    $commandArguments = @{
                        Command = 'ydotool'
                        Arguments = @(
                            'type',
                            '--key-delay',
                            [string] $DelayMs,
                            '--',
                            $action.Text
                        )
                        FailureContext = 'ydotool literal typing'
                    }
                    Invoke-EccAutoUiNativeCommand @commandArguments
                }
                else {
                    $keyName = if ($action.Kind -eq 'Enter') { 'Return' } else { 'Tab' }
                    $keyArguments = @(
                        'key'
                        (ConvertTo-EccAutoUiYdotoolKeyArguments -KeySpec $keyName)
                    )
                    $commandArguments = @{
                        Command = 'ydotool'
                        Arguments = $keyArguments
                        FailureContext = "ydotool $($action.Kind.ToLowerInvariant()) key"
                    }
                    Invoke-EccAutoUiNativeCommand @commandArguments
                }
            }
        }
        else {
            $keySpecs = @(ConvertTo-EccAutoUiX11KeySpecs -Expression $Keys)
            $keyArguments = @(
                'key'
                (ConvertTo-EccAutoUiYdotoolKeyArguments -KeySpec $keySpecs)
            )
            $commandArguments = @{
                Command = 'ydotool'
                Arguments = $keyArguments
                FailureContext = 'ydotool hotkey input'
            }
            Invoke-EccAutoUiNativeCommand @commandArguments
        }
    }
}
