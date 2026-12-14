using System;
using System.Collections.Generic;

namespace SnowfallCore;

public struct Icicle
{
    public float OffsetX;
    public float BaseWidth;
    public float Length;
    public float MaxLength;
    public float GrowthRate;
    public float Seed;
}

public readonly record struct IcicleRenderInstance(
    float X,
    float BaseY,
    float BaseWidth,
    float Length,
    float Seed,
    float Alpha
);

public sealed class WindowIcicleGroup
{
    public ulong WindowId { get; }
    public SimRect WindowFrame { get; set; }
    public List<Span1D> VisibleBottomSpans { get; set; }
    public float IdleSeconds { get; set; }
    public List<Icicle> Icicles { get; } = new();

    private float _spawnAccumulator;
    private FastRng _rng;

    public WindowIcicleGroup(ulong windowId, SimRect windowFrame, List<Span1D> visibleBottomSpans)
    {
        WindowId = windowId;
        WindowFrame = windowFrame;
        VisibleBottomSpans = visibleBottomSpans;
        _rng = new FastRng((windowId * 0x9E37_79B9_7F4A_7C15UL) ^ 0x1C1C_1E00UL);
    }

    public void Step(
        float dt,
        float idleSeconds,
        bool hasSnowOrCold,
        float nucleationDelay = 3.2f,
        int maxIciclesPerWindow = 22)
    {
        if (idleSeconds < nucleationDelay || !hasSnowOrCold) return;

        for (int i = 0; i < Icicles.Count; i++)
        {
            var ic = Icicles[i];
            if (ic.Length < ic.MaxLength)
            {
                ic.Length = MathF.Min(ic.MaxLength, ic.Length + ic.GrowthRate * dt);
                Icicles[i] = ic;
            }
        }

        if (Icicles.Count < maxIciclesPerWindow && VisibleBottomSpans.Count > 0)
        {
            _spawnAccumulator += dt;
            if (_spawnAccumulator >= 0.65f)
            {
                _spawnAccumulator = 0f;
                int spanIdx = (int)(_rng.NextUInt64() % (ulong)VisibleBottomSpans.Count);
                var span = VisibleBottomSpans[spanIdx];
                if (span.Length >= 24f)
                {
                    float candidateWorldX = _rng.Range(span.Start + 8f, span.End - 8f);
                    float offsetX = candidateWorldX - WindowFrame.MinX;
                    bool tooClose = false;
                    for (int k = 0; k < Icicles.Count; k++)
                    {
                        if (MathF.Abs(Icicles[k].OffsetX - offsetX) < 16f)
                        {
                            tooClose = true;
                            break;
                        }
                    }
                    if (!tooClose)
                    {
                        Icicles.Add(new Icicle
                        {
                            OffsetX = offsetX,
                            BaseWidth = _rng.Range(4.8f, 9.2f),
                            Length = 1.5f,
                            MaxLength = _rng.Range(16.0f, 44.0f),
                            GrowthRate = _rng.Range(2.6f, 5.2f),
                            Seed = _rng.Range(0f, 100f)
                        });
                    }
                }
            }
        }
    }

    public List<SnowShedBurst> SnapAll(float inheritVX = 0f, float inheritVY = 0f)
    {
        if (Icicles.Count == 0) return new List<SnowShedBurst>(0);
        var shards = new List<SnowShedBurst>();
        for (int i = 0; i < Icicles.Count; i++)
        {
            var ic = Icicles[i];
            if (ic.Length <= 3.0f) continue;
            float wx = WindowFrame.MinX + ic.OffsetX;
            float wy = WindowFrame.MaxY + ic.Length * 0.45f;
            int count = ic.Length > 22f ? 3 : 2;
            for (int k = 0; k < count; k++)
            {
                shards.Add(new SnowShedBurst(
                    wx,
                    wy + k * 4.0f,
                    inheritVX * 0.3f + _rng.Range(-24f, 24f),
                    MathF.Max(20f, inheritVY * 0.35f) + _rng.Range(15f, 65f),
                    MathF.Max(2.2f, ic.Length * 0.14f)
                ));
            }
        }
        Icicles.Clear();
        _spawnAccumulator = 0f;
        return shards;
    }

    public List<SnowShedBurst> SnapRange(float minWorldX, float maxWorldX, float inheritVX = 0f)
    {
        if (Icicles.Count == 0) return new List<SnowShedBurst>(0);
        float lo = MathF.Min(minWorldX, maxWorldX);
        float hi = MathF.Max(minWorldX, maxWorldX);
        var shards = new List<SnowShedBurst>();
        var kept = new List<Icicle>(Icicles.Count);

        for (int i = 0; i < Icicles.Count; i++)
        {
            var ic = Icicles[i];
            float wx = WindowFrame.MinX + ic.OffsetX;
            if (wx >= lo && wx <= hi)
            {
                if (ic.Length > 2.5f)
                {
                    int count = ic.Length > 22f ? 3 : 2;
                    for (int k = 0; k < count; k++)
                    {
                        shards.Add(new SnowShedBurst(
                            wx,
                            WindowFrame.MaxY + ic.Length * 0.45f + k * 4.0f,
                            inheritVX * 0.35f + _rng.Range(-28f, 28f),
                            _rng.Range(18f, 70f),
                            MathF.Max(2.2f, ic.Length * 0.14f)
                        ));
                    }
                }
            }
            else
            {
                kept.Add(ic);
            }
        }

        Icicles.Clear();
        Icicles.AddRange(kept);
        _spawnAccumulator = 0f;
        return shards;
    }

    public void AppendRenderInstances(List<IcicleRenderInstance> output)
    {
        float baseY = WindowFrame.MaxY - 1.0f;
        for (int i = 0; i < Icicles.Count; i++)
        {
            var ic = Icicles[i];
            if (ic.Length <= 1.2f) continue;
            float cx = WindowFrame.MinX + ic.OffsetX;
            if (!IsVisible(cx)) continue;
            float alpha = MathF.Min(0.95f, ic.Length / 6.0f);
            output.Add(new IcicleRenderInstance(cx, baseY, ic.BaseWidth, ic.Length, ic.Seed, alpha));
        }
    }

    private bool IsVisible(float worldX)
    {
        for (int i = 0; i < VisibleBottomSpans.Count; i++)
        {
            if (VisibleBottomSpans[i].Contains(worldX)) return true;
        }
        return false;
    }
}
