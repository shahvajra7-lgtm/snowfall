using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using SnowfallCore;

namespace SnowfallApp;

public sealed class WindowsObserver
{
    private readonly uint _ownPid = (uint)Environment.ProcessId;
    private static readonly HashSet<string> IgnoredClasses = new(StringComparer.Ordinal)
    {
        "Progman",
        "WorkerW",
        "Shell_TrayWnd",
        "Shell_SecondaryTrayWnd",
        "Windows.UI.Core.CoreWindow",
        "ForegroundStaging",
        "MultitaskingViewFrame",
        "TaskListThumbnailWnd"
    };

    public bool IsOnBatteryOrLowPower()
    {
        try
        {
            if (Win32Interop.GetSystemPowerStatus(out var status))
            {
                if (status.ACLineStatus == 0 || status.SystemStatusFlag == 1)
                {
                    return true;
                }
            }
        }
        catch
        {
            // Ignore
        }
        return false;
    }

    public (SimPoint? Cursor, bool IsLeftDown, bool IsAltDown) ReadCursorInput(System.Windows.Forms.Screen screen, float dpiScale)
    {
        bool leftDown = (Win32Interop.GetAsyncKeyState(Win32Interop.VK_LBUTTON) & 0x8000) != 0;
        bool altDown = (Win32Interop.GetAsyncKeyState(Win32Interop.VK_MENU) & 0x8000) != 0;
        if (Win32Interop.GetCursorPos(out var pt))
        {
            if (screen.Bounds.Contains(pt.X, pt.Y))
            {
                var local = WindowsCoordinateMapper.PhysicalPointToScreenLocal(pt.X, pt.Y, screen.Bounds.Left, screen.Bounds.Top, dpiScale);
                return (local, leftDown, altDown);
            }
        }
        return (null, leftDown, altDown);
    }

    public Dictionary<string, DisplayLayout> CaptureLayouts(IReadOnlyList<System.Windows.Forms.Screen> screens)
    {
        var rawWindows = new List<(ulong Handle, string ClassName, Win32Interop.RECT Bounds)>();
        var classBuf = new StringBuilder(128);

        Win32Interop.EnumWindows((hwnd, _) =>
        {
            if (!Win32Interop.IsWindowVisible(hwnd) || Win32Interop.IsIconic(hwnd))
                return true;

            Win32Interop.GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid == _ownPid)
                return true;

            long exStyle = Win32Interop.GetWindowLongPtr(hwnd, Win32Interop.GWL_EXSTYLE);
            if ((exStyle & Win32Interop.WS_EX_TOOLWINDOW) != 0)
                return true;

            if (Win32Interop.DwmGetWindowAttribute(hwnd, Win32Interop.DWMWA_CLOAKED, out int cloaked, sizeof(int)) == 0 && cloaked != 0)
                return true;

            classBuf.Clear();
            Win32Interop.GetClassName(hwnd, classBuf, classBuf.Capacity);
            string cls = classBuf.ToString();
            if (IgnoredClasses.Contains(cls))
                return true;

            Win32Interop.RECT rect;
            if (Win32Interop.DwmGetWindowAttribute(hwnd, Win32Interop.DWMWA_EXTENDED_FRAME_BOUNDS, out rect, Marshal.SizeOf<Win32Interop.RECT>()) != 0)
            {
                if (!Win32Interop.GetWindowRect(hwnd, out rect))
                    return true;
            }

            if (rect.Width >= 80 && rect.Height >= 36)
            {
                rawWindows.Add(((ulong)hwnd.ToInt64(), cls, rect));
            }
            return true;
        }, IntPtr.Zero);

        var result = new Dictionary<string, DisplayLayout>(screens.Count);

        for (int sIdx = 0; sIdx < screens.Count; sIdx++)
        {
            var screen = screens[sIdx];
            float scale = Win32Interop.GetMonitorDpiScale(screen);
            var b = screen.Bounds;
            var w = screen.WorkingArea;
            var screenSize = new SimPoint(b.Width / scale, b.Height / scale);

            var windows = new List<WindowSnapshot>();
            bool hasFullscreen = false;

            for (int i = 0; i < rawWindows.Count; i++)
            {
                var rw = rawWindows[i];
                var r = rw.Bounds;
                bool intersects = r.Left < b.Right && r.Right > b.Left && r.Top < b.Bottom && r.Bottom > b.Top;
                if (!intersects) continue;

                var localRect = WindowsCoordinateMapper.PhysicalRectToScreenLocal(r.Left, r.Top, r.Right, r.Bottom, b.Left, b.Top, scale);
                bool coversScreen = r.Left <= b.Left + 2 && r.Top <= b.Top + 2 && r.Right >= b.Right - 2 && r.Bottom >= b.Bottom - 2;
                if (coversScreen)
                {
                    hasFullscreen = true;
                    continue;
                }

                windows.Add(new WindowSnapshot(rw.Handle, rw.ClassName, localRect, false));
            }

            SimRect? taskbarRect = null;
            if (w.Bottom < b.Bottom - 8)
            {
                taskbarRect = WindowsCoordinateMapper.PhysicalRectToScreenLocal(b.Left, w.Bottom, b.Right, b.Bottom, b.Left, b.Top, scale);
            }

            result[screen.DeviceName] = new DisplayLayout(screenSize, taskbarRect, hasFullscreen, windows);
        }

        return result;
    }
}
