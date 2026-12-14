using System;
using System.Collections.Generic;

namespace SnowfallCore;

public readonly record struct SnowflakeRenderInstance(
    float X,
    float Y,
    float Size,
    float Depth,
    float Rotation,
    SnowflakeKind Kind,
    float Alpha
);

public sealed class RenderFrameData
{
    public SimPoint ScreenSize { get; init; }
    public List<DriftSpanCurve> DriftCurves { get; } = new();
    public List<IcicleRenderInstance> Icicles { get; } = new();
    public List<SnowflakeRenderInstance> Flakes { get; } = new();
    public List<SnowShapeInstance> Shapes { get; } = new();
    public List<SimRect> InteractiveSnowmanRects { get; } = new();
    public bool IsPausedForFullscreen { get; set; }
    public int ActiveFlakeCount { get; set; }
    public int ActiveIcicleCount { get; set; }
    public int ActiveSnowmanCount { get; set; }
    public int ActiveSnowplowCount { get; set; }
}

public sealed class SnowfallEngine
{
    public SnowfallConfig Config { get; set; }
    public SimPoint ScreenSize { get; private set; }
    public float Time { get; private set; }

    public ParticleSystem Particles { get; } = new();
    public SnowmanSystem SnowmanSystem { get; } = new();
    public SnowplowSystem SnowplowSystem { get; } = new();

    public Dictionary<ulong, SurfaceDrift> WindowDrifts { get; } = new();
    public Dictionary<ulong, WindowIcicleGroup> IcicleGroups { get; } = new();
    public SurfaceDrift? TaskbarDrift { get; private set; }
    public SurfaceDrift? BottomDrift { get; private set; }

    private readonly List<SurfaceDrift> _orderedWindowDrifts = new();
    private SimPoint? _lastCursorPos;
    private SimPoint _cursorVelocity;
    private bool _didPrewarm;

    public SnowfallEngine(SimPoint screenSize, SnowfallConfig? config = null)
    {
        ScreenSize = screenSize;
        Config = config ?? new SnowfallConfig();
    }

    public void UpdateScreenSize(SimPoint newSize)
    {
        if (MathF.Abs(newSize.X - ScreenSize.X) > 1f || MathF.Abs(newSize.Y - ScreenSize.Y) > 1f)
        {
            ScreenSize = newSize;
            TaskbarDrift = null;
            BottomDrift = null;
            _didPrewarm = false;
        }
    }

    public void ClearAllSnow()
    {
        Particles.Clear();
        foreach (var d in WindowDrifts.Values) d.Clear();
        TaskbarDrift?.Clear();
        BottomDrift?.Clear();
        IcicleGroups.Clear();
        SnowmanSystem.Clear();
        SnowplowSystem.Clear();
        _didPrewarm = false;
    }

    public void TriggerSnowplowClear(DisplayLayout layout)
    {
        UpdateScreenSize(layout.ScreenSize);
        if (!Config.IsRunning || (Config.PauseOnFullscreen && layout.HasFullscreenApp))
        {
            ClearAllSnow();
            return;
        }
        SyncSurfaces(0.016f, layout);
        Particles.ClearAmbient();
        _didPrewarm = true;
        SnowplowSystem.LaunchClearSweep(ScreenSize, layout, WindowDrifts, IcicleGroups, TaskbarDrift, BottomDrift);
    }

    public bool SpawnSnowman(DisplayLayout layout) => SnowmanSystem.SpawnSnowman(layout);

    public bool KnockDownSnowman(SimPoint point)
    {
        var bursts = SnowmanSystem.KnockDown(point);
        if (bursts.Count == 0) return false;
        for (int i = 0; i < bursts.Count; i++)
        {
            var b = bursts[i];
            Particles.SpawnSnowBurst(b.X, b.Y, b.VX, b.VY, 18, 65f, 55f, 2.2f, 5.2f, SnowflakeKind.Clump);
        }
        return true;
    }

    public RenderFrameData Step(
        float dt,
        DisplayLayout layout,
        SimPoint? cursorPos,
        bool isLeftMouseDown = false,
        bool isAltKeyDown = false,
        bool isOnBatteryOrLowPower = false)
    {
        UpdateScreenSize(layout.ScreenSize);

        if (!Config.IsRunning)
        {
            return new RenderFrameData { ScreenSize = ScreenSize, IsPausedForFullscreen = false };
        }

        if (Config.PauseOnFullscreen && layout.HasFullscreenApp)
        {
            return new RenderFrameData { ScreenSize = ScreenSize, IsPausedForFullscreen = true };
        }

        float clampedDt = Math.Clamp(dt, 0.001f, 0.05f);
        Time += clampedDt;

        float powerScale = (Config.BatterySaverEnabled && isOnBatteryOrLowPower)
            ? 0.50f
            : (Config.BatterySaverEnabled ? 0.72f : 1.0f);

        if (!_didPrewarm)
        {
            Particles.Prewarm(ScreenSize, Config, powerScale);
            _didPrewarm = true;
        }

        SimPoint cursorDelta;
        if (cursorPos.HasValue)
        {
            var cur = cursorPos.Value;
            if (_lastCursorPos.HasValue)
            {
                var prev = _lastCursorPos.Value;
                cursorDelta = new SimPoint(cur.X - prev.X, cur.Y - prev.Y);
                float rawVX = cursorDelta.X / clampedDt;
                float rawVY = cursorDelta.Y / clampedDt;
                _cursorVelocity = new SimPoint(
                    _cursorVelocity.X * 0.45f + rawVX * 0.55f,
                    _cursorVelocity.Y * 0.45f + rawVY * 0.55f
                );
            }
            else
            {
                cursorDelta = new SimPoint(0f, 0f);
                _cursorVelocity = new SimPoint(0f, 0f);
            }
            _lastCursorPos = cur;
        }
        else
        {
            cursorDelta = new SimPoint(0f, 0f);
            _lastCursorPos = null;
            _cursorVelocity = new SimPoint(0f, 0f);
        }

        SyncSurfaces(clampedDt, layout);

        if (!SnowplowSystem.IsPlowing)
        {
            Particles.MaintainAmbientPopulation(ScreenSize, Config, clampedDt, powerScale);
        }
        Particles.Step(clampedDt, Time, ScreenSize, Config, cursorPos, _cursorVelocity);

        if (Config.CursorInteractionEnabled && cursorPos.HasValue)
        {
            var cur = cursorPos.Value;
            if (!SnowmanSystem.IsActivelyCursorBuilding)
            {
                var drifts = AllActiveDrifts();
                for (int i = 0; i < drifts.Count; i++)
                {
                    var bursts = drifts[i].ScoopWithCursor(cur.X, cur.Y, _cursorVelocity.X, _cursorVelocity.Y);
                    EmitShedBursts(bursts, SnowflakeKind.Clump);
                }
            }
            var swipeBursts = SnowmanSystem.CheckSwipeKnockDown(cur, _cursorVelocity);
            for (int i = 0; i < swipeBursts.Count; i++)
            {
                var b = swipeBursts[i];
                Particles.SpawnSnowBurst(b.X, b.Y, b.VX, b.VY, 16, 60f, 50f, 2.2f, 5.0f, SnowflakeKind.Clump);
            }
        }

        if (!SnowplowSystem.IsPlowing)
        {
            CollideParticlesWithSurfaces();
        }

        var activeDrifts = AllActiveDrifts();
        for (int i = 0; i < activeDrifts.Count; i++)
        {
            activeDrifts[i].RelaxAndSmooth(Config.MaxAccumulationHeight);
        }

        if (Config.IciclesEnabled)
        {
            foreach (var kv in IcicleGroups)
            {
                ulong winId = kv.Key;
                var group = kv.Value;
                float idle = MathF.Max(WindowDrifts.TryGetValue(winId, out var wd) ? wd.IdleSeconds : 0f, group.IdleSeconds);
                float snowAmt = WindowDrifts.TryGetValue(winId, out var wd2) ? wd2.MaxCurrentHeight : 0f;
                group.Step(clampedDt, idle, snowAmt > 1.2f || idle > 5.0f);
            }
        }
        else if (IcicleGroups.Count > 0)
        {
            foreach (var group in IcicleGroups.Values)
            {
                EmitShedBursts(group.SnapAll(), SnowflakeKind.IceShard);
            }
            IcicleGroups.Clear();
        }

        SnowmanSystem.Step(
            clampedDt, Time, layout, Config.SnowmenEnabled, Config.CursorInteractionEnabled,
            cursorPos, cursorDelta, _cursorVelocity, isLeftMouseDown, isAltKeyDown,
            WindowDrifts, TaskbarDrift, BottomDrift,
            (burst, count) => Particles.SpawnSnowBurst(burst.X, burst.Y, burst.VX, burst.VY, count, 48f, 42f, 2.0f, 4.8f, SnowflakeKind.Clump),
            impact =>
            {
                if (impact.TargetWindowId.HasValue && WindowDrifts.TryGetValue(impact.TargetWindowId.Value, out var wd))
                {
                    wd.Deposit(impact.X, 2.2f, Config.MaxAccumulationHeight);
                }
            }
        );

        var plowOut = SnowplowSystem.Step(clampedDt, layout, WindowDrifts, IcicleGroups, TaskbarDrift, BottomDrift, SnowmanSystem);
        if (plowOut.Bursts.Count > 0) EmitShedBursts(plowOut.Bursts, SnowflakeKind.Clump);
        if (plowOut.IcicleShards.Count > 0) EmitShedBursts(plowOut.IcicleShards, SnowflakeKind.IceShard);

        return BuildRenderFrameData();
    }

    private void SyncSurfaces(float dt, DisplayLayout layout)
    {
        var resolvedWindows = OcclusionSolver.ResolveWindowSpans(layout.Windows, ScreenSize.X, ScreenSize.Y);
        var seenWindowIds = new HashSet<ulong>();
        var seenIcicleIds = new HashSet<ulong>();
        _orderedWindowDrifts.Clear();

        for (int i = 0; i < resolvedWindows.Count; i++)
        {
            var item = resolvedWindows[i];
            var w = item.Window;

            if (Config.AccumulateOnWindows)
            {
                seenWindowIds.Add(w.Id);
                if (WindowDrifts.TryGetValue(w.Id, out var existing))
                {
                    var bursts = existing.UpdateGeometry(w.Frame.MinX, w.Frame.MinY, w.Frame.Width, dt, item.TopSpans);
                    if (bursts.Count > 0)
                    {
                        EmitShedBursts(bursts, SnowflakeKind.Clump);
                        if (IcicleGroups.TryGetValue(w.Id, out var icGroup) && existing.LastShakeIntensity > 0.08f)
                        {
                            EmitShedBursts(icGroup.SnapAll(existing.VX, existing.VY), SnowflakeKind.IceShard);
                        }
                    }
                    _orderedWindowDrifts.Add(existing);
                }
                else
                {
                    var drift = new SurfaceDrift(SurfaceID.ForWindow(w.Id), w.Frame.MinX, w.Frame.MinY, w.Frame.Width, 4.0f, 1.0f, item.TopSpans);
                    WindowDrifts[w.Id] = drift;
                    _orderedWindowDrifts.Add(drift);
                }
            }

            if (Config.IciclesEnabled)
            {
                seenIcicleIds.Add(w.Id);
                if (IcicleGroups.TryGetValue(w.Id, out var icGroup))
                {
                    float dx = w.Frame.MinX - icGroup.WindowFrame.MinX;
                    float dy = w.Frame.MinY - icGroup.WindowFrame.MinY;
                    float movedDist = MathF.Sqrt(dx * dx + dy * dy);
                    if (movedDist > 1.2f) icGroup.IdleSeconds = 0f;
                    else icGroup.IdleSeconds += dt;

                    if (!Config.AccumulateOnWindows && movedDist > 18.0f)
                    {
                        EmitShedBursts(icGroup.SnapAll(), SnowflakeKind.IceShard);
                    }
                    icGroup.WindowFrame = w.Frame;
                    icGroup.VisibleBottomSpans = item.BottomSpans;
                }
                else
                {
                    IcicleGroups[w.Id] = new WindowIcicleGroup(w.Id, w.Frame, item.BottomSpans);
                }
            }
        }

        var closedWindows = new List<ulong>();
        foreach (var id in WindowDrifts.Keys)
        {
            if (!seenWindowIds.Contains(id)) closedWindows.Add(id);
        }
        for (int i = 0; i < closedWindows.Count; i++)
        {
            ulong closedId = closedWindows[i];
            if (WindowDrifts.Remove(closedId, out var removed))
            {
                EmitShedBursts(removed.ReleaseAllSnow(), SnowflakeKind.Clump);
            }
        }

        var closedIcicles = new List<ulong>();
        foreach (var id in IcicleGroups.Keys)
        {
            if (!seenIcicleIds.Contains(id)) closedIcicles.Add(id);
        }
        for (int i = 0; i < closedIcicles.Count; i++)
        {
            ulong closedId = closedIcicles[i];
            if (IcicleGroups.Remove(closedId, out var removedIcicles))
            {
                EmitShedBursts(removedIcicles.SnapAll(), SnowflakeKind.IceShard);
            }
        }

        if (Config.AccumulateOnTaskbar)
        {
            if (layout.TaskbarRect is SimRect tb && tb.Width >= 40f)
            {
                var tbSpan = new List<Span1D> { new(tb.MinX + 4f, tb.MaxX - 4f) };
                if (TaskbarDrift != null) TaskbarDrift.UpdateGeometry(tb.MinX, tb.MinY, tb.Width, dt, tbSpan);
                else TaskbarDrift = new SurfaceDrift(SurfaceID.Taskbar, tb.MinX, tb.MinY, tb.Width, 4.0f, 1.0f, tbSpan);
            }
            else
            {
                TaskbarDrift = null;
            }

            float bottomY = ScreenSize.Y - 1.0f;
            var bottomSpans = new List<Span1D>();
            if (layout.TaskbarRect is SimRect tb2)
            {
                new Span1D(0f, ScreenSize.X).SubtractInto(tb2.MinX - 2f, tb2.MaxX + 2f, bottomSpans);
            }
            else
            {
                bottomSpans.Add(new Span1D(0f, ScreenSize.X));
            }

            if (bottomSpans.Count > 0)
            {
                if (BottomDrift != null) BottomDrift.UpdateGeometry(0f, bottomY, ScreenSize.X, dt, bottomSpans);
                else BottomDrift = new SurfaceDrift(SurfaceID.ScreenBottom, 0f, bottomY, ScreenSize.X, 4.0f, 1.0f, bottomSpans);
            }
            else
            {
                BottomDrift = null;
            }
        }
        else
        {
            TaskbarDrift = null;
            BottomDrift = null;
        }
    }

    private void CollideParticlesWithSurfaces()
    {
        float accBase = 0.42f * Config.AccumulationRate * Config.FlakeSize;
        float maxH = Config.MaxAccumulationHeight;

        var surfaces = new List<SurfaceDrift>(_orderedWindowDrifts.Count + 2);
        surfaces.AddRange(_orderedWindowDrifts);
        if (TaskbarDrift != null) surfaces.Add(TaskbarDrift);
        if (BottomDrift != null) surfaces.Add(BottomDrift);

        for (int idx = Particles.Particles.Count - 1; idx >= 0; idx--)
        {
            var p = Particles.Particles[idx];
            if (!p.CanAccumulate || p.VY <= 0f) continue;
            for (int s = 0; s < surfaces.Count; s++)
            {
                var surf = surfaces[s];
                if (p.PrevY <= surf.Y + 1.5f && p.Y >= surf.Y - 1.5f)
                {
                    float amount = accBase * (0.55f + 0.65f * p.Depth);
                    if (surf.Deposit(p.X, amount, maxH))
                    {
                        Particles.RecycleOrRemove(idx, ScreenSize.X, Config);
                        break;
                    }
                }
            }
        }
    }

    private void EmitShedBursts(List<SnowShedBurst> bursts, SnowflakeKind kind)
    {
        for (int i = 0; i < bursts.Count; i++)
        {
            var b = bursts[i];
            int count = Math.Clamp((int)MathF.Round(b.Amount * 0.7f), 1, 6);
            Particles.SpawnSnowBurst(b.X, b.Y, b.VX, b.VY, count, 22f, 16f, kind == SnowflakeKind.IceShard ? 2.2f : 2.0f, kind == SnowflakeKind.IceShard ? 4.4f : 4.8f, kind);
        }
    }

    private List<SurfaceDrift> AllActiveDrifts()
    {
        var list = new List<SurfaceDrift>(_orderedWindowDrifts.Count + 2);
        list.AddRange(_orderedWindowDrifts);
        if (TaskbarDrift != null) list.Add(TaskbarDrift);
        if (BottomDrift != null) list.Add(BottomDrift);
        return list;
    }

    private RenderFrameData BuildRenderFrameData()
    {
        var frame = new RenderFrameData { ScreenSize = ScreenSize };
        var drifts = AllActiveDrifts();
        for (int i = 0; i < drifts.Count; i++)
        {
            drifts[i].AppendSpanCurves(frame.DriftCurves);
        }

        int icicleTotal = 0;
        foreach (var group in IcicleGroups.Values)
        {
            icicleTotal += group.Icicles.Count;
            group.AppendRenderInstances(frame.Icicles);
        }

        for (int i = 0; i < Particles.Particles.Count; i++)
        {
            var p = Particles.Particles[i];
            frame.Flakes.Add(new SnowflakeRenderInstance(p.X, p.Y, p.Size, p.Depth, p.Rotation, p.Kind, p.Alpha));
        }

        SnowmanSystem.AppendShapeInstances(frame.Shapes, Time);
        SnowplowSystem.AppendShapeInstances(frame.Shapes, Time);
        frame.InteractiveSnowmanRects.AddRange(SnowmanSystem.InteractiveHitRects());

        frame.ActiveFlakeCount = Particles.Particles.Count;
        frame.ActiveIcicleCount = icicleTotal;
        frame.ActiveSnowmanCount = SnowmanSystem.Snowmen.Count;
        frame.ActiveSnowplowCount = SnowplowSystem.Plows.Count;
        return frame;
    }
}
