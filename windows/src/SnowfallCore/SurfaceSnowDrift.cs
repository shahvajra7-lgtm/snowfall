using System;
using System.Collections.Generic;

namespace SnowfallCore;

public readonly record struct SnowShedBurst(
    float X,
    float Y,
    float VX,
    float VY,
    float Amount
);

public sealed class DriftSpanCurve
{
    public float BaseY { get; init; }
    public float MaxHeight { get; init; }
    public List<SimPoint> TopPoints { get; } = new();
}

public sealed class SurfaceDrift
{
    public SurfaceID Id { get; }
    public float X { get; private set; }
    public float Y { get; private set; }
    public float Width { get; private set; }
    public float BinWidth { get; }
    public List<Span1D> VisibleSpans { get; private set; }
    public float CatchProbability { get; }

    public float VX { get; private set; }
    public float VY { get; private set; }
    public float IdleSeconds { get; private set; }
    public float LastShakeIntensity { get; private set; }

    private float[] _heights;
    private FastRng _rng = new(0xD41F_7500_1234_5678UL);

    public SurfaceDrift(
        SurfaceID id,
        float x,
        float y,
        float width,
        float binWidth = 4.0f,
        float catchProbability = 1.0f,
        List<Span1D>? visibleSpans = null)
    {
        Id = id;
        X = x;
        Y = y;
        Width = MathF.Max(4f, width);
        BinWidth = binWidth;
        CatchProbability = catchProbability;
        int count = Math.Max(2, (int)MathF.Ceiling(Width / binWidth) + 1);
        _heights = new float[count];
        VisibleSpans = visibleSpans ?? new List<Span1D> { new(x, x + Width) };
    }

    public float TotalSnowVolume
    {
        get
        {
            float sum = 0f;
            for (int i = 0; i < _heights.Length; i++) sum += _heights[i];
            return sum;
        }
    }

    public float MaxCurrentHeight
    {
        get
        {
            float max = 0f;
            for (int i = 0; i < _heights.Length; i++)
            {
                if (_heights[i] > max) max = _heights[i];
            }
            return max;
        }
    }

    public bool IsPointInsideVisibleSpan(float px)
    {
        for (int i = 0; i < VisibleSpans.Count; i++)
        {
            if (VisibleSpans[i].Contains(px)) return true;
        }
        return false;
    }

    public bool Deposit(float worldX, float amount, float maxHeight)
    {
        if (worldX < X || worldX > X + Width) return false;
        if (!IsPointInsideVisibleSpan(worldX)) return false;
        if (CatchProbability < 0.999f && _rng.NextFloat() > CatchProbability) return false;

        float localX = worldX - X;
        int centerBin = (int)MathF.Round(localX / BinWidth);
        ReadOnlySpan<(int offset, float weight)> weights = stackalloc (int, float)[] { (-1, 0.25f), (0, 0.50f), (1, 0.25f) };
        bool deposited = false;

        for (int wIdx = 0; wIdx < weights.Length; wIdx++)
        {
            int b = centerBin + weights[wIdx].offset;
            if (b < 0 || b >= _heights.Length) continue;
            float binWorldX = X + b * BinWidth;
            if (!IsPointInsideVisibleSpan(binWorldX)) continue;
            float edgeDist = MathF.Min(b, _heights.Length - 1 - b);
            float edgeCap = MathF.Min(1.0f, (edgeDist + 1.0f) / 3.0f);
            float cap = maxHeight * edgeCap;
            if (_heights[b] < cap)
            {
                _heights[b] = MathF.Min(cap, _heights[b] + amount * weights[wIdx].weight);
                deposited = true;
            }
        }
        return deposited;
    }

    public List<SnowShedBurst> UpdateGeometry(float newX, float newY, float newWidth, float dt, List<Span1D> visibleSpans)
    {
        VisibleSpans = visibleSpans;
        float clampedDt = Math.Clamp(dt, 0.004f, 0.05f);
        float dx = newX - X;
        float dy = newY - Y;
        float movedDist = MathF.Sqrt(dx * dx + dy * dy);

        float newVX = dx / clampedDt;
        float newVY = dy / clampedDt;
        float dvx = newVX - VX;
        float dvy = newVY - VY;

        X = newX;
        Y = newY;

        float clampedWidth = MathF.Max(4f, newWidth);
        if (MathF.Abs(clampedWidth - Width) > 2.0f)
        {
            int newCount = Math.Max(2, (int)MathF.Ceiling(clampedWidth / BinWidth) + 1);
            var resized = new float[newCount];
            int copyCount = Math.Min(_heights.Length, newCount);
            Array.Copy(_heights, resized, copyCount);

            var resizeBursts = new List<SnowShedBurst>();
            for (int i = newCount; i < _heights.Length; i++)
            {
                if (_heights[i] > 0.6f)
                {
                    resizeBursts.Add(new SnowShedBurst(
                        newX + i * BinWidth,
                        newY - _heights[i] * 0.5f,
                        newVX * 0.25f + _rng.Range(-18f, 18f),
                        _rng.Range(10f, 45f),
                        _heights[i]
                    ));
                }
            }
            _heights = resized;
            Width = clampedWidth;
            IdleSeconds = 0f;
            VX = newVX;
            VY = newVY;
            return resizeBursts;
        }

        if (movedDist > 1.2f) IdleSeconds = 0f;
        else IdleSeconds += clampedDt;

        float speed = MathF.Sqrt(newVX * newVX + newVY * newVY);
        float accel = MathF.Sqrt(dvx * dvx + dvy * dvy) / clampedDt;
        VX = newVX;
        VY = newVY;

        float shakeFactor = 0f;
        if (speed > 220f) shakeFactor += MathF.Min(1.0f, (speed - 220f) / 700f) * 0.55f;
        if (newVY > 140f) shakeFactor += MathF.Min(1.0f, (newVY - 140f) / 450f) * 0.75f;
        if (accel > 4200f && movedDist > 2.0f) shakeFactor += MathF.Min(1.0f, (accel - 4200f) / 14000f) * 0.85f;
        shakeFactor = MathF.Min(0.85f, shakeFactor);
        LastShakeIntensity = shakeFactor;

        if (shakeFactor <= 0.04f) return new List<SnowShedBurst>(0);

        if (MathF.Abs(newVX) > 120f && _heights.Length > 3)
        {
            int shiftDir = newVX > 0 ? -1 : 1;
            float sloshRate = MathF.Min(0.28f, MathF.Abs(newVX) / 1800f);
            var next = (float[])_heights.Clone();
            for (int i = 0; i < _heights.Length; i++)
            {
                int target = i + shiftDir;
                if (target >= 0 && target < _heights.Length)
                {
                    float moved = _heights[i] * sloshRate;
                    next[i] -= moved;
                    next[target] += moved;
                }
            }
            _heights = next;
        }

        var bursts = new List<SnowShedBurst>();
        float shedRatio = MathF.Min(0.65f, shakeFactor * 0.35f);
        for (int i = 0; i < _heights.Length; i += 2)
        {
            float h = _heights[i];
            if (h <= 0.7f) continue;
            float shed = h * shedRatio;
            if (shed > 0.25f)
            {
                _heights[i] = MathF.Max(0f, h - shed);
                if (i + 1 < _heights.Length)
                {
                    _heights[i + 1] = MathF.Max(0f, _heights[i + 1] * (1.0f - shedRatio * 0.7f));
                }
                bursts.Add(new SnowShedBurst(
                    X + i * BinWidth,
                    Y - h * 0.45f,
                    newVX * 0.35f + _rng.Range(-35f, 35f),
                    MathF.Max(15f, newVY * 0.35f) + _rng.Range(5f, 40f),
                    shed
                ));
            }
        }
        return bursts;
    }

    public void RelaxAndSmooth(float maxHeight)
    {
        if (_heights.Length < 3) return;
        const float maxSlope = 1.45f;
        const float transferRate = 0.28f;
        var next = (float[])_heights.Clone();

        for (int i = 0; i < _heights.Length - 1; i++)
        {
            float diff = _heights[i] - _heights[i + 1];
            if (MathF.Abs(diff) > maxSlope)
            {
                float excess = (MathF.Abs(diff) - maxSlope) * transferRate;
                if (diff > 0)
                {
                    next[i] -= excess;
                    next[i + 1] += excess;
                }
                else
                {
                    next[i + 1] -= excess;
                    next[i] += excess;
                }
            }
        }

        next[0] = MathF.Min(next[0], maxHeight * 0.32f);
        next[^1] = MathF.Min(next[^1], maxHeight * 0.32f);
        for (int i = 0; i < next.Length; i++)
        {
            if (next[i] < 0.02f) next[i] = 0f;
            else if (next[i] > maxHeight) next[i] = maxHeight;
        }
        _heights = next;
    }

    public List<SnowShedBurst> ScoopWithCursor(float cursorX, float cursorY, float cursorVX, float cursorVY, float radius = 26.0f)
    {
        if (cursorX < X - radius || cursorX > X + Width + radius) return new List<SnowShedBurst>(0);
        float maxH = MaxCurrentHeight;
        if (maxH <= 0.4f) return new List<SnowShedBurst>(0);
        if (cursorY < Y - maxH - radius * 0.6f || cursorY > Y + radius * 0.45f) return new List<SnowShedBurst>(0);

        float speed = MathF.Sqrt(cursorVX * cursorVX + cursorVY * cursorVY);
        if (speed <= 25f) return new List<SnowShedBurst>(0);

        int startBin = Math.Max(0, (int)MathF.Floor((cursorX - radius - X) / BinWidth));
        int endBin = Math.Min(_heights.Length - 1, (int)MathF.Ceiling((cursorX + radius - X) / BinWidth));
        if (startBin > endBin) return new List<SnowShedBurst>(0);

        var bursts = new List<SnowShedBurst>();
        for (int i = startBin; i <= endBin; i++)
        {
            float bx = X + i * BinWidth;
            float dist = MathF.Abs(bx - cursorX);
            if (dist <= radius && _heights[i] > 0.35f)
            {
                float factor = (1.0f - dist / radius) * MathF.Min(0.65f, speed / 550f);
                float scooped = _heights[i] * factor;
                if (scooped > 0.2f)
                {
                    _heights[i] = MathF.Max(0f, _heights[i] - scooped);
                    if (i % 2 == 0)
                    {
                        bursts.Add(new SnowShedBurst(
                            bx,
                            Y - _heights[i] * 0.7f,
                            cursorVX * 0.42f + _rng.Range(-40f, 40f),
                            MathF.Min(-20f, cursorVY * 0.28f - _rng.Range(30f, 95f)),
                            scooped
                        ));
                    }
                }
            }
        }
        return bursts;
    }

    public List<SnowShedBurst> ReleaseAllSnow()
    {
        var bursts = new List<SnowShedBurst>();
        for (int i = 0; i < _heights.Length; i += 2)
        {
            float h = _heights[i];
            if (h <= 0.35f) continue;
            bursts.Add(new SnowShedBurst(
                X + i * BinWidth,
                Y - h * 0.5f,
                VX * 0.2f + _rng.Range(-22f, 22f),
                _rng.Range(12f, 55f),
                h
            ));
        }
        Array.Clear(_heights);
        return bursts;
    }

    public void Clear() => Array.Clear(_heights);

    public void ResetIdleTimer() => IdleSeconds = 0f;

    public float ClearRange(float minWorldX, float maxWorldX)
    {
        float lo = MathF.Min(minWorldX, maxWorldX);
        float hi = MathF.Max(minWorldX, maxWorldX);
        if (hi < X || lo > X + Width || _heights.Length == 0) return 0f;

        int startBin = Math.Max(0, (int)MathF.Floor((lo - X) / BinWidth));
        int endBin = Math.Min(_heights.Length - 1, (int)MathF.Ceiling((hi - X) / BinWidth));
        if (startBin > endBin) return 0f;

        float cleared = 0f;
        for (int i = startBin; i <= endBin; i++)
        {
            if (_heights[i] > 0f)
            {
                cleared += _heights[i];
                _heights[i] = 0f;
            }
        }
        return cleared;
    }

    public void AppendSpanCurves(List<DriftSpanCurve> output)
    {
        if (_heights.Length < 2) return;

        for (int s = 0; s < VisibleSpans.Count; s++)
        {
            var span = VisibleSpans[s];
            int startBin = Math.Max(0, (int)MathF.Floor((span.Start - X) / BinWidth));
            int endBin = Math.Min(_heights.Length - 1, (int)MathF.Ceiling((span.End - X) / BinWidth));
            if (endBin <= startBin) continue;

            float spanMax = 0f;
            for (int i = startBin; i <= endBin; i++)
            {
                if (_heights[i] > spanMax) spanMax = _heights[i];
            }
            if (spanMax <= 0.15f) continue;

            var curve = new DriftSpanCurve { BaseY = Y + 1.5f, MaxHeight = spanMax };
            for (int i = startBin; i <= endBin; i++)
            {
                float px = Math.Clamp(X + i * BinWidth, span.Start, span.End);
                float h = EffectiveSpanHeight(i, span);
                curve.TopPoints.Add(new SimPoint(px, Y - h));
            }
            if (curve.TopPoints.Count >= 2)
            {
                output.Add(curve);
            }
        }
    }

    private float EffectiveSpanHeight(int bin, Span1D span)
    {
        float h = _heights[bin];
        if (h <= 0.01f) return 0f;
        float bx = X + bin * BinWidth;
        float distEdge = MathF.Min(bx - span.Start, span.End - bx);
        if (distEdge < 6.0f)
        {
            float taper = MathF.Max(0f, distEdge / 6.0f);
            return h * (0.35f + 0.65f * taper);
        }
        return h;
    }
}
