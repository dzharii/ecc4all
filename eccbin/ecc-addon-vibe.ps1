#!/usr/bin/env pwsh
function Initialize-VibeType {
    if (-not $IsWindows) {
        throw "This prototype only works on Windows."
    }

    if ("TerminalBorder.DwmBorderPulse" -as [type]) {
        return
    }

    $source = @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

namespace TerminalBorder
{
    public static class DwmBorderPulse
    {
        private static readonly object Gate = new object();
        private static PulseWorker current;

        public static void StartForForegroundWindow(int framesPerSecond)
        {
            if (framesPerSecond < 2) framesPerSecond = 2;
            if (framesPerSecond > 30) framesPerSecond = 30;

            IntPtr target = Native.GetForegroundWindow();
            if (target == IntPtr.Zero)
            {
                throw new InvalidOperationException("No foreground window was found.");
            }

            target = Native.GetAncestor(target, Native.GA_ROOT);
            if (target == IntPtr.Zero)
            {
                throw new InvalidOperationException("Could not resolve the root target window.");
            }

            lock (Gate)
            {
                StopLocked();

                PulseWorker worker = new PulseWorker(target, framesPerSecond);
                current = worker;
                worker.Start();
            }
        }

        public static void Stop()
        {
            lock (Gate)
            {
                StopLocked();
            }
        }

        private static void StopLocked()
        {
            PulseWorker old = current;
            current = null;

            if (old != null)
            {
                old.Stop();
            }
        }
    }

    internal sealed class PulseWorker
    {
        private readonly IntPtr target;
        private readonly int delayMilliseconds;
        private readonly Thread thread;

        private volatile bool stopRequested;

        public PulseWorker(IntPtr target, int framesPerSecond)
        {
            this.target = target;
            this.delayMilliseconds = Math.Max(16, 1000 / framesPerSecond);

            this.thread = new Thread(this.Run);
            this.thread.IsBackground = true;
            this.thread.Name = "DwmBorderPulse";
        }

        public void Start()
        {
            this.thread.Start();
        }

        public void Stop()
        {
            this.stopRequested = true;
            this.ResetBorder();

            if (Thread.CurrentThread != this.thread && this.thread.IsAlive)
            {
                this.thread.Join(250);
            }
        }

        private void Run()
        {
            double phase = 0.0;

            try
            {
                while (!this.stopRequested && Native.IsWindow(this.target))
                {
                    if (this.IsTargetForeground())
                    {
                        int r;
                        int g;
                        int b;

                        HsvToRgb(phase, 0.95, 1.0, out r, out g, out b);

                        int colorRef = r | (g << 8) | (b << 16);

                        Native.DwmSetWindowAttribute(
                            this.target,
                            Native.DWMWA_BORDER_COLOR,
                            ref colorRef,
                            sizeof(int));

                        phase += 0.02;
                        if (phase >= 1.0)
                        {
                            phase -= 1.0;
                        }
                    }

                    Thread.Sleep(this.delayMilliseconds);
                }
            }
            finally
            {
                this.ResetBorder();
            }
        }

        private bool IsTargetForeground()
        {
            IntPtr foreground = Native.GetForegroundWindow();
            if (foreground == IntPtr.Zero)
            {
                return false;
            }

            foreground = Native.GetAncestor(foreground, Native.GA_ROOT);
            return foreground == this.target;
        }

        private void ResetBorder()
        {
            if (Native.IsWindow(this.target))
            {
                int defaultColor = unchecked((int)0xFFFFFFFF);

                Native.DwmSetWindowAttribute(
                    this.target,
                    Native.DWMWA_BORDER_COLOR,
                    ref defaultColor,
                    sizeof(int));
            }
        }

        private static void HsvToRgb(double h, double s, double v, out int r, out int g, out int b)
        {
            double c = v * s;
            double x = c * (1.0 - Math.Abs((h * 6.0) % 2.0 - 1.0));
            double m = v - c;

            double rp = 0;
            double gp = 0;
            double bp = 0;

            if (h < 1.0 / 6.0)
            {
                rp = c;
                gp = x;
            }
            else if (h < 2.0 / 6.0)
            {
                rp = x;
                gp = c;
            }
            else if (h < 3.0 / 6.0)
            {
                gp = c;
                bp = x;
            }
            else if (h < 4.0 / 6.0)
            {
                gp = x;
                bp = c;
            }
            else if (h < 5.0 / 6.0)
            {
                rp = x;
                bp = c;
            }
            else
            {
                rp = c;
                bp = x;
            }

            r = Clamp((rp + m) * 255.0);
            g = Clamp((gp + m) * 255.0);
            b = Clamp((bp + m) * 255.0);
        }

        private static int Clamp(double value)
        {
            if (value < 0) return 0;
            if (value > 255) return 255;
            return (int)(value + 0.5);
        }
    }

    internal static class Native
    {
        public const int GA_ROOT = 2;
        public const int DWMWA_BORDER_COLOR = 34;

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern IntPtr GetAncestor(IntPtr hWnd, int flags);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hWnd);

        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(
            IntPtr hWnd,
            int attribute,
            ref int attributeValue,
            int attributeSize);
    }
}
'@

    Add-Type -TypeDefinition $source -Language CSharp
}

function Start-Vibe {
    param(
        [ValidateRange(2, 30)]
        [int] $FramesPerSecond = 15
    )

    Initialize-VibeType
    [TerminalBorder.DwmBorderPulse]::StartForForegroundWindow($FramesPerSecond)
    "Vibe started. Stop it with: Stop-Vibe"
}

function Stop-Vibe {
    Initialize-VibeType
    [TerminalBorder.DwmBorderPulse]::Stop()
    "Vibe stopped."
}