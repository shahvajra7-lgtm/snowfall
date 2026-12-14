using System;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using SkiaSharp;
using SnowfallCore;

namespace SnowfallApp;

public sealed class SkiaSnowRenderer : IDisposable
{
    public WriteableBitmap? Bitmap { get; private set; }
    private int _width;
    private int _height;

    private readonly SKPaint _fillPaint = new() { IsAntialias = true, Style = SKPaintStyle.Fill };
    private readonly SKPaint _strokePaint = new() { IsAntialias = true, Style = SKPaintStyle.Stroke, StrokeCap = SKStrokeCap.Round };
    private readonly SKPath _reusablePath = new();

    public bool EnsureSize(int width, int height)
    {
        int w = Math.Max(1, width);
        int h = Math.Max(1, height);
        if (Bitmap != null && _width == w && _height == h)
            return false;

        _width = w;
        _height = h;
        Bitmap = new WriteableBitmap(w, h, 96, 96, PixelFormats.Pbgra32, null);
        return true;
    }

    public void Render(RenderFrameData frame)
    {
        if (Bitmap == null || _width <= 0 || _height <= 0) return;

        Bitmap.Lock();
        try
        {
            var info = new SKImageInfo(_width, _height, SKColorType.Bgra8888, SKAlphaType.Premul);
            using var surface = SKSurface.Create(info, Bitmap.BackBuffer, Bitmap.BackBufferStride);
            if (surface == null) return;

            var canvas = surface.Canvas;
            canvas.Clear(SKColors.Transparent);

            DrawDrifts(canvas, frame);
            DrawIcicles(canvas, frame);
            DrawShapes(canvas, frame);
            DrawFlakes(canvas, frame);

            Bitmap.AddDirtyRect(new Int32Rect(0, 0, _width, _height));
        }
        finally
        {
            Bitmap.Unlock();
        }
    }

    private void DrawDrifts(SKCanvas canvas, RenderFrameData frame)
    {
        var curves = frame.DriftCurves;
        for (int i = 0; i < curves.Count; i++)
        {
            var c = curves[i];
            if (c.TopPoints.Count < 2) continue;

            float minY = c.BaseY - c.MaxHeight;
            _reusablePath.Reset();
            _reusablePath.MoveTo(c.TopPoints[0].X, c.BaseY);
            _reusablePath.LineTo(c.TopPoints[0].X, c.TopPoints[0].Y);

            for (int p = 1; p < c.TopPoints.Count - 1; p++)
            {
                var cur = c.TopPoints[p];
                var next = c.TopPoints[p + 1];
                float midX = (cur.X + next.X) * 0.5f;
                float midY = (cur.Y + next.Y) * 0.5f;
                _reusablePath.QuadTo(cur.X, cur.Y, midX, midY);
            }

            var last = c.TopPoints[^1];
            _reusablePath.LineTo(last.X, last.Y);
            _reusablePath.LineTo(last.X, c.BaseY);
            _reusablePath.Close();

            using var shader = SKShader.CreateLinearGradient(
                new SKPoint(0, minY),
                new SKPoint(0, c.BaseY),
                new[] { new SKColor(252, 254, 255, 250), new SKColor(232, 243, 255, 246), new SKColor(190, 217, 245, 238) },
                new[] { 0.0f, 0.55f, 1.0f },
                SKShaderTileMode.Clamp);

            _fillPaint.Shader = shader;
            _fillPaint.Color = SKColors.White;
            canvas.DrawPath(_reusablePath, _fillPaint);
            _fillPaint.Shader = null;

            // Sunlit top snow crest rim
            _reusablePath.Reset();
            _reusablePath.MoveTo(c.TopPoints[0].X, c.TopPoints[0].Y);
            for (int p = 1; p < c.TopPoints.Count - 1; p++)
            {
                var cur = c.TopPoints[p];
                var next = c.TopPoints[p + 1];
                _reusablePath.QuadTo(cur.X, cur.Y, (cur.X + next.X) * 0.5f, (cur.Y + next.Y) * 0.5f);
            }
            _reusablePath.LineTo(last.X, last.Y);
            _strokePaint.Color = new SKColor(255, 255, 255, 215);
            _strokePaint.StrokeWidth = 1.2f;
            canvas.DrawPath(_reusablePath, _strokePaint);
        }
    }

    private void DrawIcicles(SKCanvas canvas, RenderFrameData frame)
    {
        var icicles = frame.Icicles;
        for (int i = 0; i < icicles.Count; i++)
        {
            var ic = icicles[i];
            float halfW = ic.BaseWidth * 0.5f;
            float midY = ic.BaseY + ic.Length * 0.45f;
            float tipY = ic.BaseY + ic.Length;
            float midHalfW = halfW * 0.52f;
            byte a = (byte)Math.Clamp((int)(ic.Alpha * 230f), 0, 255);

            _reusablePath.Reset();
            _reusablePath.MoveTo(ic.X - halfW, ic.BaseY);
            _reusablePath.LineTo(ic.X + halfW, ic.BaseY);
            _reusablePath.LineTo(ic.X + midHalfW, midY);
            _reusablePath.LineTo(ic.X, tipY);
            _reusablePath.LineTo(ic.X - midHalfW, midY);
            _reusablePath.Close();

            using var shader = SKShader.CreateLinearGradient(
                new SKPoint(ic.X - halfW, ic.BaseY),
                new SKPoint(ic.X + halfW, ic.BaseY),
                new[] { new SKColor(200, 236, 255, a), new SKColor(248, 253, 255, a), new SKColor(175, 222, 248, (byte)(a * 0.85f)) },
                new[] { 0.0f, 0.35f, 1.0f },
                SKShaderTileMode.Clamp);

            _fillPaint.Shader = shader;
            canvas.DrawPath(_reusablePath, _fillPaint);
            _fillPaint.Shader = null;

            // Glossy left highlight streak
            _strokePaint.Color = new SKColor(255, 255, 255, (byte)(a * 0.85f));
            _strokePaint.StrokeWidth = MathF.Max(0.8f, ic.BaseWidth * 0.14f);
            canvas.DrawLine(ic.X - halfW * 0.35f, ic.BaseY + 1f, ic.X - 0.3f, tipY - 2f, _strokePaint);
        }
    }

    private void DrawShapes(SKCanvas canvas, RenderFrameData frame)
    {
        var shapes = frame.Shapes;
        for (int i = 0; i < shapes.Count; i++)
        {
            var s = shapes[i];
            byte a = (byte)Math.Clamp((int)(s.Alpha * s.Color.W * 255f), 0, 255);
            if (a == 0) continue;

            byte cr = (byte)Math.Clamp((int)(s.Color.X * 255f), 0, 255);
            byte cg = (byte)Math.Clamp((int)(s.Color.Y * 255f), 0, 255);
            byte cb = (byte)Math.Clamp((int)(s.Color.Z * 255f), 0, 255);
            var baseCol = new SKColor(cr, cg, cb, a);

            canvas.Save();
            canvas.Translate(s.Center.X, s.Center.Y);
            if (MathF.Abs(s.Rotation) > 0.0001f)
            {
                canvas.RotateRadians(s.Rotation);
            }

            switch (s.ShapeType)
            {
                case SnowShapeType.SnowSphere:
                {
                    float r = MathF.Max(s.HalfSize.X, s.HalfSize.Y);
                    var shadowCol = new SKColor(
                        (byte)Math.Clamp((int)(cr * 0.76f), 0, 255),
                        (byte)Math.Clamp((int)(cg * 0.87f), 0, 255),
                        (byte)Math.Clamp((int)(cb * 0.98f), 0, 255),
                        a);
                    using var grad = SKShader.CreateRadialGradient(
                        new SKPoint(-r * 0.32f, -r * 0.32f),
                        MathF.Max(1f, r * 1.38f),
                        new[] { baseCol, baseCol, shadowCol },
                        new[] { 0.0f, 0.42f, 1.0f },
                        SKShaderTileMode.Clamp);
                    _fillPaint.Shader = grad;
                    canvas.DrawOval(0, 0, s.HalfSize.X, s.HalfSize.Y, _fillPaint);
                    _fillPaint.Shader = null;
                    break;
                }

                case SnowShapeType.Cone:
                {
                    _reusablePath.Reset();
                    _reusablePath.MoveTo(-s.HalfSize.X, -s.HalfSize.Y);
                    _reusablePath.LineTo(s.HalfSize.X, 0f);
                    _reusablePath.LineTo(-s.HalfSize.X, s.HalfSize.Y);
                    _reusablePath.Close();
                    _fillPaint.Color = baseCol;
                    canvas.DrawPath(_reusablePath, _fillPaint);
                    break;
                }

                case SnowShapeType.CoalOrCircle:
                {
                    _fillPaint.Color = baseCol;
                    canvas.DrawOval(0, 0, s.HalfSize.X, s.HalfSize.Y, _fillPaint);
                    if (s.Color.X < 0.25f && s.HalfSize.X >= 1.0f)
                    {
                        _fillPaint.Color = new SKColor(210, 225, 240, (byte)(a * 0.65f));
                        canvas.DrawCircle(-s.HalfSize.X * 0.3f, -s.HalfSize.Y * 0.3f, MathF.Max(0.45f, s.HalfSize.X * 0.28f), _fillPaint);
                    }
                    break;
                }

                case SnowShapeType.ScarfCapsule:
                case SnowShapeType.TwigCapsule:
                {
                    float rad = MathF.Min(s.HalfSize.X, s.HalfSize.Y);
                    _fillPaint.Color = baseCol;
                    canvas.DrawRoundRect(-s.HalfSize.X, -s.HalfSize.Y, s.HalfSize.X * 2f, s.HalfSize.Y * 2f, rad, rad, _fillPaint);
                    break;
                }

                case SnowShapeType.BeveledBox:
                {
                    float rad = MathF.Min(MathF.Min(s.HalfSize.X, s.HalfSize.Y) * 0.35f, 3.2f);
                    var rect = new SKRect(-s.HalfSize.X, -s.HalfSize.Y, s.HalfSize.X, s.HalfSize.Y);
                    if (s.ExtraScalar > 0.5f)
                    {
                        // Cab window glass diagonal sheen
                        using var glassGrad = SKShader.CreateLinearGradient(
                            new SKPoint(-s.HalfSize.X, -s.HalfSize.Y),
                            new SKPoint(s.HalfSize.X, s.HalfSize.Y),
                            new[] { new SKColor(225, 245, 255, a), baseCol, new SKColor((byte)(cr * 0.72f), (byte)(cg * 0.72f), (byte)(cb * 0.72f), a) },
                            new[] { 0.0f, 0.45f, 1.0f },
                            SKShaderTileMode.Clamp);
                        _fillPaint.Shader = glassGrad;
                        canvas.DrawRoundRect(rect, rad, rad, _fillPaint);
                        _fillPaint.Shader = null;
                    }
                    else
                    {
                        _fillPaint.Color = baseCol;
                        canvas.DrawRoundRect(rect, rad, rad, _fillPaint);
                        _strokePaint.Color = new SKColor(255, 255, 255, (byte)(a * 0.22f));
                        _strokePaint.StrokeWidth = 0.8f;
                        canvas.DrawLine(-s.HalfSize.X + rad, -s.HalfSize.Y + 0.5f, s.HalfSize.X - rad, -s.HalfSize.Y + 0.5f, _strokePaint);
                    }
                    break;
                }

                case SnowShapeType.CurvedPlowBlade:
                {
                    float dir = s.ExtraScalar >= 0f ? 1f : -1f;
                    float hw = s.HalfSize.X;
                    float hh = s.HalfSize.Y;

                    _reusablePath.Reset();
                    _reusablePath.MoveTo(dir * 0.74f * hw, -0.96f * hh);
                    _reusablePath.QuadTo(dir * 0.08f * hw, 0f, dir * 0.98f * hw, 0.96f * hh);
                    _reusablePath.LineTo(dir * 0.46f * hw, 0.96f * hh);
                    _reusablePath.QuadTo(-dir * 0.42f * hw, 0f, dir * 0.22f * hw, -0.96f * hh);
                    _reusablePath.Close();

                    using var bladeGrad = SKShader.CreateLinearGradient(
                        new SKPoint(0, -hh),
                        new SKPoint(0, hh),
                        new[] { new SKColor(250, 128, 36, a), baseCol, new SKColor(194, 209, 224, a) },
                        new[] { 0.0f, 0.72f, 0.92f },
                        SKShaderTileMode.Clamp);
                    _fillPaint.Shader = bladeGrad;
                    canvas.DrawPath(_reusablePath, _fillPaint);
                    _fillPaint.Shader = null;
                    break;
                }
            }

            canvas.Restore();
        }
    }

    private void DrawFlakes(SKCanvas canvas, RenderFrameData frame)
    {
        var flakes = frame.Flakes;
        for (int i = 0; i < flakes.Count; i++)
        {
            var f = flakes[i];
            byte a = (byte)Math.Clamp((int)(f.Alpha * 255f), 0, 255);
            if (a == 0) continue;

            if (f.Kind == SnowflakeKind.SoftBokeh)
            {
                _fillPaint.Color = new SKColor(235, 246, 255, (byte)(a * 0.34f));
                canvas.DrawCircle(f.X, f.Y, f.Size * 1.32f, _fillPaint);
                _fillPaint.Color = new SKColor(250, 253, 255, (byte)(a * 0.92f));
                canvas.DrawCircle(f.X, f.Y, f.Size * 0.82f, _fillPaint);
            }
            else if (f.Kind == SnowflakeKind.Crystal)
            {
                _strokePaint.Color = new SKColor(246, 251, 255, a);
                _strokePaint.StrokeWidth = MathF.Max(0.85f, f.Size * 0.22f);
                float r = f.Size * 1.35f;
                for (int k = 0; k < 3; k++)
                {
                    float ang = f.Rotation + k * (MathF.PI / 3.0f);
                    float dx = MathF.Cos(ang) * r;
                    float dy = MathF.Sin(ang) * r;
                    canvas.DrawLine(f.X - dx, f.Y - dy, f.X + dx, f.Y + dy, _strokePaint);
                }
                _fillPaint.Color = new SKColor(255, 255, 255, a);
                canvas.DrawCircle(f.X, f.Y, MathF.Max(0.8f, f.Size * 0.26f), _fillPaint);
            }
            else if (f.Kind == SnowflakeKind.Clump)
            {
                _fillPaint.Color = new SKColor(215, 232, 248, (byte)(a * 0.78f));
                canvas.DrawCircle(f.X + f.Size * 0.15f, f.Y + f.Size * 0.15f, f.Size * 0.95f, _fillPaint);
                _fillPaint.Color = new SKColor(250, 253, 255, a);
                canvas.DrawCircle(f.X, f.Y, f.Size * 0.85f, _fillPaint);
            }
            else
            {
                // Faceted ice shard
                float rx = f.Size * 0.65f;
                float ry = f.Size * 1.25f;
                float c = MathF.Cos(f.Rotation);
                float s = MathF.Sin(f.Rotation);
                _reusablePath.Reset();
                _reusablePath.MoveTo(f.X + (-s * ry), f.Y + (c * ry));
                _reusablePath.LineTo(f.X + (c * rx), f.Y + (s * rx));
                _reusablePath.LineTo(f.X - (-s * ry), f.Y - (c * ry));
                _reusablePath.LineTo(f.X - (c * rx), f.Y - (s * rx));
                _reusablePath.Close();
                _fillPaint.Color = new SKColor(208, 238, 255, a);
                canvas.DrawPath(_reusablePath, _fillPaint);
            }
        }
    }

    public void Dispose()
    {
        _fillPaint.Dispose();
        _strokePaint.Dispose();
        _reusablePath.Dispose();
    }
}
