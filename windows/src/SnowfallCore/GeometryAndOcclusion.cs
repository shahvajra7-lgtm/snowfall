using System;
using System.Collections.Generic;

namespace SnowfallCore;

public readonly record struct SimPoint(float X, float Y);

public readonly record struct SimRect
{
    public float X { get; }
    public float Y { get; }
    public float Width { get; }
    public float Height { get; }

    public SimRect(float x, float y, float width, float height)
    {
        X = x;
        Y = y;
        Width = MathF.Max(0f, width);
        Height = MathF.Max(0f, height);
    }

    public float MinX => X;
    public float MaxX => X + Width;
    public float MinY => Y;
    public float MaxY => Y + Height;
    public float MidX => X + Width * 0.5f;
    public float MidY => Y + Height * 0.5f;

    public bool Contains(float px, float py) =>
        px >= MinX && px <= MaxX && py >= MinY && py <= MaxY;

    public bool Intersects(SimRect other) =>
        MinX < other.MaxX && MaxX > other.MinX && MinY < other.MaxY && MaxY > other.MinY;
}

public readonly record struct Span1D(float Start, float End)
{
    public float Length => MathF.Max(0f, End - Start);

    public bool Contains(float x) => x >= Start && x <= End;

    public void SubtractInto(float cutStart, float cutEnd, List<Span1D> output)
    {
        if (cutEnd <= Start || cutStart >= End)
        {
            output.Add(this);
            return;
        }
        if (cutStart > Start)
        {
            output.Add(new Span1D(Start, cutStart));
        }
        if (cutEnd < End)
        {
            output.Add(new Span1D(cutEnd, End));
        }
    }
}

public enum SurfaceKind
{
    Window,
    Taskbar,
    ScreenBottom
}

public readonly record struct SurfaceID(SurfaceKind Kind, ulong WindowHandle = 0)
{
    public static SurfaceID ForWindow(ulong hwnd) => new(SurfaceKind.Window, hwnd);
    public static readonly SurfaceID Taskbar = new(SurfaceKind.Taskbar, 0);
    public static readonly SurfaceID ScreenBottom = new(SurfaceKind.ScreenBottom, 0);
}

public readonly record struct WindowSnapshot(
    ulong Id,
    string OwnerName,
    SimRect Frame,
    bool IsFullscreen = false
);

public sealed class DisplayLayout
{
    public SimPoint ScreenSize { get; set; }
    public SimRect? TaskbarRect { get; set; }
    public bool HasFullscreenApp { get; set; }
    public List<WindowSnapshot> Windows { get; set; } = new();

    public DisplayLayout(
        SimPoint screenSize,
        SimRect? taskbarRect = null,
        bool hasFullscreenApp = false,
        List<WindowSnapshot>? windows = null)
    {
        ScreenSize = screenSize;
        TaskbarRect = taskbarRect;
        HasFullscreenApp = hasFullscreenApp;
        if (windows != null)
        {
            Windows = windows;
        }
    }
}

public static class WindowsCoordinateMapper
{
    /// Converts a physical pixel rectangle (Win32 DWMWA_EXTENDED_FRAME_BOUNDS / GetWindowRect)
    /// into screen-local DIPs relative to a monitor's physical bounds and DPI scale.
    public static SimRect PhysicalRectToScreenLocal(
        int left, int top, int right, int bottom,
        int screenLeft, int screenTop, float dpiScale)
    {
        float safeScale = MathF.Max(0.5f, dpiScale);
        return new SimRect(
            (left - screenLeft) / safeScale,
            (top - screenTop) / safeScale,
            (right - left) / safeScale,
            (bottom - top) / safeScale
        );
    }

    public static SimPoint PhysicalPointToScreenLocal(
        int physX, int physY,
        int screenLeft, int screenTop, float dpiScale)
    {
        float safeScale = MathF.Max(0.5f, dpiScale);
        return new SimPoint(
            (physX - screenLeft) / safeScale,
            (physY - screenTop) / safeScale
        );
    }
}

public readonly record struct ResolvedWindowSpans(
    WindowSnapshot Window,
    List<Span1D> TopSpans,
    List<Span1D> BottomSpans
);

public static class OcclusionSolver
{
    public static List<ResolvedWindowSpans> ResolveWindowSpans(
        IReadOnlyList<WindowSnapshot> windowsFrontToBack,
        float screenWidth,
        float screenHeight,
        float cornerInset = 6.0f,
        float minSpanWidth = 16.0f)
    {
        var resolved = new List<ResolvedWindowSpans>(windowsFrontToBack.Count);
        var occluders = new List<SimRect>(windowsFrontToBack.Count);

        for (int idx = 0; idx < windowsFrontToBack.Count; idx++)
        {
            var win = windowsFrontToBack[idx];
            var f = win.Frame;
            float inset = MathF.Min(cornerInset, f.Width * 0.15f);
            float left = MathF.Max(0f, f.MinX + inset);
            float right = MathF.Min(screenWidth, f.MaxX - inset);

            var topSpans = new List<Span1D>();
            var bottomSpans = new List<Span1D>();

            if (right - left >= minSpanWidth)
            {
                if (f.MinY >= -2.0f && f.MinY <= screenHeight - 8.0f)
                {
                    topSpans = SubtractOccluders(
                        new Span1D(left, right),
                        edgeY: f.MinY,
                        toleranceY: 3.0f,
                        occluders: occluders,
                        minSpanWidth: minSpanWidth
                    );
                }

                if (f.MaxY >= 20.0f && f.MaxY <= screenHeight - 10.0f)
                {
                    bottomSpans = SubtractOccluders(
                        new Span1D(left, right),
                        edgeY: f.MaxY,
                        toleranceY: 4.0f,
                        occluders: occluders,
                        minSpanWidth: minSpanWidth
                    );
                }
            }

            resolved.Add(new ResolvedWindowSpans(win, topSpans, bottomSpans));
            occluders.Add(f);
        }

        return resolved;
    }

    public static List<Span1D> SubtractOccluders(
        Span1D initial,
        float edgeY,
        float toleranceY,
        IReadOnlyList<SimRect> occluders,
        float minSpanWidth)
    {
        var spans = new List<Span1D> { initial };
        var next = new List<Span1D>();

        for (int i = 0; i < occluders.Count; i++)
        {
            var occ = occluders[i];
            if (occ.MinY > edgeY + toleranceY || occ.MaxY < edgeY - toleranceY)
            {
                continue;
            }
            next.Clear();
            for (int s = 0; s < spans.Count; s++)
            {
                spans[s].SubtractInto(occ.MinX, occ.MaxX, next);
            }
            spans.Clear();
            spans.AddRange(next);
            if (spans.Count == 0) break;
        }

        spans.RemoveAll(s => s.Length < minSpanWidth);
        return spans;
    }
}
