#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Captures the current foreground window as a PNG and writes matching sidecar metadata.

.DESCRIPTION
Captures the visible pixels of the active foreground window and records the selected window title, handle, bounds, process ID, thread ID, process name, and executable path when available. The tool writes a PNG image and a same-stem .meta.json file, then returns compact JSON to stdout.

This utility is intended for ECC Auto UI validation flows where an agent needs to inspect the application the user is currently working in, verify visible UI state, or collect a focused screenshot without capturing the entire desktop.

.PARAMETER OutputDirectory
Directory where the PNG and metadata sidecar are written. Defaults to the current directory.

.EXAMPLE
pwsh -File .\ecc-util-autoui-screenshot-desktop-active-window.ps1
#>
param(
    [Parameter(Position = 0)]
    [string]$OutputDirectory = (Get-Location).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

$ToolName = 'ecc-util-autoui-screenshot-desktop-active-window'
$ToolVersion = '0.3.0'
$MetadataSchemaName = 'desktop-screenshot-sidecar'
$MetadataSchemaVersion = 1
$ImagePixelFormatName = 'Format32bppArgb'

if (-not $IsWindows) {
    throw 'Desktop capture is unsupported on Linux. This command requires Windows.'
}

if (-not ('ScreenshotDesktopActiveWindowV3.Native' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace ScreenshotDesktopActiveWindowV3 {
    public static class Native {
        [StructLayout(LayoutKind.Sequential)]
        public struct RECT {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("dwmapi.dll")]
        public static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);
    }
}
"@
}

function Enable-DpiAwareness {
    try {
        if ([ScreenshotDesktopActiveWindowV3.Native]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
            return 'SetProcessDpiAwarenessContext:PER_MONITOR_AWARE_V2'
        }
    } catch {
    }

    try {
        if ([ScreenshotDesktopActiveWindowV3.Native]::SetProcessDPIAware()) {
            return 'SetProcessDPIAware'
        }
    } catch {
    }

    'unconfirmed'
}

$DpiAwareness = Enable-DpiAwareness

Add-Type -AssemblyName System.Windows.Forms
try {
    Add-Type -AssemblyName System.Drawing.Common -ErrorAction Stop
} catch {
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
}

function ConvertTo-RectObject {
    param([Parameter(Mandatory)] [System.Drawing.Rectangle]$Rectangle)

    [ordered]@{
        x = $Rectangle.Left
        y = $Rectangle.Top
        width = $Rectangle.Width
        height = $Rectangle.Height
        left = $Rectangle.Left
        top = $Rectangle.Top
        right = $Rectangle.Right
        bottom = $Rectangle.Bottom
    }
}

function Test-RectEqual {
    param(
        [Parameter(Mandatory)] [System.Drawing.Rectangle]$A,
        [Parameter(Mandatory)] [System.Drawing.Rectangle]$B
    )

    $A.Left -eq $B.Left -and
    $A.Top -eq $B.Top -and
    $A.Width -eq $B.Width -and
    $A.Height -eq $B.Height
}

function Test-RectUsable {
    param([Parameter(Mandatory)] $Rect)

    (($Rect.Right - $Rect.Left) -gt 0) -and (($Rect.Bottom - $Rect.Top) -gt 0)
}

function Get-DesktopInfo {
    $screens = [System.Windows.Forms.Screen]::AllScreens
    if ($screens.Count -lt 1) {
        throw 'No screens were detected.'
    }

    $virtualBounds = $screens[0].Bounds
    for ($i = 1; $i -lt $screens.Count; $i++) {
        $virtualBounds = [System.Drawing.Rectangle]::Union($virtualBounds, $screens[$i].Bounds)
    }

    $screenObjects = @()
    foreach ($screen in $screens) {
        $screenObjects += [ordered]@{
            deviceName = $screen.DeviceName
            primary = $screen.Primary
            bounds = ConvertTo-RectObject -Rectangle $screen.Bounds
            workingArea = ConvertTo-RectObject -Rectangle $screen.WorkingArea
            bitsPerPixel = $screen.BitsPerPixel
        }
    }

    [ordered]@{
        virtualBounds = ConvertTo-RectObject -Rectangle $virtualBounds
        screenCount = $screens.Count
        screens = $screenObjects
    }
}

function Get-HostInfo {
    $processPath = $null
    try { $processPath = [Environment]::ProcessPath } catch {}

    [ordered]@{
        computerName = $env:COMPUTERNAME
        userName = [Environment]::UserName
        userDomainName = [Environment]::UserDomainName
        osVersion = [Environment]::OSVersion.VersionString
        powerShellVersion = $PSVersionTable.PSVersion.ToString()
        processId = $PID
        processPath = $processPath
        currentDirectory = (Get-Location).Path
    }
}

function ConvertTo-SafeFileSegment {
    param(
        [string]$Text,
        [string]$Fallback = ''
    )

    if (Test-EccStringBlank $Text) {
        return $Fallback
    }

    $invalid = ConvertTo-EccRegexLiteral (-join [System.IO.Path]::GetInvalidFileNameChars())
    $safe = [System.Text.RegularExpressions.Regex]::Replace($Text, "[$invalid]+", '_')
    $safe = [System.Text.RegularExpressions.Regex]::Replace($safe.Trim(), '\s+', '_')

    if (Test-EccStringBlank $safe) {
        $safe = $Fallback
    }

    if ($safe.Length -gt 60) {
        $safe = $safe.Substring(0, 60).TrimEnd('_')
    }

    $safe
}

function New-TimeSnapshot {
    $utc = [DateTimeOffset]::UtcNow
    $local = [DateTimeOffset]::Now

    [ordered]@{
        utc = $utc.ToString('o')
        local = $local.ToString('o')
        unixTimeSeconds = $utc.ToUnixTimeSeconds()
        unixTimeMilliseconds = $utc.ToUnixTimeMilliseconds()
        dotNetUtcTicks = $utc.Ticks
        stopwatchTimestamp = [System.Diagnostics.Stopwatch]::GetTimestamp()
        stopwatchFrequency = [System.Diagnostics.Stopwatch]::Frequency
    }
}

function New-CapturePaths {
    param(
        [Parameter(Mandatory)] [string]$Directory,
        [Parameter(Mandatory)] [string]$Prefix,
        [string]$NameSegment
    )

    $fullDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Directory)
    New-EccDirectory $fullDirectory

    $now = [DateTimeOffset]::UtcNow
    $timestamp = $now.ToString("yyyyMMdd'T'HHmmssfffffff'Z'")
    $unixMilliseconds = $now.ToUnixTimeMilliseconds()
    $runId = [Guid]::NewGuid().ToString('N').Substring(0, 8)
    $safeNameSegment = ConvertTo-SafeFileSegment -Text $NameSegment -Fallback ''

    if (Test-EccStringBlank $safeNameSegment) {
        $stem = '{0}_{1}_{2}_{3}_{4}' -f $Prefix, $timestamp, $unixMilliseconds, $PID, $runId
    } else {
        $stem = '{0}_{1}_{2}_{3}_{4}_{5}' -f $Prefix, $safeNameSegment, $timestamp, $unixMilliseconds, $PID, $runId
    }

    [ordered]@{
        directory = $fullDirectory
        stem = $stem
        imagePath = Join-EccPath $fullDirectory ($stem + '.png')
        metadataPath = Join-EccPath $fullDirectory ($stem + '.meta.json')
        timestampUtcFileSegment = $timestamp
        unixTimeMillisecondsFileSegment = $unixMilliseconds
        processIdFileSegment = $PID
        runIdFileSegment = $runId
    }
}

function Save-ScreenRectangle {
    param(
        [Parameter(Mandatory)] [System.Drawing.Rectangle]$Rectangle,
        [Parameter(Mandatory)] [string]$Path
    )

    if ($Rectangle.Width -le 0 -or $Rectangle.Height -le 0) {
        throw 'Capture rectangle is empty.'
    }

    $bitmap = $null
    $graphics = $null

    try {
        $bitmap = [System.Drawing.Bitmap]::new(
            $Rectangle.Width,
            $Rectangle.Height,
            [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
        )

        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen(
            $Rectangle.Left,
            $Rectangle.Top,
            0,
            0,
            $Rectangle.Size,
            [System.Drawing.CopyPixelOperation]::SourceCopy
        )

        $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        if ($graphics) { $graphics.Dispose() }
        if ($bitmap) { $bitmap.Dispose() }
    }
}

function New-ImageFileInfo {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [System.Drawing.Rectangle]$CapturedRectangle
    )

    $item = Get-Item -LiteralPath $Path
    $hash = Get-FileHash -LiteralPath $Path -Algorithm SHA256

    [ordered]@{
        path = $item.FullName
        name = $item.Name
        extension = $item.Extension
        sizeBytes = $item.Length
        sha256 = $hash.Hash.ToLowerInvariant()
        format = 'png'
        width = $CapturedRectangle.Width
        height = $CapturedRectangle.Height
        pixelFormat = $ImagePixelFormatName
    }
}

function Write-MetadataFile {
    param(
        [Parameter(Mandatory)] [object]$Metadata,
        [Parameter(Mandatory)] [string]$Path
    )

    Write-EccJsonFile -Path $Path -Value $Metadata -Depth 32
}

function Get-WindowTitle {
    param([Parameter(Mandatory)] [IntPtr]$Handle)

    $length = [ScreenshotDesktopActiveWindowV3.Native]::GetWindowTextLength($Handle)
    if ($length -le 0) {
        return ''
    }

    $builder = [System.Text.StringBuilder]::new($length + 1)
    [void][ScreenshotDesktopActiveWindowV3.Native]::GetWindowText($Handle, $builder, $builder.Capacity)
    $builder.ToString()
}

function Get-WindowBounds {
    param([Parameter(Mandatory)] [IntPtr]$Handle)

    $rect = [ScreenshotDesktopActiveWindowV3.Native+RECT]::new()
    $rectSize = [System.Runtime.InteropServices.Marshal]::SizeOf($rect)

    $dwmResult = [ScreenshotDesktopActiveWindowV3.Native]::DwmGetWindowAttribute($Handle, 9, [ref]$rect, $rectSize)
    if ($dwmResult -eq 0 -and (Test-RectUsable -Rect $rect)) {
        return [System.Drawing.Rectangle]::FromLTRB($rect.Left, $rect.Top, $rect.Right, $rect.Bottom)
    }

    $rect = [ScreenshotDesktopActiveWindowV3.Native+RECT]::new()
    if (-not [ScreenshotDesktopActiveWindowV3.Native]::GetWindowRect($Handle, [ref]$rect)) {
        throw 'Could not read the active window bounds.'
    }

    if (-not (Test-RectUsable -Rect $rect)) {
        throw 'The active window bounds are empty.'
    }

    [System.Drawing.Rectangle]::FromLTRB($rect.Left, $rect.Top, $rect.Right, $rect.Bottom)
}

function Get-WindowProcessInfo {
    param([Parameter(Mandatory)] [IntPtr]$Handle)

    $processIdUnsigned = [uint32]0
    $threadIdUnsigned = [ScreenshotDesktopActiveWindowV3.Native]::GetWindowThreadProcessId($Handle, [ref]$processIdUnsigned)
    $processId = [int]$processIdUnsigned
    $threadId = [int64]$threadIdUnsigned
    $processName = $null
    $mainWindowTitle = $null
    $executablePath = $null

    if ($processId -gt 0) {
        $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
        if ($null -ne $process) {
            $processName = $process.ProcessName
            $mainWindowTitle = $process.MainWindowTitle
            try { $executablePath = $process.MainModule.FileName } catch {}
        }
    }

    [ordered]@{
        processId = $processId
        threadId = $threadId
        processName = $processName
        executablePath = $executablePath
        mainWindowTitle = $mainWindowTitle
    }
}

$operationStarted = New-TimeSnapshot
$operationStartSw = [System.Diagnostics.Stopwatch]::GetTimestamp()
$desktop = Get-DesktopInfo
$virtual = [System.Drawing.Rectangle]::new(
    $desktop.virtualBounds.x,
    $desktop.virtualBounds.y,
    $desktop.virtualBounds.width,
    $desktop.virtualBounds.height
)

$handle = [ScreenshotDesktopActiveWindowV3.Native]::GetForegroundWindow()
if ($handle -eq [IntPtr]::Zero) {
    throw 'No foreground window was found.'
}

$wasMinimized = [ScreenshotDesktopActiveWindowV3.Native]::IsIconic($handle)
if ($wasMinimized) {
    throw 'The foreground window is minimized. Restore it before taking the screenshot.'
}

$title = Get-WindowTitle -Handle $handle
$windowBounds = Get-WindowBounds -Handle $handle
$captureBounds = [System.Drawing.Rectangle]::Intersect($windowBounds, $virtual)
if ($captureBounds.Width -le 0 -or $captureBounds.Height -le 0) {
    throw 'The active window does not intersect the virtual desktop.'
}

$wasClamped = -not (Test-RectEqual -A $windowBounds -B $captureBounds)
$processInfo = Get-WindowProcessInfo -Handle $handle
$paths = New-CapturePaths -Directory $OutputDirectory -Prefix $ToolName -NameSegment $title
Save-ScreenRectangle -Rectangle $captureBounds -Path $paths.imagePath
$imageInfo = New-ImageFileInfo -Path $paths.imagePath -CapturedRectangle $captureBounds
$operationEndSw = [System.Diagnostics.Stopwatch]::GetTimestamp()
$operationEnded = New-TimeSnapshot
$durationMs = [Math]::Round((($operationEndSw - $operationStartSw) * 1000.0) / [System.Diagnostics.Stopwatch]::Frequency, 3)

$metadataPathItem = [System.IO.FileInfo]::new($paths.metadataPath)
$metadata = [ordered]@{
    schema = [ordered]@{
        name = $MetadataSchemaName
        version = $MetadataSchemaVersion
    }
    status = 'ok'
    tool = [ordered]@{
        name = $ToolName
        version = $ToolVersion
        scriptPath = $PSCommandPath
        parameters = [ordered]@{
            outputDirectory = $OutputDirectory
        }
    }
    timing = [ordered]@{
        operationStarted = $operationStarted
        operationEnded = $operationEnded
        durationMilliseconds = $durationMs
    }
    files = [ordered]@{
        image = $imageInfo
        metadata = [ordered]@{
            path = $metadataPathItem.FullName
            name = $metadataPathItem.Name
            extension = $metadataPathItem.Extension
        }
    }
    naming = [ordered]@{
        stem = $paths.stem
        timestampUtcFileSegment = $paths.timestampUtcFileSegment
        unixTimeMillisecondsFileSegment = $paths.unixTimeMillisecondsFileSegment
        processIdFileSegment = $paths.processIdFileSegment
        runIdFileSegment = $paths.runIdFileSegment
    }
    host = Get-HostInfo
    desktop = $desktop
    coordinateSystem = [ordered]@{
        unit = 'physical-screen-pixel'
        origin = 'virtual-desktop-upper-left'
        dpiAwarenessRequest = $DpiAwareness
    }
    capture = [ordered]@{
        kind = 'active-window'
        method = 'Graphics.CopyFromScreen'
        visibleScreenPixels = $true
        requestedSource = ConvertTo-RectObject -Rectangle $windowBounds
        source = ConvertTo-RectObject -Rectangle $captureBounds
        wasClampedToDesktop = $wasClamped
        destinationImage = ConvertTo-RectObject -Rectangle ([System.Drawing.Rectangle]::new(0, 0, $captureBounds.Width, $captureBounds.Height))
    }
    target = [ordered]@{
        type = 'window'
        selection = [ordered]@{
            mode = 'foreground-window'
        }
        handleHex = ('0x{0:X}' -f $handle.ToInt64())
        title = $title
        bounds = ConvertTo-RectObject -Rectangle $windowBounds
        wasMinimized = $wasMinimized
        process = $processInfo
    }
    color = [ordered]@{
        imagePixelFormat = $ImagePixelFormatName
        source = 'screen'
        alphaMeaning = 'screen capture saved as 32bpp ARGB; screen pixels are expected to be visually opaque'
    }
}

Write-MetadataFile -Metadata $metadata -Path $paths.metadataPath

[ordered]@{
    imagePath = $paths.imagePath
    metadataPath = $paths.metadataPath
    captureKind = 'active-window'
    sha256 = $imageInfo.sha256
} | ConvertTo-Json -Compress
