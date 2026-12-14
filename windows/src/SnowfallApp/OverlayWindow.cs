using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using SnowfallCore;

namespace SnowfallApp;

internal sealed class SnowmanHitWindow : Window
{
    public Action? Clicked { get; set; }
    private IntPtr _hwnd;

    public SnowmanHitWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        // ~1% alpha ensures Windows delivers hit-test clicks while remaining visually invisible
        Background = new SolidColorBrush(System.Windows.Media.Color.FromArgb(3, 255, 255, 255));
        ShowInTaskbar = false;
        Topmost = true;
        ResizeMode = ResizeMode.NoResize;
        Cursor = System.Windows.Input.Cursors.Hand;
        Width = 52;
        Height = 64;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        _hwnd = new WindowInteropHelper(this).Handle;
        Win32Interop.MakeToolInteractiveOverlay(_hwnd);
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonDown(e);
        Clicked?.Invoke();
    }

    public void PositionPhysical(int left, int top, int width, int height)
    {
        if (!IsVisible) Show();
        if (_hwnd != IntPtr.Zero)
        {
            Win32Interop.SetWindowPos(_hwnd, Win32Interop.HWND_TOPMOST, left, top, width, height, Win32Interop.SWP_NOACTIVATE);
        }
    }
}

public sealed class DisplayOverlayController : IDisposable
{
    public string DeviceName { get; }
    public System.Windows.Forms.Screen Screen { get; private set; }
    public float DpiScale { get; private set; }
    public SnowfallEngine Engine { get; }

    private readonly Window _window;
    private readonly System.Windows.Controls.Image _image;
    private readonly SkiaSnowRenderer _renderer = new();
    private readonly List<SnowmanHitWindow> _hitWindows = new();
    private IntPtr _hwnd;
    private int _topmostRefreshCounter;

    public DisplayOverlayController(System.Windows.Forms.Screen screen, SnowfallConfig config)
    {
        DeviceName = screen.DeviceName;
        Screen = screen;
        DpiScale = Win32Interop.GetMonitorDpiScale(screen);

        var dipSize = new SimPoint(screen.Bounds.Width / DpiScale, screen.Bounds.Height / DpiScale);
        Engine = new SnowfallEngine(dipSize, config.Clone());

        _image = new System.Windows.Controls.Image
        {
            Stretch = Stretch.Fill,
            IsHitTestVisible = false
        };
        RenderOptions.SetBitmapScalingMode(_image, BitmapScalingMode.HighQuality);

        _window = new Window
        {
            WindowStyle = WindowStyle.None,
            AllowsTransparency = true,
            Background = System.Windows.Media.Brushes.Transparent,
            ShowInTaskbar = false,
            Topmost = true,
            ResizeMode = ResizeMode.NoResize,
            IsHitTestVisible = false,
            Content = _image
        };

        _window.SourceInitialized += (_, _) =>
        {
            _hwnd = new WindowInteropHelper(_window).Handle;
            Win32Interop.MakeClickThroughOverlay(_hwnd);
            ApplyPhysicalBounds();
        };

        EnsureRendererSize(dipSize);
    }

    public void UpdateScreen(System.Windows.Forms.Screen screen)
    {
        Screen = screen;
        DpiScale = Win32Interop.GetMonitorDpiScale(screen);
        var dipSize = new SimPoint(screen.Bounds.Width / DpiScale, screen.Bounds.Height / DpiScale);
        Engine.UpdateScreenSize(dipSize);
        EnsureRendererSize(dipSize);
        ApplyPhysicalBounds();
    }

    private void EnsureRendererSize(SimPoint dipSize)
    {
        int w = Math.Max(1, (int)MathF.Round(dipSize.X));
        int h = Math.Max(1, (int)MathF.Round(dipSize.Y));
        if (_renderer.EnsureSize(w, h))
        {
            _image.Source = _renderer.Bitmap;
        }
    }

    private void ApplyPhysicalBounds()
    {
        if (_hwnd == IntPtr.Zero) return;
        var b = Screen.Bounds;
        Win32Interop.SetWindowPos(_hwnd, Win32Interop.HWND_TOPMOST, b.Left, b.Top, b.Width, b.Height, Win32Interop.SWP_NOACTIVATE);
    }

    public void Show()
    {
        if (!_window.IsVisible)
        {
            _window.Show();
            ApplyPhysicalBounds();
        }
    }

    public RenderFrameData StepAndRender(float dt, DisplayLayout layout, SimPoint? cursorPos, bool isLeftDown, bool isAltDown, bool isOnBattery)
    {
        var frame = Engine.Step(dt, layout, cursorPos, isLeftDown, isAltDown, isOnBattery);
        _renderer.Render(frame);
        SyncHitWindows(frame);

        if (++_topmostRefreshCounter >= 60)
        {
            _topmostRefreshCounter = 0;
            ApplyPhysicalBounds();
        }
        return frame;
    }

    private void SyncHitWindows(RenderFrameData frame)
    {
        var rects = frame.InteractiveSnowmanRects;
        bool shouldShow = Engine.Config.IsRunning && Engine.Config.SnowmenEnabled && !frame.IsPausedForFullscreen;
        if (!shouldShow || rects.Count == 0)
        {
            for (int i = 0; i < _hitWindows.Count; i++)
            {
                if (_hitWindows[i].IsVisible) _hitWindows[i].Hide();
            }
            return;
        }

        while (_hitWindows.Count < rects.Count)
        {
            _hitWindows.Add(new SnowmanHitWindow());
        }

        var b = Screen.Bounds;
        for (int i = 0; i < _hitWindows.Count; i++)
        {
            var hw = _hitWindows[i];
            if (i < rects.Count)
            {
                var r = rects[i];
                int px = b.Left + (int)MathF.Round(r.X * DpiScale);
                int py = b.Top + (int)MathF.Round(r.Y * DpiScale);
                int pw = Math.Max(20, (int)MathF.Round(r.Width * DpiScale));
                int ph = Math.Max(20, (int)MathF.Round(r.Height * DpiScale));
                var center = new SimPoint(r.MidX, r.MidY);
                hw.Clicked = () => Engine.KnockDownSnowman(center);
                hw.PositionPhysical(px, py, pw, ph);
            }
            else if (hw.IsVisible)
            {
                hw.Hide();
            }
        }
    }

    public void Dispose()
    {
        for (int i = 0; i < _hitWindows.Count; i++)
        {
            _hitWindows[i].Close();
        }
        _hitWindows.Clear();
        _window.Close();
        _renderer.Dispose();
    }
}
