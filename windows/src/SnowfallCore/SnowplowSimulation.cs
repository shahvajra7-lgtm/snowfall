using System;
using System.Collections.Generic;
using System.Numerics;

namespace SnowfallCore;

public sealed class Snowplow
{
    public Guid Id { get; } = Guid.NewGuid();
    public SurfaceID SurfaceId { get; }
    public float X { get; set; }
    public float Y { get; set; }
    public float StartX { get; }
    public float EndX { get; }
    public float Direction { get; }
    public float Speed { get; }
    public float Scale { get; }
    public float WheelAngle { get; set; }
    public float PlowWave { get; set; }
    public float Age { get; set; }

    public Snowplow(SurfaceID surfaceId, float startX, float endX, float y, float speed, float scale)
    {
        SurfaceId = surfaceId;
        StartX = startX;
        EndX = endX;
        X = startX;
        Y = y;
        Direction = endX >= startX ? 1.0f : -1.0f;
        Speed = MathF.Abs(speed);
        Scale = scale;
    }

    public float BladeX => X + Direction * 27.0f * Scale;

    public bool IsFinished => Direction > 0f ? (X >= EndX) : (X <= EndX);
}

public readonly record struct SnowplowClearOutput(
    List<SnowShedBurst> Bursts,
    List<SnowShedBurst> IcicleShards,
    int ActiveCount
);

public sealed class SnowplowSystem
{
    public List<Snowplow> Plows { get; } = new();
    private FastRng _rng = new(0x5A0F_910B_CAFE_4321UL);

    public bool IsPlowing => Plows.Count > 0;

    public void Clear() => Plows.Clear();

    public void LaunchClearSweep(
        SimPoint screenSize,
        DisplayLayout layout,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        IReadOnlyDictionary<ulong, WindowIcicleGroup> icicleGroups,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift)
    {
        Plows.Clear();
        const float pad = 58.0f;

        if (layout.TaskbarRect is SimRect tb && tb.Width >= 60f)
        {
            float tbLeft = tb.MinX - pad;
            float tbRight = tb.MaxX + pad;
            float tbSpeed = Math.Clamp((tbRight - tbLeft) / 5.5f, 155f, 235f);
            Plows.Add(new Snowplow(SurfaceID.Taskbar, tbLeft, tbRight, tb.MinY, tbSpeed, 1.0f));
        }

        if (!layout.TaskbarRect.HasValue || (bottomDrift?.TotalSnowVolume ?? 0f) > 0.35f)
        {
            float startX = -pad;
            float endX = screenSize.X + pad;
            float speed = Math.Clamp((endX - startX) / 6.2f, 175f, 245f);
            Plows.Add(new Snowplow(SurfaceID.ScreenBottom, startX, endX, screenSize.Y - 1.0f, speed, 1.0f));
        }
        else
        {
            bottomDrift?.Clear();
        }

        int winIndex = 0;
        foreach (var kv in windowDrifts)
        {
            ulong winId = kv.Key;
            var drift = kv.Value;
            bool hasVisibleEdge = drift.VisibleSpans.Count > 0;
            bool hasIcicles = icicleGroups.TryGetValue(winId, out var ig) && ig.Icicles.Count > 0;
            if (drift.TotalSnowVolume <= 0.35f && !hasIcicles) continue;
            if (!hasVisibleEdge)
            {
                drift.Clear();
                ig?.SnapAll();
                continue;
            }

            bool leftToRight = (winIndex % 2) == 0;
            winIndex++;
            const float winPad = 28.0f;
            float startX = leftToRight ? (drift.X - winPad) : (drift.X + drift.Width + winPad);
            float endX = leftToRight ? (drift.X + drift.Width + winPad) : (drift.X - winPad);
            float speed = Math.Clamp((drift.Width + winPad * 2f) / 3.2f, 120f, 195f);

            Plows.Add(new Snowplow(SurfaceID.ForWindow(winId), startX, endX, drift.Y, speed, 0.72f));
        }

        foreach (var kv in icicleGroups)
        {
            ulong winId = kv.Key;
            var group = kv.Value;
            if (group.Icicles.Count == 0 || windowDrifts.ContainsKey(winId)) continue;
            const float winPad = 28.0f;
            float startX = group.WindowFrame.MinX - winPad;
            float endX = group.WindowFrame.MaxX + winPad;
            float speed = Math.Clamp((group.WindowFrame.Width + winPad * 2f) / 3.2f, 120f, 195f);
            Plows.Add(new Snowplow(SurfaceID.ForWindow(winId), startX, endX, group.WindowFrame.MinY, speed, 0.72f));
        }
    }

    public SnowplowClearOutput Step(
        float dt,
        DisplayLayout layout,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        IReadOnlyDictionary<ulong, WindowIcicleGroup> icicleGroups,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift,
        SnowmanSystem snowmanSystem)
    {
        if (Plows.Count == 0)
        {
            return new SnowplowClearOutput(new List<SnowShedBurst>(0), new List<SnowShedBurst>(0), 0);
        }

        float clampedDt = MathF.Min(dt, 0.05f);
        var bursts = new List<SnowShedBurst>();
        var icicleShards = new List<SnowShedBurst>();

        int i = 0;
        while (i < Plows.Count)
        {
            var plow = Plows[i];
            plow.Age += clampedDt;

            if (plow.SurfaceId.Kind == SurfaceKind.Window)
            {
                ulong wid = plow.SurfaceId.WindowHandle;
                if (windowDrifts.TryGetValue(wid, out var wd)) plow.Y = wd.Y;
                else if (icicleGroups.TryGetValue(wid, out var ig)) plow.Y = ig.WindowFrame.MinY;
                else
                {
                    Plows.RemoveAt(i);
                    continue;
                }
            }
            else if (plow.SurfaceId.Kind == SurfaceKind.Taskbar && layout.TaskbarRect is SimRect tb)
            {
                plow.Y = tb.MinY;
            }
            else
            {
                plow.Y = layout.ScreenSize.Y - 1.0f;
            }

            float prevBladeX = plow.BladeX;
            plow.X += plow.Direction * plow.Speed * clampedDt;
            plow.WheelAngle += (plow.Speed * clampedDt) / MathF.Max(1f, 5.5f * plow.Scale);
            float newBladeX = plow.BladeX;

            float sweepMin = MathF.Min(prevBladeX, newBladeX) - 8.0f * plow.Scale;
            float sweepMax = MathF.Max(prevBladeX, newBladeX) + 8.0f * plow.Scale;

            float clearedAmount = 0f;
            if (plow.SurfaceId.Kind == SurfaceKind.Window)
            {
                ulong wid = plow.SurfaceId.WindowHandle;
                if (windowDrifts.TryGetValue(wid, out var wd))
                {
                    clearedAmount += wd.ClearRange(sweepMin, sweepMax);
                    wd.ResetIdleTimer();
                }
                if (icicleGroups.TryGetValue(wid, out var ig))
                {
                    ig.IdleSeconds = 0f;
                    icicleShards.AddRange(ig.SnapRange(sweepMin, sweepMax, plow.Direction * plow.Speed * 0.25f));
                }
                bursts.AddRange(snowmanSystem.ToppleInsideRange(sweepMin - 10f, sweepMax + 10f, plow.Direction, SurfaceID.ForWindow(wid)));
            }
            else if (plow.SurfaceId.Kind == SurfaceKind.Taskbar)
            {
                if (taskbarDrift != null) clearedAmount += taskbarDrift.ClearRange(sweepMin, sweepMax);
                bursts.AddRange(snowmanSystem.ToppleInsideRange(sweepMin - 12f, sweepMax + 12f, plow.Direction, SurfaceID.Taskbar));
            }
            else
            {
                if (bottomDrift != null) clearedAmount += bottomDrift.ClearRange(sweepMin, sweepMax);
                bursts.AddRange(snowmanSystem.ToppleInsideRange(sweepMin - 12f, sweepMax + 12f, plow.Direction, SurfaceID.ScreenBottom));
            }

            if (clearedAmount > 0.05f)
            {
                plow.PlowWave = MathF.Min(1.0f, plow.PlowWave + MathF.Min(0.85f, clearedAmount * 0.16f));
                int sprayCount = Math.Clamp((int)MathF.Round(clearedAmount * 0.45f), 1, 3);
                for (int k = 0; k < sprayCount; k++)
                {
                    bursts.Add(new SnowShedBurst(
                        newBladeX + plow.Direction * 4.0f * plow.Scale,
                        plow.Y - _rng.Range(3f, 14f) * plow.Scale,
                        plow.Direction * _rng.Range(55f, 135f) + _rng.Range(-18f, 18f),
                        -_rng.Range(45f, 115f),
                        MathF.Min(5.5f, 2.0f + clearedAmount * 0.14f)
                    ));
                }
            }
            else
            {
                plow.PlowWave = MathF.Max(0f, plow.PlowWave - clampedDt * 1.45f);
            }

            if (plow.IsFinished) Plows.RemoveAt(i);
            else i++;
        }

        return new SnowplowClearOutput(bursts, icicleShards, Plows.Count);
    }

    public void AppendShapeInstances(List<SnowShapeInstance> shapes, float time)
    {
        var truckYellow = new Vector4(0.97f, 0.71f, 0.08f, 1.0f);
        var truckAmber = new Vector4(0.95f, 0.56f, 0.05f, 1.0f);
        var bladeOrange = new Vector4(0.91f, 0.34f, 0.06f, 1.0f);
        var darkChassis = new Vector4(0.18f, 0.21f, 0.26f, 1.0f);
        var steelGray = new Vector4(0.54f, 0.60f, 0.68f, 1.0f);
        var glassBlue = new Vector4(0.58f, 0.84f, 0.98f, 0.92f);
        var tireBlack = new Vector4(0.12f, 0.14f, 0.17f, 1.0f);
        var hubSilver = new Vector4(0.78f, 0.83f, 0.89f, 1.0f);
        var snowWhite = new Vector4(0.97f, 0.99f, 1.0f, 1.0f);

        for (int i = 0; i < Plows.Count; i++)
        {
            var plow = Plows[i];
            float s = plow.Scale;
            float d = plow.Direction;
            float bounce = MathF.Sin(time * 32.0f + plow.Age * 4.0f) * 0.45f * s;
            float groundY = plow.Y;
            float wheelR = 5.6f * s;
            float wheelY = groundY - wheelR;
            float chassisY = wheelY - 3.5f * s + bounce;

            shapes.Add(new SnowShapeInstance(new(plow.X + d * 34.0f * s, chassisY - 4.0f * s), new(16.0f * s, 6.2f * s), d > 0f ? MathF.PI : 0f, SnowShapeType.Cone, 0f, 0.28f, new(1f, 0.95f, 0.72f, 1f)));
            shapes.Add(new SnowShapeInstance(new(plow.X - d * 1.0f * s, chassisY), new(21.0f * s, 2.8f * s), 0f, SnowShapeType.BeveledBox, 0f, 1f, darkChassis));
            shapes.Add(new SnowShapeInstance(new(plow.X - d * 11.5f * s, chassisY - 7.5f * s), new(11.2f * s, 5.6f * s), 0f, SnowShapeType.BeveledBox, 0.15f, 1f, truckAmber));
            shapes.Add(new SnowShapeInstance(new(plow.X - d * 11.5f * s, chassisY - 12.5f * s), new(8.5f * s, 2.2f * s), 0f, SnowShapeType.ScarfCapsule, 0f, 0.9f, new(0.90f, 0.95f, 1.0f, 1.0f)));
            shapes.Add(new SnowShapeInstance(new(plow.X - d * 0.8f * s, chassisY - 17.5f * s), new(1.3f * s, 5.0f * s), 0f, SnowShapeType.BeveledBox, 0.2f, 1f, steelGray));
            shapes.Add(new SnowShapeInstance(new(plow.X + d * 7.2f * s, chassisY - 9.8f * s), new(8.8f * s, 7.8f * s), 0f, SnowShapeType.BeveledBox, 0.1f, 1f, truckYellow));
            shapes.Add(new SnowShapeInstance(new(plow.X + d * 15.8f * s, chassisY - 6.0f * s), new(5.2f * s, 4.4f * s), 0f, SnowShapeType.BeveledBox, 0.1f, 1f, truckYellow));
            shapes.Add(new SnowShapeInstance(new(plow.X + d * 9.5f * s, chassisY - 11.8f * s), new(4.8f * s, 3.3f * s), 0f, SnowShapeType.BeveledBox, 1.0f, 1f, glassBlue));

            float flash = 0.5f + 0.5f * MathF.Sin(time * 18.0f + plow.Age * 3.0f);
            var beaconCenter = new Vector2(plow.X + d * 6.5f * s, chassisY - 19.2f * s);
            shapes.Add(new SnowShapeInstance(beaconCenter, new(6.5f * s, 6.5f * s), 0f, SnowShapeType.SnowSphere, 0f, 0.22f + 0.36f * flash, new(1f, 0.82f, 0.28f, 1f)));
            shapes.Add(new SnowShapeInstance(beaconCenter, new(2.4f * s, 2.4f * s), 0f, SnowShapeType.CoalOrCircle, 0f, 1f, new(1f, 0.55f + 0.35f * flash, 0.08f, 1f)));
            shapes.Add(new SnowShapeInstance(new(plow.X + d * 20.6f * s, chassisY - 5.2f * s), new(1.7f * s, 1.7f * s), 0f, SnowShapeType.CoalOrCircle, 0f, 1f, new(1f, 0.96f, 0.72f, 1f)));

            shapes.Add(new SnowShapeInstance(new(plow.X + d * 21.5f * s, groundY - 6.0f * s), new(5.5f * s, 1.8f * s), d * 0.15f, SnowShapeType.ScarfCapsule, 0f, 1f, steelGray));
            shapes.Add(new SnowShapeInstance(new(plow.X + d * 27.0f * s, groundY - 8.5f * s), new(6.4f * s, 9.2f * s), 0f, SnowShapeType.CurvedPlowBlade, d, 1f, bladeOrange));

            if (plow.PlowWave > 0.06f)
            {
                float waveScale = 0.5f + 0.65f * plow.PlowWave;
                shapes.Add(new SnowShapeInstance(new(plow.X + d * 32.5f * s, groundY - 4.2f * s * waveScale), new(5.2f * s * waveScale, 4.6f * s * waveScale), plow.WheelAngle, SnowShapeType.SnowSphere, plow.WheelAngle, MathF.Min(1f, plow.PlowWave * 1.3f), snowWhite));
                shapes.Add(new SnowShapeInstance(new(plow.X + d * 29.5f * s, groundY - 8.5f * s * waveScale), new(3.8f * s * waveScale, 3.6f * s * waveScale), -plow.WheelAngle, SnowShapeType.SnowSphere, -plow.WheelAngle, MathF.Min(0.95f, plow.PlowWave * 1.15f), snowWhite));
            }

            for (int w = 0; w < 2; w++)
            {
                float wx = plow.X + d * (w == 0 ? -12.8f : 11.5f) * s;
                var wc = new Vector2(wx, wheelY);
                shapes.Add(new SnowShapeInstance(wc, new(wheelR, wheelR), 0f, SnowShapeType.CoalOrCircle, 0f, 1f, tireBlack));
                shapes.Add(new SnowShapeInstance(wc, new(wheelR * 0.52f, wheelR * 0.52f), 0f, SnowShapeType.CoalOrCircle, 0f, 1f, hubSilver));
                float spokeX = wx + MathF.Cos(plow.WheelAngle) * wheelR * 0.28f;
                float spokeY = wheelY + MathF.Sin(plow.WheelAngle) * wheelR * 0.28f;
                shapes.Add(new SnowShapeInstance(new(spokeX, spokeY), new(1.15f * s, 1.15f * s), 0f, SnowShapeType.CoalOrCircle, 0f, 0.9f, darkChassis));
            }
        }
    }
}
