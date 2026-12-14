using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Reflection;
using System.Windows.Threading;
using Microsoft.Win32;
using SnowfallCore;

namespace SnowfallApp;

public sealed class SnowfallAppController : IDisposable
{
    public SnowfallConfig Config { get; }
    public int ActiveFlakeCount { get; private set; }
    public int ActiveIcicleCount { get; private set; }
    public int ActiveSnowmanCount { get; private set; }
    public bool IsPausedForFullscreen { get; private set; }

    private readonly WindowsObserver _observer = new();
    private readonly Dictionary<string, DisplayOverlayController> _overlays = new();
    private readonly System.Windows.Forms.NotifyIcon _trayIcon;
    private readonly TrayPopupWindow _popupWindow;
    private readonly DispatcherTimer _timer;
    private readonly Stopwatch _stopwatch = Stopwatch.StartNew();

    private double _lastFrameSec;
    private double _lastStatsSec;
    private double _lastBatteryCheckSec;
    private bool _cachedBattery;
    private bool _disposed;

    private const string StartupRunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string StartupValueName = "SnowfallWindows";

    public SnowfallAppController()
    {
        Config = SnowfallConfigStore.Load();
        _popupWindow = new TrayPopupWindow(this);
        _trayIcon = CreateTrayIcon();

        RebuildOverlays();

        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;

        _lastFrameSec = _stopwatch.Elapsed.TotalSeconds;
        _timer = new DispatcherTimer(DispatcherPriority.Render)
        {
            Interval = TimeSpan.FromMilliseconds(16)
        };
        _timer.Tick += OnFrameTick;
        UpdateTimerFPS();
        _timer.Start();
    }

    private System.Windows.Forms.NotifyIcon CreateTrayIcon()
    {
        Icon icon = SystemIcons.Application;
        try
        {
            using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("SnowfallApp.Assets.Snowfall.ico");
            if (stream != null)
            {
                icon = new Icon(stream);
            }
        }
        catch
        {
            // Keep default icon fallback
        }

        var menu = new System.Windows.Forms.ContextMenuStrip();
        menu.Items.Add("Show Controls", null, (_, _) => _popupWindow.ShowNearTray());
        menu.Items.Add("Pause / Resume", null, (_, _) =>
        {
            Config.IsRunning = !Config.IsRunning;
            NotifyConfigChanged();
            _popupWindow.SyncFromController();
        });
        menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
        menu.Items.Add("Roll Snowman", null, (_, _) => SpawnSnowman());
        menu.Items.Add("Clear Snow (Snowplow)", null, (_, _) => TriggerSnowplowClear());
        menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
        menu.Items.Add("Quit", null, (_, _) => Quit());

        var notify = new System.Windows.Forms.NotifyIcon
        {
            Icon = icon,
            Text = "Snowfall for Windows",
            Visible = true,
            ContextMenuStrip = menu
        };
        notify.MouseUp += (_, e) =>
        {
            if (e.Button == System.Windows.Forms.MouseButtons.Left)
            {
                if (_popupWindow.IsVisible) _popupWindow.Hide();
                else _popupWindow.ShowNearTray();
            }
        };
        return notify;
    }

    public void NotifyConfigChanged()
    {
        SnowfallConfigStore.Save(Config);
        bool multiChanged = (_overlays.Count > 1 && !Config.MultiMonitorEnabled) ||
                            (_overlays.Count <= 1 && Config.MultiMonitorEnabled && System.Windows.Forms.Screen.AllScreens.Length > 1);

        foreach (var ov in _overlays.Values)
        {
            ov.Engine.Config = Config.Clone();
        }
        if (multiChanged) RebuildOverlays();
        UpdateTimerFPS();
        _trayIcon.Text = Config.IsRunning ? "Snowfall for Windows" : "Snowfall (Paused)";
    }

    public void SpawnSnowman()
    {
        var screens = ActiveScreens();
        if (screens.Length == 0) return;
        var layouts = _observer.CaptureLayouts(screens);
        var primary = screens[0];
        if (_overlays.TryGetValue(primary.DeviceName, out var ov) &&
            layouts.TryGetValue(primary.DeviceName, out var layout))
        {
            ov.Engine.SpawnSnowman(layout);
        }
    }

    public void TriggerSnowplowClear()
    {
        var screens = ActiveScreens();
        var layouts = _observer.CaptureLayouts(screens);
        for (int i = 0; i < screens.Length; i++)
        {
            var s = screens[i];
            if (_overlays.TryGetValue(s.DeviceName, out var ov) &&
                layouts.TryGetValue(s.DeviceName, out var layout))
            {
                ov.Engine.TriggerSnowplowClear(layout);
            }
        }
    }

    public bool IsLaunchAtStartupEnabled()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(StartupRunKey, false);
            return key?.GetValue(StartupValueName) is string val && !string.IsNullOrEmpty(val);
        }
        catch
        {
            return false;
        }
    }

    public void SetLaunchAtStartup(bool enable)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(StartupRunKey, true);
            if (key == null) return;
            if (enable)
            {
                string? exePath = Environment.ProcessPath;
                if (!string.IsNullOrEmpty(exePath))
                {
                    key.SetValue(StartupValueName, $"\"{exePath}\"");
                }
            }
            else
            {
                key.DeleteValue(StartupValueName, false);
            }
        }
        catch
        {
            // Ignore registry permission errors
        }
    }

    public void Quit()
    {
        Dispose();
        System.Windows.Application.Current.Shutdown();
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e)
    {
        System.Windows.Application.Current?.Dispatcher.BeginInvoke(RebuildOverlays);
    }

    private System.Windows.Forms.Screen[] ActiveScreens()
    {
        var all = System.Windows.Forms.Screen.AllScreens;
        if (Config.MultiMonitorEnabled) return all;
        var primary = System.Windows.Forms.Screen.PrimaryScreen;
        return primary != null ? new[] { primary } : (all.Length > 0 ? new[] { all[0] } : Array.Empty<System.Windows.Forms.Screen>());
    }

    private void RebuildOverlays()
    {
        var screens = ActiveScreens();
        var desired = new HashSet<string>(StringComparer.Ordinal);

        for (int i = 0; i < screens.Length; i++)
        {
            var s = screens[i];
            desired.Add(s.DeviceName);
            if (_overlays.TryGetValue(s.DeviceName, out var existing))
            {
                existing.UpdateScreen(s);
            }
            else
            {
                var ctrl = new DisplayOverlayController(s, Config);
                ctrl.Show();
                _overlays[s.DeviceName] = ctrl;
            }
        }

        var toRemove = new List<string>();
        foreach (var name in _overlays.Keys)
        {
            if (!desired.Contains(name)) toRemove.Add(name);
        }
        for (int i = 0; i < toRemove.Count; i++)
        {
            if (_overlays.Remove(toRemove[i], out var removed))
            {
                removed.Dispose();
            }
        }
    }

    private void UpdateTimerFPS()
    {
        int ms;
        if (!Config.IsRunning) ms = 80;
        else if (Config.BatterySaverEnabled && _cachedBattery) ms = 33;
        else ms = 16;

        var target = TimeSpan.FromMilliseconds(ms);
        if (_timer.Interval != target) _timer.Interval = target;
    }

    private void OnFrameTick(object? sender, EventArgs e)
    {
        double now = _stopwatch.Elapsed.TotalSeconds;
        float dt = (float)Math.Clamp(now - _lastFrameSec, 0.001, 0.05);
        _lastFrameSec = now;

        if (now - _lastBatteryCheckSec > 4.0)
        {
            _cachedBattery = _observer.IsOnBatteryOrLowPower();
            _lastBatteryCheckSec = now;
            UpdateTimerFPS();
        }

        var screens = ActiveScreens();
        var layouts = _observer.CaptureLayouts(screens);

        int totalFlakes = 0;
        int totalIcicles = 0;
        int totalSnowmen = 0;
        bool anyFullscreen = false;

        for (int i = 0; i < screens.Length; i++)
        {
            var s = screens[i];
            if (!_overlays.TryGetValue(s.DeviceName, out var ov)) continue;
            if (!layouts.TryGetValue(s.DeviceName, out var layout))
            {
                layout = new DisplayLayout(ov.Engine.ScreenSize);
            }

            var (cursor, isLeftDown, isAltDown) = _observer.ReadCursorInput(s, ov.DpiScale);
            var frame = ov.StepAndRender(dt, layout, cursor, isLeftDown, isAltDown, _cachedBattery);

            totalFlakes += frame.ActiveFlakeCount;
            totalIcicles += frame.ActiveIcicleCount;
            totalSnowmen += frame.ActiveSnowmanCount;
            if (frame.IsPausedForFullscreen) anyFullscreen = true;
        }

        if (now - _lastStatsSec >= 0.25)
        {
            _lastStatsSec = now;
            ActiveFlakeCount = totalFlakes;
            ActiveIcicleCount = totalIcicles;
            ActiveSnowmanCount = totalSnowmen;
            IsPausedForFullscreen = anyFullscreen;
            if (_popupWindow.IsVisible)
            {
                _popupWindow.UpdateStats();
            }
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _timer.Stop();
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        foreach (var ov in _overlays.Values) ov.Dispose();
        _overlays.Clear();
        _popupWindow.Close();
        _trayIcon.Visible = false;
        _trayIcon.Dispose();
    }
}
