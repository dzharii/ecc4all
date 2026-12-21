#!/usr/bin/env pwsh
#requires -Version 7.0
<#
.SYNOPSIS
Captures a rectangular desktop region as a PNG and writes matching sidecar metadata.

.DESCRIPTION
Captures a deterministic rectangle from the Windows virtual desktop using physical screen pixel coordinates. The region is specified with -X, -Y, -Width, and -Height. If no coordinates are provided, the full virtual desktop is captured. If X and Y are provided but width or height is omitted, the capture extends to the right or bottom edge of the virtual desktop. By default, the requested rectangle is clamped to the virtual desktop; use -NoClamp to request exact behavior.

The sidecar metadata records both the requested source rectangle and the actual captured source rectangle. This utility is intended for iterative agent workflows where an initial desktop or window screenshot is analyzed, then a smaller area is recaptured for higher precision.

.PARAMETER X
Left source coordinate. Defaults to the virtual desktop left.

.PARAMETER Y
Top source coordinate. Defaults to the virtual desktop top.

.PARAMETER Width
Requested width. Defaults to the virtual desktop right minus X.

.PARAMETER Height
Requested height. Defaults to the virtual desktop bottom minus Y.

.PARAMETER OutputDirectory
Directory where the PNG and metadata sidecar are written. Defaults to the current directory.

.PARAMETER NoClamp
Do not clamp the requested region to the virtual desktop; fail if the exact rectangle is invalid.

.EXAMPLE
pwsh -File .\ecc-util-autoui-screenshot-desktop-region.ps1 -X 100 -Y 100 -Width 900 -Height 600

.EXAMPLE
pwsh -File .\ecc-util-autoui-screenshot-desktop-region.ps1 -X 100 -Y 100
#>
param(
    [System.Nullable[int]]$X,
    [System.Nullable[int]]$Y,
    [System.Nullable[int]]$Width,
    [System.Nullable[int]]$Height,

    [string]$OutputDirectory = (Get-Location).Path,

    [switch]$NoClamp
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

$ToolName = 'ecc-util-autoui-screenshot-desktop-region'
$ToolVersion = '0.3.0'
$MetadataSchemaName = 'desktop-screenshot-sidecar'
$MetadataSchemaVersion = 1
$ImagePixelFormatName = 'Format32bppArgb'

$xProvided = $PSBoundParameters.ContainsKey('X')
$yProvided = $PSBoundParameters.ContainsKey('Y')
$widthProvided = $PSBoundParameters.ContainsKey('Width')
$heightProvided = $PSBoundParameters.ContainsKey('Height')

if (-not $IsWindows) {
    throw 'Desktop capture is unsupported on Linux. This command requires Windows.'
}

if (-not ('ScreenshotDesktopRegionV3.Native' -as [type])) {
    Add-Type @"
using System;
using System.Runtime.InteropServices;

namespace ScreenshotDesktopRegionV3 {
    public static class Native {
        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        [DllImport("user32.dll")]
        public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);
    }
}
"@
}

function Enable-DpiAwareness {
    try {
        if ([ScreenshotDesktopRegionV3.Native]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
            return 'SetProcessDpiAwarenessContext:PER_MONITOR_AWARE_V2'
        }
    } catch {
    }

    try {
        if ([ScreenshotDesktopRegionV3.Native]::SetProcessDPIAware()) {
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

function Get-ProvidedNullableInt {
    param(
        [Parameter(Mandatory)] [bool]$Provided,
        [System.Nullable[int]]$Value,
        [Parameter(Mandatory)] [int]$DefaultValue
    )

    if ($Provided) {
        return [int]$Value
    }

    $DefaultValue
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

$requestX = Get-ProvidedNullableInt -Provided $xProvided -Value $X -DefaultValue $virtual.Left
$requestY = Get-ProvidedNullableInt -Provided $yProvided -Value $Y -DefaultValue $virtual.Top

if ($widthProvided) {
    $requestWidth = [int]$Width
} else {
    $requestWidth = $virtual.Right - $requestX
}

if ($heightProvided) {
    $requestHeight = [int]$Height
} else {
    $requestHeight = $virtual.Bottom - $requestY
}

if ($requestWidth -le 0) {
    throw 'Width must be greater than zero, or must default to a positive width inside the virtual desktop.'
}

if ($requestHeight -le 0) {
    throw 'Height must be greater than zero, or must default to a positive height inside the virtual desktop.'
}

$requestedBounds = [System.Drawing.Rectangle]::new($requestX, $requestY, $requestWidth, $requestHeight)

if ($NoClamp) {
    $captureBounds = $requestedBounds
    $wasClamped = $false
    $clampMode = 'none'
} else {
    $captureBounds = [System.Drawing.Rectangle]::Intersect($requestedBounds, $virtual)
    if ($captureBounds.Width -le 0 -or $captureBounds.Height -le 0) {
        throw 'Requested region does not intersect the virtual desktop.'
    }
    $wasClamped = -not (Test-RectEqual -A $requestedBounds -B $captureBounds)
    $clampMode = 'virtual-desktop'
}

$nameSegment = 'x{0}_y{1}_w{2}_h{3}' -f $captureBounds.Left, $captureBounds.Top, $captureBounds.Width, $captureBounds.Height
$paths = New-CapturePaths -Directory $OutputDirectory -Prefix $ToolName -NameSegment $nameSegment
Save-ScreenRectangle -Rectangle $captureBounds -Path $paths.imagePath
$imageInfo = New-ImageFileInfo -Path $paths.imagePath -CapturedRectangle $captureBounds
$operationEndSw = [System.Diagnostics.Stopwatch]::GetTimestamp()
$operationEnded = New-TimeSnapshot
$durationMs = [Math]::Round((($operationEndSw - $operationStartSw) * 1000.0) / [System.Diagnostics.Stopwatch]::Frequency, 3)

$parameterX = $null
$parameterY = $null
$parameterWidth = $null
$parameterHeight = $null
if ($xProvided) { $parameterX = [int]$X }
if ($yProvided) { $parameterY = [int]$Y }
if ($widthProvided) { $parameterWidth = [int]$Width }
if ($heightProvided) { $parameterHeight = [int]$Height }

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
            x = $parameterX
            y = $parameterY
            width = $parameterWidth
            height = $parameterHeight
            outputDirectory = $OutputDirectory
            noClamp = [bool]$NoClamp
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
        kind = 'region'
        method = 'Graphics.CopyFromScreen'
        visibleScreenPixels = $true
        requestedSource = ConvertTo-RectObject -Rectangle $requestedBounds
        source = ConvertTo-RectObject -Rectangle $captureBounds
        wasClampedToDesktop = $wasClamped
        clampMode = $clampMode
        destinationImage = ConvertTo-RectObject -Rectangle ([System.Drawing.Rectangle]::new(0, 0, $captureBounds.Width, $captureBounds.Height))
    }
    target = $null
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
    captureKind = 'region'
    sha256 = $imageInfo.sha256
} | ConvertTo-Json -Compress
