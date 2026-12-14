using System;
using System.Collections.Generic;
using System.Numerics;

namespace SnowfallCore;

public enum SnowmanPhase
{
    RollingBase,
    RollingTorso,
    HoppingTorso,
    RollingHead,
    HoppingHead,
    Dressing,
    Standing,
    Throwing,
    Toppled
}

public enum SnowShapeType
{
    SnowSphere = 0,
    Cone = 1,
    CoalOrCircle = 2,
    ScarfCapsule = 3,
    TwigCapsule = 4,
    BeveledBox = 5,
    CurvedPlowBlade = 6
}

public readonly record struct SnowShapeInstance(
    Vector2 Center,
    Vector2 HalfSize,
    float Rotation,
    SnowShapeType ShapeType,
    float ExtraScalar,
    float Alpha,
    Vector4 Color
);

public struct SnowballProjectile
{
    public float X;
    public float Y;
    public float VX;
    public float VY;
    public float Radius;
    public float Age;
    public ulong? TargetWindowId;
}

public struct ToppledBall
{
    public float X;
    public float Y;
    public float VX;
    public float VY;
    public float Radius;
    public float Rotation;
    public float AngularVelocity;
}

public sealed class Snowman
{
    public Guid Id { get; } = Guid.NewGuid();
    public SurfaceID SurfaceId { get; set; }
    public SnowmanPhase Phase { get; set; }
    public float X { get; set; }
    public float GroundY { get; set; }
    public float TargetX { get; set; }
    public float StartX { get; set; }
    public float Scale { get; set; }
    public bool FacingRight { get; set; }
    public bool IsCursorDriven { get; set; }

    public float PhaseTime { get; set; }
    public float BallProgress { get; set; }
    public float RollingBallX { get; set; }
    public float RollingAngle { get; set; }
    public float HopStartX { get; set; }
    public float LandingBounce { get; set; }
    public float CursorIdleGrace { get; set; }
    public float SparkleTimer { get; set; }

    public float SwayPhase { get; set; }
    public float ThrowCooldown { get; set; }
    public bool DidLaunchThrow { get; set; }
    public float HoverExcitement { get; set; }
    public float HoverTeaseTimer { get; set; }
    public SimPoint LookOffset { get; set; } = new(0f, 0f);
    public float AnchorLastWinX { get; set; }

    public Vector4 ScarfColor { get; set; }
    public List<ToppledBall> ToppledBalls { get; } = new();

    public float BaseRadius => 15.0f * Scale;
    public float TorsoRadius => 11.0f * Scale;
    public float HeadRadius => 8.0f * Scale;

    public bool IsInteractive =>
        Phase == SnowmanPhase.Standing || Phase == SnowmanPhase.Throwing || Phase == SnowmanPhase.Dressing;

    public bool IsBuildingPhase =>
        Phase == SnowmanPhase.RollingBase ||
        Phase == SnowmanPhase.RollingTorso ||
        Phase == SnowmanPhase.HoppingTorso ||
        Phase == SnowmanPhase.RollingHead ||
        Phase == SnowmanPhase.HoppingHead;

    public SimRect HitRect
    {
        get
        {
            float halfW = 26.0f * Scale;
            float totalH = 62.0f * Scale;
            return new SimRect(X - halfW, GroundY - totalH, halfW * 2f, totalH + 4f);
        }
    }

    public bool IsFinished => Phase == SnowmanPhase.Toppled && PhaseTime > 1.75f;
}

public readonly record struct SnowballImpactEvent(float X, float Y, ulong? TargetWindowId);

public sealed class SnowmanSystem
{
    public List<Snowman> Snowmen { get; } = new();
    public List<SnowballProjectile> Projectiles { get; } = new();

    private FastRng _rng = new(0x5A0F_AA11_BEEF_1234UL);
    private float _nextAutoSpawnTimer = 12.0f;
    private const int MaxActiveSnowmen = 2;

    private SurfaceID? _gatherSurface;
    private float _gatherEffort;

    private static readonly Vector4[] ScarfPalette =
    {
        new(0.88f, 0.23f, 0.25f, 1.0f),
        new(0.16f, 0.62f, 0.72f, 1.0f),
        new(0.24f, 0.48f, 0.85f, 1.0f),
        new(0.86f, 0.56f, 0.16f, 1.0f)
    };

    public bool IsActivelyCursorBuilding
    {
        get
        {
            for (int i = 0; i < Snowmen.Count; i++)
            {
                if (Snowmen[i].IsCursorDriven && Snowmen[i].IsBuildingPhase) return true;
            }
            return false;
        }
    }

    public void Clear()
    {
        Snowmen.Clear();
        Projectiles.Clear();
        _gatherSurface = null;
        _gatherEffort = 0f;
        _nextAutoSpawnTimer = 10.0f;
    }

    public List<SimRect> InteractiveHitRects()
    {
        var list = new List<SimRect>();
        for (int i = 0; i < Snowmen.Count; i++)
        {
            if (Snowmen[i].IsInteractive) list.Add(Snowmen[i].HitRect);
        }
        return list;
    }

    public bool SpawnSnowman(DisplayLayout layout)
    {
        if (Snowmen.Count >= MaxActiveSnowmen) return false;
        var shelf = ResolveShelf(layout);
        if (shelf.endX - shelf.startX < 70f) return false;

        float chosenTarget = _rng.Range(shelf.startX + 26f, shelf.endX - 26f);
        for (int attempt = 0; attempt < 6; attempt++)
        {
            float candidate = _rng.Range(shelf.startX + 26f, shelf.endX - 26f);
            bool clear = true;
            for (int j = 0; j < Snowmen.Count; j++)
            {
                if (MathF.Abs(Snowmen[j].TargetX - candidate) <= 78f)
                {
                    clear = false;
                    break;
                }
            }
            if (clear)
            {
                chosenTarget = candidate;
                break;
            }
        }

        bool fromLeft = chosenTarget < layout.ScreenSize.X * 0.5f || _rng.NextFloat() < 0.5f;
        float startX = fromLeft ? MathF.Max(0f, shelf.startX - 22f) : MathF.Min(layout.ScreenSize.X, shelf.endX + 22f);
        var scarf = ScarfPalette[_rng.NextUInt64() % (ulong)ScarfPalette.Length];

        var sm = new Snowman
        {
            SurfaceId = layout.TaskbarRect.HasValue ? SurfaceID.Taskbar : SurfaceID.ScreenBottom,
            Phase = SnowmanPhase.RollingBase,
            StartX = startX,
            TargetX = chosenTarget,
            X = startX,
            RollingBallX = startX,
            HopStartX = chosenTarget,
            GroundY = shelf.y,
            Scale = 1.0f,
            FacingRight = chosenTarget > startX,
            IsCursorDriven = false,
            SwayPhase = _rng.Range(0f, MathF.PI * 2f),
            ThrowCooldown = _rng.Range(5.5f, 10.5f),
            ScarfColor = scarf
        };
        Snowmen.Add(sm);
        return true;
    }

    public List<SnowShedBurst> KnockDown(SimPoint point)
    {
        for (int i = 0; i < Snowmen.Count; i++)
        {
            var sm = Snowmen[i];
            if (sm.IsInteractive && sm.HitRect.Contains(point.X, point.Y))
            {
                return Topple(sm, (sm.X - point.X) * 3.0f);
            }
        }
        return new List<SnowShedBurst>(0);
    }

    public List<SnowShedBurst> CheckSwipeKnockDown(SimPoint cursor, SimPoint cursorVel)
    {
        float speed = MathF.Sqrt(cursorVel.X * cursorVel.X + cursorVel.Y * cursorVel.Y);
        if (speed <= 620f) return new List<SnowShedBurst>(0);
        for (int i = 0; i < Snowmen.Count; i++)
        {
            var sm = Snowmen[i];
            if (sm.IsInteractive && sm.HitRect.Contains(cursor.X, cursor.Y))
            {
                return Topple(sm, cursorVel.X * 0.25f);
            }
        }
        return new List<SnowShedBurst>(0);
    }

    public List<SnowShedBurst> ToppleInsideRange(float minX, float maxX, float impulseDir, SurfaceID? matchingSurface = null)
    {
        float lo = MathF.Min(minX, maxX);
        float hi = MathF.Max(minX, maxX);
        var bursts = new List<SnowShedBurst>();
        for (int i = 0; i < Snowmen.Count; i++)
        {
            var sm = Snowmen[i];
            if (sm.Phase != SnowmanPhase.Toppled && sm.X >= lo && sm.X <= hi)
            {
                if (matchingSurface.HasValue && sm.SurfaceId != matchingSurface.Value) continue;
                bursts.AddRange(Topple(sm, impulseDir * 120.0f));
            }
        }
        return bursts;
    }

    public void Step(
        float dt,
        float time,
        DisplayLayout layout,
        bool enabled,
        bool cursorInteractionEnabled,
        SimPoint? cursorPos,
        SimPoint cursorDelta,
        SimPoint cursorVel,
        bool isLeftMouseDown,
        bool isAltKeyDown,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift,
        Action<SnowShedBurst, int> spawnSnowBurst,
        Action<SnowballImpactEvent> onSnowballImpact)
    {
        float clampedDt = MathF.Min(dt, 0.05f);

        if (!enabled)
        {
            if (Snowmen.Count > 0 || Projectiles.Count > 0) Clear();
            return;
        }

        var shelf = ResolveShelf(layout);

        if (cursorInteractionEnabled && cursorPos.HasValue)
        {
            HandleCursorRollDetection(
                clampedDt, cursorPos.Value, cursorDelta, cursorVel,
                isLeftMouseDown, isAltKeyDown, layout, shelf,
                windowDrifts, taskbarDrift, bottomDrift
            );
        }
        else
        {
            _gatherEffort = MathF.Max(0f, _gatherEffort - clampedDt * 120f);
        }

        if (Snowmen.Count < MaxActiveSnowmen)
        {
            _nextAutoSpawnTimer -= clampedDt;
            if (_nextAutoSpawnTimer <= 0f)
            {
                SpawnSnowman(layout);
                _nextAutoSpawnTimer = _rng.Range(24.0f, 42.0f);
            }
        }

        float cursorSpeed = MathF.Sqrt(cursorVel.X * cursorVel.X + cursorVel.Y * cursorVel.Y);

        int i = 0;
        while (i < Snowmen.Count)
        {
            var sm = Snowmen[i];
            sm.PhaseTime += clampedDt;
            sm.LandingBounce = MathF.Max(0f, sm.LandingBounce - clampedDt * 4.0f);

            if (sm.Phase != SnowmanPhase.Toppled)
            {
                if (!SyncSurfaceAnchor(sm, layout, windowDrifts))
                {
                    var dropBursts = Topple(sm, _rng.Range(-40f, 40f));
                    foreach (var b in dropBursts) spawnSnowBurst(b, 14);
                    i++;
                    continue;
                }
            }

            switch (sm.Phase)
            {
                case SnowmanPhase.RollingBase:
                    StepRollingBase(
                        sm, clampedDt,
                        cursorInteractionEnabled ? cursorPos : null,
                        cursorDelta, isLeftMouseDown || isAltKeyDown,
                        layout, windowDrifts, taskbarDrift, bottomDrift, spawnSnowBurst
                    );
                    break;

                case SnowmanPhase.RollingTorso:
                    StepRollingNextBall(
                        sm, clampedDt, sm.TorsoRadius,
                        sm.FacingRight ? -26.0f * sm.Scale : 26.0f * sm.Scale,
                        SnowmanPhase.HoppingTorso,
                        cursorInteractionEnabled ? cursorPos : null,
                        cursorDelta, isLeftMouseDown || isAltKeyDown,
                        layout, windowDrifts, taskbarDrift, bottomDrift, spawnSnowBurst
                    );
                    break;

                case SnowmanPhase.HoppingTorso:
                    if (sm.PhaseTime >= 0.38f)
                    {
                        sm.Phase = SnowmanPhase.RollingHead;
                        sm.PhaseTime = 0f;
                        sm.BallProgress = 0f;
                        sm.LandingBounce = 1.0f;
                        float side = sm.FacingRight ? 28.0f * sm.Scale : -28.0f * sm.Scale;
                        sm.RollingBallX = sm.IsCursorDriven ? sm.X + side * 0.6f : sm.StartX;
                        float torsoY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 0.72f;
                        spawnSnowBurst(new SnowShedBurst(sm.X, torsoY, 0f, -45f, 5f), 10);
                    }
                    break;

                case SnowmanPhase.RollingHead:
                    StepRollingNextBall(
                        sm, clampedDt, sm.HeadRadius,
                        sm.FacingRight ? 22.0f * sm.Scale : -22.0f * sm.Scale,
                        SnowmanPhase.HoppingHead,
                        cursorInteractionEnabled ? cursorPos : null,
                        cursorDelta, isLeftMouseDown || isAltKeyDown,
                        layout, windowDrifts, taskbarDrift, bottomDrift, spawnSnowBurst
                    );
                    break;

                case SnowmanPhase.HoppingHead:
                    if (sm.PhaseTime >= 0.36f)
                    {
                        sm.Phase = SnowmanPhase.Dressing;
                        sm.PhaseTime = 0f;
                        sm.LandingBounce = 1.0f;
                        float headY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 1.60f - sm.HeadRadius * 0.72f;
                        spawnSnowBurst(new SnowShedBurst(sm.X, headY, 0f, -55f, 6f), 14);
                    }
                    break;

                case SnowmanPhase.Dressing:
                    if (sm.PhaseTime >= 0.85f)
                    {
                        sm.Phase = SnowmanPhase.Standing;
                        sm.PhaseTime = 0f;
                    }
                    break;

                case SnowmanPhase.Standing:
                    UpdateCursorReactivity(sm, clampedDt, cursorInteractionEnabled ? cursorPos : null, cursorSpeed);
                    sm.ThrowCooldown -= clampedDt;
                    bool teaseThrow = sm.HoverTeaseTimer >= 1.35f;
                    if (sm.ThrowCooldown <= 0f || teaseThrow)
                    {
                        sm.Phase = SnowmanPhase.Throwing;
                        sm.PhaseTime = 0f;
                        sm.DidLaunchThrow = false;
                        sm.HoverTeaseTimer = 0f;
                        if (teaseThrow && cursorPos.HasValue)
                        {
                            sm.FacingRight = cursorPos.Value.X >= sm.X;
                        }
                        else
                        {
                            var target = PickThrowTarget(sm.X, sm.GroundY - 38f * sm.Scale, layout, cursorInteractionEnabled ? cursorPos : null);
                            sm.FacingRight = target.point.X >= sm.X;
                        }
                    }
                    break;

                case SnowmanPhase.Throwing:
                    UpdateCursorReactivity(sm, clampedDt, cursorInteractionEnabled ? cursorPos : null, cursorSpeed);
                    if (!sm.DidLaunchThrow && sm.PhaseTime >= 0.34f)
                    {
                        sm.DidLaunchThrow = true;
                        LaunchSnowball(sm, layout, cursorInteractionEnabled ? cursorPos : null);
                    }
                    if (sm.PhaseTime >= 0.78f)
                    {
                        sm.Phase = SnowmanPhase.Standing;
                        sm.PhaseTime = 0f;
                        sm.ThrowCooldown = _rng.Range(7.0f, 14.0f);
                    }
                    break;

                case SnowmanPhase.Toppled:
                    const float gravity = 520.0f;
                    for (int bIdx = 0; bIdx < sm.ToppledBalls.Count; bIdx++)
                    {
                        var b = sm.ToppledBalls[bIdx];
                        b.VY += gravity * clampedDt;
                        b.X += b.VX * clampedDt;
                        b.Y += b.VY * clampedDt;
                        b.Rotation += b.AngularVelocity * clampedDt;
                        if (b.Y + b.Radius >= sm.GroundY)
                        {
                            b.Y = sm.GroundY - b.Radius;
                            b.VY = -MathF.Abs(b.VY) * 0.42f;
                            b.VX *= 0.78f;
                        }
                        sm.ToppledBalls[bIdx] = b;
                    }
                    break;
            }

            if (sm.IsFinished) Snowmen.RemoveAt(i);
            else i++;
        }

        const float projGravity = 440.0f;
        int pIdx = 0;
        while (pIdx < Projectiles.Count)
        {
            var proj = Projectiles[pIdx];
            proj.Age += clampedDt;
            proj.VY += projGravity * clampedDt;
            proj.X += proj.VX * clampedDt;
            proj.Y += proj.VY * clampedDt;

            if (cursorInteractionEnabled && cursorPos.HasValue && proj.Age > 0.12f)
            {
                var cur = cursorPos.Value;
                float dCursor = MathF.Sqrt((proj.X - cur.X) * (proj.X - cur.X) + (proj.Y - cur.Y) * (proj.Y - cur.Y));
                if (dCursor <= proj.Radius + 20.0f && cursorSpeed > 150.0f)
                {
                    spawnSnowBurst(
                        new SnowShedBurst(proj.X, proj.Y, cursorVel.X * 0.35f, cursorVel.Y * 0.25f - 40f, 6.5f),
                        20
                    );
                    int last = Projectiles.Count - 1;
                    Projectiles[pIdx] = Projectiles[last];
                    Projectiles.RemoveAt(last);
                    continue;
                }
            }

            SnowballImpactEvent? hit = null;
            for (int wIdx = 0; wIdx < layout.Windows.Count; wIdx++)
            {
                var win = layout.Windows[wIdx];
                if (win.Frame.Contains(proj.X, proj.Y) && proj.Age > 0.14f)
                {
                    hit = new SnowballImpactEvent(proj.X, proj.Y, win.Id);
                    break;
                }
            }

            if (!hit.HasValue && (proj.Y >= layout.ScreenSize.Y - 2f || proj.X < -30f || proj.X > layout.ScreenSize.X + 30f || proj.Age > 4.5f))
            {
                hit = new SnowballImpactEvent(proj.X, MathF.Min(proj.Y, layout.ScreenSize.Y - 4f), null);
            }

            if (hit.HasValue)
            {
                var imp = hit.Value;
                spawnSnowBurst(new SnowShedBurst(imp.X, imp.Y, proj.VX * 0.15f, -45f, 8.0f), 22);
                onSnowballImpact(imp);
                int last = Projectiles.Count - 1;
                Projectiles[pIdx] = Projectiles[last];
                Projectiles.RemoveAt(last);
            }
            else
            {
                Projectiles[pIdx] = proj;
                pIdx++;
            }
        }
    }

    private void HandleCursorRollDetection(
        float dt,
        SimPoint cursor,
        SimPoint cursorDelta,
        SimPoint cursorVel,
        bool isLeftMouseDown,
        bool isAltKeyDown,
        DisplayLayout layout,
        (float startX, float endX, float y) shelf,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift)
    {
        if (IsActivelyCursorBuilding)
        {
            _gatherEffort = 0f;
            return;
        }
        if (Snowmen.Count >= MaxActiveSnowmen + 1) return;

        float speed = MathF.Sqrt(cursorVel.X * cursorVel.X + cursorVel.Y * cursorVel.Y);
        float horizMove = MathF.Abs(cursorDelta.X);
        bool forceIntent = isLeftMouseDown || isAltKeyDown;

        SurfaceID? candidateSurface = null;
        float candidateY = shelf.y;
        float candidateScale = 1.0f;
        float anchorWinX = 0f;

        for (int i = 0; i < layout.Windows.Count; i++)
        {
            var win = layout.Windows[i];
            windowDrifts.TryGetValue(win.Id, out var drift);
            float snowH = drift?.MaxCurrentHeight ?? 0f;
            bool hasSnow = (drift?.TotalSnowVolume ?? 0f) > 0.8f;
            if (cursor.X >= win.Frame.MinX + 14f && cursor.X <= win.Frame.MaxX - 14f &&
                cursor.Y >= win.Frame.MinY - MathF.Max(22f, snowH + 16f) && cursor.Y <= win.Frame.MinY + 18f &&
                (hasSnow || forceIntent))
            {
                candidateSurface = SurfaceID.ForWindow(win.Id);
                candidateY = win.Frame.MinY;
                candidateScale = 0.80f;
                anchorWinX = win.Frame.MinX;
                break;
            }
        }

        if (!candidateSurface.HasValue && layout.TaskbarRect is SimRect tb && tb.Width >= 70f)
        {
            float snowH = taskbarDrift?.MaxCurrentHeight ?? 0f;
            bool hasSnow = (taskbarDrift?.TotalSnowVolume ?? 0f) > 0.6f;
            if (cursor.X >= tb.MinX && cursor.X <= tb.MaxX &&
                cursor.Y >= tb.MinY - MathF.Max(32f, snowH + 20f) && cursor.Y <= tb.MinY + 24f &&
                (hasSnow || forceIntent))
            {
                candidateSurface = SurfaceID.Taskbar;
                candidateY = tb.MinY;
                candidateScale = 1.0f;
            }
        }

        if (!candidateSurface.HasValue)
        {
            float snowH = bottomDrift?.MaxCurrentHeight ?? 0f;
            bool hasSnow = (bottomDrift?.TotalSnowVolume ?? 0f) > 0.6f;
            if (cursor.X >= 20f && cursor.X <= layout.ScreenSize.X - 20f &&
                cursor.Y >= layout.ScreenSize.Y - MathF.Max(36f, snowH + 22f) &&
                (hasSnow || forceIntent))
            {
                candidateSurface = SurfaceID.ScreenBottom;
                candidateY = layout.ScreenSize.Y - 2.0f;
                candidateScale = 1.0f;
            }
        }

        if (!candidateSurface.HasValue || horizMove <= 0.35f || speed < 10f || speed > 640f)
        {
            _gatherEffort = MathF.Max(0f, _gatherEffort - dt * 130f);
            return;
        }

        if (_gatherSurface != candidateSurface)
        {
            _gatherSurface = candidateSurface;
            _gatherEffort = 0f;
        }

        _gatherEffort += horizMove * (forceIntent ? 2.1f : 1.0f);

        if (_gatherEffort >= 52.0f)
        {
            bool tooClose = false;
            for (int j = 0; j < Snowmen.Count; j++)
            {
                if (MathF.Abs(Snowmen[j].X - cursor.X) < 46f && MathF.Abs(Snowmen[j].GroundY - candidateY) < 45f)
                {
                    tooClose = true;
                    break;
                }
            }
            if (!tooClose)
            {
                var scarf = ScarfPalette[_rng.NextUInt64() % (ulong)ScarfPalette.Length];
                var sm = new Snowman
                {
                    SurfaceId = candidateSurface.Value,
                    Phase = SnowmanPhase.RollingBase,
                    StartX = cursor.X,
                    TargetX = cursor.X,
                    X = cursor.X,
                    RollingBallX = cursor.X,
                    HopStartX = cursor.X,
                    GroundY = candidateY,
                    Scale = candidateScale,
                    FacingRight = cursorDelta.X >= 0f,
                    IsCursorDriven = true,
                    BallProgress = 0.16f,
                    SwayPhase = _rng.Range(0f, MathF.PI * 2f),
                    ThrowCooldown = _rng.Range(6.0f, 12.0f),
                    ScarfColor = scarf,
                    AnchorLastWinX = anchorWinX
                };
                Snowmen.Add(sm);
                _gatherEffort = 0f;
            }
        }
    }

    private void StepRollingBase(
        Snowman sm,
        float dt,
        SimPoint? cursorPos,
        SimPoint cursorDelta,
        bool isBoosted,
        DisplayLayout layout,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift,
        Action<SnowShedBurst, int> spawnSnowBurst)
    {
        var bounds = ShelfBounds(sm.SurfaceId, layout);
        if (sm.IsCursorDriven)
        {
            bool nearCursor = cursorPos.HasValue &&
                              MathF.Abs(cursorPos.Value.X - sm.X) < 175f &&
                              MathF.Abs(cursorPos.Value.Y - sm.GroundY) < 95f;

            if (nearCursor && cursorPos.HasValue && MathF.Abs(cursorDelta.X) > 0.25f)
            {
                float clampedX = Math.Clamp(cursorPos.Value.X, bounds.startX, bounds.endX);
                float moveDX = clampedX - sm.X;
                sm.X = clampedX;
                sm.TargetX = clampedX;
                sm.RollingBallX = clampedX;
                if (MathF.Abs(moveDX) > 0.2f) sm.FacingRight = moveDX >= 0f;

                float r = 4.0f * sm.Scale + (sm.BaseRadius - 4.0f * sm.Scale) * MathF.Min(1f, sm.BallProgress);
                sm.RollingAngle += moveDX / MathF.Max(3.5f, r);
                float gain = (MathF.Abs(cursorDelta.X) / 88.0f) * (isBoosted ? 1.45f : 1.0f);
                sm.BallProgress = MathF.Min(1.0f, sm.BallProgress + gain);
                sm.CursorIdleGrace = 0f;

                ScoopDriftUnderBall(sm.SurfaceId, sm.X, r, windowDrifts, taskbarDrift, bottomDrift);
                sm.SparkleTimer += MathF.Abs(cursorDelta.X);
                if (sm.SparkleTimer >= 16.0f)
                {
                    sm.SparkleTimer = 0f;
                    spawnSnowBurst(
                        new SnowShedBurst(
                            sm.X - (moveDX >= 0f ? 1f : -1f) * r * 0.5f,
                            sm.GroundY - 4f,
                            -moveDX * 1.4f,
                            -_rng.Range(18f, 45f),
                            2.0f
                        ),
                        2
                    );
                }
            }
            else
            {
                sm.CursorIdleGrace += dt;
                if (sm.CursorIdleGrace > 0.85f)
                {
                    sm.BallProgress = MathF.Min(1.0f, sm.BallProgress + dt * 0.72f);
                    sm.RollingAngle += dt * 4.0f * (sm.FacingRight ? 1f : -1f);
                    sm.RollingBallX = sm.X;
                }
            }

            if (sm.BallProgress >= 1.0f)
            {
                sm.Phase = SnowmanPhase.RollingTorso;
                sm.PhaseTime = 0f;
                sm.BallProgress = 0f;
                sm.CursorIdleGrace = 0f;
                sm.LandingBounce = 0.85f;
                float offset = sm.FacingRight ? -26.0f * sm.Scale : 26.0f * sm.Scale;
                sm.RollingBallX = Math.Clamp(sm.X + offset, bounds.startX, bounds.endX);
                spawnSnowBurst(new SnowShedBurst(sm.X, sm.GroundY - sm.BaseRadius, 0f, -35f, 4f), 8);
            }
        }
        else
        {
            float travelDist = MathF.Abs(sm.TargetX - sm.StartX);
            float duration = Math.Clamp(travelDist / 110.0f, 1.05f, 2.2f);
            float t = MathF.Min(1.0f, sm.PhaseTime / duration);
            float eased = 1.0f - MathF.Pow(1.0f - t, 2.0f);
            sm.X = sm.StartX + (sm.TargetX - sm.StartX) * eased;
            sm.RollingBallX = sm.X;
            sm.BallProgress = t;
            sm.RollingAngle = (sm.X - sm.StartX) / MathF.Max(4.0f, sm.BaseRadius);

            if (t >= 1.0f)
            {
                sm.X = sm.TargetX;
                sm.RollingBallX = sm.StartX;
                sm.Phase = SnowmanPhase.RollingTorso;
                sm.PhaseTime = 0f;
                sm.BallProgress = 0f;
                sm.LandingBounce = 0.85f;
                spawnSnowBurst(new SnowShedBurst(sm.X, sm.GroundY - sm.BaseRadius, 0f, -35f, 4f), 8);
            }
        }
    }

    private void StepRollingNextBall(
        Snowman sm,
        float dt,
        float ballRadius,
        float targetOffset,
        SnowmanPhase nextPhase,
        SimPoint? cursorPos,
        SimPoint cursorDelta,
        bool isBoosted,
        DisplayLayout layout,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift,
        Action<SnowShedBurst, int> spawnSnowBurst)
    {
        var bounds = ShelfBounds(sm.SurfaceId, layout);
        if (sm.IsCursorDriven)
        {
            bool nearCursor = cursorPos.HasValue &&
                              MathF.Abs(cursorPos.Value.X - sm.X) < 175f &&
                              MathF.Abs(cursorPos.Value.Y - sm.GroundY) < 95f;

            if (nearCursor && cursorPos.HasValue && MathF.Abs(cursorDelta.X) > 0.25f)
            {
                float desiredOffset = Math.Clamp(cursorPos.Value.X - sm.X, -54f * sm.Scale, 54f * sm.Scale);
                float nextX = Math.Clamp(sm.X + desiredOffset, bounds.startX, bounds.endX);
                float moveDX = nextX - sm.RollingBallX;
                sm.RollingBallX = nextX;
                sm.RollingAngle += moveDX / MathF.Max(3.0f, ballRadius);
                float gain = (MathF.Abs(cursorDelta.X) / 76.0f) * (isBoosted ? 1.45f : 1.0f);
                sm.BallProgress = MathF.Min(1.0f, sm.BallProgress + gain);
                sm.CursorIdleGrace = 0f;

                ScoopDriftUnderBall(sm.SurfaceId, sm.RollingBallX, ballRadius * (0.4f + 0.6f * sm.BallProgress), windowDrifts, taskbarDrift, bottomDrift);
                sm.SparkleTimer += MathF.Abs(cursorDelta.X);
                if (sm.SparkleTimer >= 16.0f)
                {
                    sm.SparkleTimer = 0f;
                    spawnSnowBurst(new SnowShedBurst(sm.RollingBallX, sm.GroundY - 4f, -moveDX * 1.2f, -_rng.Range(16f, 40f), 2.0f), 2);
                }
            }
            else
            {
                sm.CursorIdleGrace += dt;
                if (sm.CursorIdleGrace > 0.85f)
                {
                    float targetBallX = Math.Clamp(sm.X + targetOffset * 0.75f, bounds.startX, bounds.endX);
                    float dir = targetBallX >= sm.RollingBallX ? 1f : -1f;
                    sm.RollingBallX += (targetBallX - sm.RollingBallX) * MathF.Min(1.0f, dt * 4.5f);
                    sm.RollingAngle += dir * dt * 5.0f;
                    sm.BallProgress = MathF.Min(1.0f, sm.BallProgress + dt * 0.85f);
                }
            }
        }
        else
        {
            const float duration = 0.75f;
            float t = MathF.Min(1.0f, sm.PhaseTime / duration);
            float desiredX = Math.Clamp(sm.X + targetOffset, bounds.startX, bounds.endX);
            float prevX = sm.RollingBallX;
            sm.RollingBallX = sm.StartX + (desiredX - sm.StartX) * (1.0f - MathF.Pow(1.0f - t, 2.0f));
            sm.RollingAngle += (sm.RollingBallX - prevX) / MathF.Max(3.0f, ballRadius);
            sm.BallProgress = t;
        }

        if (sm.BallProgress >= 1.0f)
        {
            sm.HopStartX = sm.RollingBallX;
            sm.Phase = nextPhase;
            sm.PhaseTime = 0f;
        }
    }

    private static void UpdateCursorReactivity(Snowman sm, float dt, SimPoint? cursorPos, float cursorSpeed)
    {
        float headCenterY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 1.60f - sm.HeadRadius * 0.72f;
        if (!cursorPos.HasValue)
        {
            sm.HoverExcitement = MathF.Max(0f, sm.HoverExcitement - dt * 3.0f);
            sm.HoverTeaseTimer = 0f;
            sm.LookOffset = new SimPoint(
                sm.LookOffset.X + (0f - sm.LookOffset.X) * MathF.Min(1f, dt * 5.0f),
                sm.LookOffset.Y + (0f - sm.LookOffset.Y) * MathF.Min(1f, dt * 5.0f)
            );
            return;
        }

        var cur = cursorPos.Value;
        float dx = cur.X - sm.X;
        float dy = cur.Y - headCenterY;
        float dist = MathF.Sqrt(dx * dx + dy * dy);

        if (dist < 280f)
        {
            if (MathF.Abs(dx) > 6f) sm.FacingRight = dx >= 0f;
            float normX = Math.Clamp(dx / 120.0f, -1f, 1f);
            float normY = Math.Clamp(dy / 120.0f, -1f, 1f);
            sm.LookOffset = new SimPoint(
                sm.LookOffset.X + (normX - sm.LookOffset.X) * MathF.Min(1f, dt * 8.0f),
                sm.LookOffset.Y + (normY - sm.LookOffset.Y) * MathF.Min(1f, dt * 8.0f)
            );
        }
        else
        {
            sm.LookOffset = new SimPoint(
                sm.LookOffset.X + (0f - sm.LookOffset.X) * MathF.Min(1f, dt * 4.0f),
                sm.LookOffset.Y + (0f - sm.LookOffset.Y) * MathF.Min(1f, dt * 4.0f)
            );
        }

        if (dist < 74f * sm.Scale && cursorSpeed < 460f)
        {
            sm.HoverExcitement = MathF.Min(1.0f, sm.HoverExcitement + dt * 4.5f);
            sm.HoverTeaseTimer += dt;
        }
        else
        {
            sm.HoverExcitement = MathF.Max(0f, sm.HoverExcitement - dt * 3.0f);
            sm.HoverTeaseTimer = 0f;
        }
    }

    private static bool SyncSurfaceAnchor(Snowman sm, DisplayLayout layout, IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts)
    {
        if (sm.SurfaceId.Kind == SurfaceKind.Window)
        {
            ulong wid = sm.SurfaceId.WindowHandle;
            int idx = -1;
            for (int i = 0; i < layout.Windows.Count; i++)
            {
                if (layout.Windows[i].Id == wid) { idx = i; break; }
            }
            if (idx < 0) return false;

            var win = layout.Windows[idx];
            float winDX = win.Frame.MinX - sm.AnchorLastWinX;
            sm.AnchorLastWinX = win.Frame.MinX;
            sm.X += winDX;
            sm.RollingBallX += winDX;
            sm.HopStartX += winDX;
            sm.GroundY = win.Frame.MinY;
            if (windowDrifts.TryGetValue(wid, out var wd) && wd.LastShakeIntensity > 0.14f) return false;
            return true;
        }

        if (sm.SurfaceId.Kind == SurfaceKind.Taskbar)
        {
            sm.GroundY = layout.TaskbarRect.HasValue ? layout.TaskbarRect.Value.MinY : layout.ScreenSize.Y - 2.0f;
            return true;
        }

        sm.GroundY = layout.ScreenSize.Y - 2.0f;
        return true;
    }

    private static void ScoopDriftUnderBall(
        SurfaceID surfaceId,
        float ballX,
        float radius,
        IReadOnlyDictionary<ulong, SurfaceDrift> windowDrifts,
        SurfaceDrift? taskbarDrift,
        SurfaceDrift? bottomDrift)
    {
        SurfaceDrift? drift = surfaceId.Kind switch
        {
            SurfaceKind.Window => windowDrifts.TryGetValue(surfaceId.WindowHandle, out var wd) ? wd : null,
            SurfaceKind.Taskbar => taskbarDrift,
            SurfaceKind.ScreenBottom => bottomDrift,
            _ => null
        };
        drift?.ClearRange(ballX - radius * 0.6f, ballX + radius * 0.6f);
    }

    private static (float startX, float endX, float y) ShelfBounds(SurfaceID surfaceId, DisplayLayout layout)
    {
        if (surfaceId.Kind == SurfaceKind.Window)
        {
            for (int i = 0; i < layout.Windows.Count; i++)
            {
                if (layout.Windows[i].Id == surfaceId.WindowHandle)
                {
                    var f = layout.Windows[i].Frame;
                    return (f.MinX + 18f, f.MaxX - 18f, f.MinY);
                }
            }
        }
        else if (surfaceId.Kind == SurfaceKind.Taskbar && layout.TaskbarRect is SimRect tb && tb.Width >= 70f)
        {
            return (tb.MinX + 18f, tb.MaxX - 18f, tb.MinY);
        }
        return (24f, layout.ScreenSize.X - 24f, layout.ScreenSize.Y - 2.0f);
    }

    private List<SnowShedBurst> Topple(Snowman sm, float impulseX)
    {
        sm.Phase = SnowmanPhase.Toppled;
        sm.PhaseTime = 0f;
        float dir = impulseX == 0f ? (_rng.NextFloat() < 0.5f ? -1f : 1f) : (impulseX > 0f ? 1f : -1f);
        sm.ToppledBalls.Clear();
        sm.ToppledBalls.Add(new ToppledBall { X = sm.X, Y = sm.GroundY - sm.BaseRadius, VX = dir * _rng.Range(40f, 85f), VY = -_rng.Range(90f, 140f), Radius = sm.BaseRadius, AngularVelocity = dir * 5f });
        sm.ToppledBalls.Add(new ToppledBall { X = sm.X, Y = sm.GroundY - sm.BaseRadius * 2f - sm.TorsoRadius * 0.7f, VX = dir * _rng.Range(70f, 130f), VY = -_rng.Range(150f, 220f), Radius = sm.TorsoRadius, AngularVelocity = -dir * 7f });
        sm.ToppledBalls.Add(new ToppledBall { X = sm.X, Y = sm.GroundY - sm.BaseRadius * 2f - sm.TorsoRadius * 1.6f - sm.HeadRadius, VX = dir * _rng.Range(90f, 165f), VY = -_rng.Range(190f, 270f), Radius = sm.HeadRadius, AngularVelocity = dir * 9f });

        return new List<SnowShedBurst>
        {
            new(sm.X, sm.GroundY - 22f * sm.Scale, dir * 45f, -95f, 12f),
            new(sm.X, sm.GroundY - 42f * sm.Scale, -dir * 30f, -120f, 12f)
        };
    }

    private (SimPoint point, ulong? windowId) PickThrowTarget(float fromX, float fromY, DisplayLayout layout, SimPoint? cursorPos)
    {
        if (cursorPos.HasValue)
        {
            var cur = cursorPos.Value;
            float dist = MathF.Sqrt((cur.X - fromX) * (cur.X - fromX) + (cur.Y - fromY) * (cur.Y - fromY));
            if (cur.Y < fromY - 40f && dist < 420f && _rng.NextFloat() < 0.55f)
            {
                return (new SimPoint(cur.X + _rng.Range(-12f, 12f), cur.Y + _rng.Range(-12f, 12f)), null);
            }
        }

        var candidates = new List<WindowSnapshot>();
        for (int i = 0; i < layout.Windows.Count; i++)
        {
            var w = layout.Windows[i];
            if (w.Frame.Width >= 100f && w.Frame.MaxY < fromY - 20f) candidates.Add(w);
        }
        if (candidates.Count > 0)
        {
            var win = candidates[(int)(_rng.NextUInt64() % (ulong)candidates.Count)];
            float tx = _rng.Range(win.Frame.MinX + 20f, win.Frame.MaxX - 20f);
            float ty = _rng.Range(win.Frame.MinY + 12f, MathF.Min(win.Frame.MaxY - 10f, win.Frame.MinY + 90f));
            return (new SimPoint(tx, ty), win.Id);
        }

        float fallbackX = Math.Clamp(fromX + _rng.Range(-240f, 240f), 60f, layout.ScreenSize.X - 60f);
        float fallbackY = MathF.Max(80f, fromY - _rng.Range(220f, 380f));
        return (new SimPoint(fallbackX, fallbackY), null);
    }

    private void LaunchSnowball(Snowman sm, DisplayLayout layout, SimPoint? cursorPos)
    {
        float handOffsetX = (sm.FacingRight ? 16f : -16f) * sm.Scale;
        float startX = sm.X + handOffsetX;
        float startY = sm.GroundY - 36.0f * sm.Scale;
        var target = PickThrowTarget(startX, startY, layout, cursorPos);

        const float gravity = 440.0f;
        float dist = MathF.Sqrt((target.point.X - startX) * (target.point.X - startX) + (target.point.Y - startY) * (target.point.Y - startY));
        float flightTime = Math.Clamp(dist / 480.0f, 0.55f, 1.25f);
        float vx = (target.point.X - startX) / flightTime;
        float vy = (target.point.Y - startY - 0.5f * gravity * flightTime * flightTime) / flightTime;

        Projectiles.Add(new SnowballProjectile
        {
            X = startX,
            Y = startY,
            VX = vx,
            VY = vy,
            Radius = 5.5f * sm.Scale,
            Age = 0f,
            TargetWindowId = target.windowId
        });
    }

    private static (float startX, float endX, float y) ResolveShelf(DisplayLayout layout)
    {
        if (layout.TaskbarRect is SimRect tb && tb.Width >= 90f)
        {
            return (tb.MinX + 6f, tb.MaxX - 6f, tb.MinY);
        }
        return (30f, layout.ScreenSize.X - 30f, layout.ScreenSize.Y - 2.0f);
    }

    public void AppendShapeInstances(List<SnowShapeInstance> shapes, float time)
    {
        var snowWhite = new Vector4(0.97f, 0.99f, 1.0f, 1.0f);
        var carrotOrange = new Vector4(0.96f, 0.48f, 0.14f, 1.0f);
        var coalDark = new Vector4(0.15f, 0.18f, 0.22f, 1.0f);
        var twigBrown = new Vector4(0.42f, 0.27f, 0.18f, 1.0f);

        for (int i = 0; i < Snowmen.Count; i++)
        {
            var sm = Snowmen[i];
            float bounceScaleY = 1.0f - MathF.Sin(sm.LandingBounce * MathF.PI) * 0.14f;
            float bounceScaleX = 1.0f + MathF.Sin(sm.LandingBounce * MathF.PI) * 0.12f;

            switch (sm.Phase)
            {
                case SnowmanPhase.RollingBase:
                {
                    float minR = 4.0f * sm.Scale;
                    float r = minR + (sm.BaseRadius - minR) * MathF.Min(1f, sm.BallProgress);
                    shapes.Add(new SnowShapeInstance(new(sm.RollingBallX, sm.GroundY - r), new(r, r), sm.RollingAngle, SnowShapeType.SnowSphere, sm.RollingAngle, 1f, snowWhite));
                    break;
                }
                case SnowmanPhase.RollingTorso:
                {
                    shapes.Add(new SnowShapeInstance(new(sm.X, sm.GroundY - sm.BaseRadius * bounceScaleY), new(sm.BaseRadius * bounceScaleX, sm.BaseRadius * bounceScaleY), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));
                    float minR = 4.0f * sm.Scale;
                    float r = minR + (sm.TorsoRadius - minR) * MathF.Min(1f, sm.BallProgress);
                    shapes.Add(new SnowShapeInstance(new(sm.RollingBallX, sm.GroundY - r), new(r, r), sm.RollingAngle, SnowShapeType.SnowSphere, sm.RollingAngle, 1f, snowWhite));
                    break;
                }
                case SnowmanPhase.HoppingTorso:
                {
                    shapes.Add(new SnowShapeInstance(new(sm.X, sm.GroundY - sm.BaseRadius), new(sm.BaseRadius, sm.BaseRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));
                    float t = MathF.Min(1f, sm.PhaseTime / 0.38f);
                    float startY = sm.GroundY - sm.TorsoRadius;
                    float endY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 0.72f;
                    float arcLift = -32.0f * sm.Scale * MathF.Sin(t * MathF.PI);
                    float bx = sm.HopStartX + (sm.X - sm.HopStartX) * t;
                    float by = startY + (endY - startY) * t + arcLift;
                    shapes.Add(new SnowShapeInstance(new(bx, by), new(sm.TorsoRadius, sm.TorsoRadius), sm.RollingAngle + t * 3f, SnowShapeType.SnowSphere, sm.RollingAngle + t * 3f, 1f, snowWhite));
                    break;
                }
                case SnowmanPhase.RollingHead:
                {
                    float torsoY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 0.72f;
                    shapes.Add(new SnowShapeInstance(new(sm.X, sm.GroundY - sm.BaseRadius), new(sm.BaseRadius, sm.BaseRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));
                    shapes.Add(new SnowShapeInstance(new(sm.X, torsoY), new(sm.TorsoRadius * bounceScaleX, sm.TorsoRadius * bounceScaleY), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));
                    float minR = 3.2f * sm.Scale;
                    float r = minR + (sm.HeadRadius - minR) * MathF.Min(1f, sm.BallProgress);
                    shapes.Add(new SnowShapeInstance(new(sm.RollingBallX, sm.GroundY - r), new(r, r), sm.RollingAngle, SnowShapeType.SnowSphere, sm.RollingAngle, 1f, snowWhite));
                    break;
                }
                case SnowmanPhase.HoppingHead:
                {
                    float torsoY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 0.72f;
                    float headY = torsoY - sm.TorsoRadius * 0.88f - sm.HeadRadius * 0.72f;
                    shapes.Add(new SnowShapeInstance(new(sm.X, sm.GroundY - sm.BaseRadius), new(sm.BaseRadius, sm.BaseRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));
                    shapes.Add(new SnowShapeInstance(new(sm.X, torsoY), new(sm.TorsoRadius, sm.TorsoRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));
                    float t = MathF.Min(1f, sm.PhaseTime / 0.36f);
                    float startY = sm.GroundY - sm.HeadRadius;
                    float arcLift = -38.0f * sm.Scale * MathF.Sin(t * MathF.PI);
                    float bx = sm.HopStartX + (sm.X - sm.HopStartX) * t;
                    float by = startY + (headY - startY) * t + arcLift;
                    shapes.Add(new SnowShapeInstance(new(bx, by), new(sm.HeadRadius, sm.HeadRadius), sm.RollingAngle + t * 4f, SnowShapeType.SnowSphere, sm.RollingAngle + t * 4f, 1f, snowWhite));
                    break;
                }
                case SnowmanPhase.Dressing:
                {
                    float p = MathF.Min(1.0f, sm.PhaseTime / 0.85f);
                    float elastic = EaseOutBack(p);
                    DrawAssembledSnowman(sm, time, MathF.Max(0.05f, elastic), MathF.Min(1.0f, p * 1.4f), -0.3f * (1f - p), 0.3f * (1f - p), shapes, snowWhite, carrotOrange, coalDark, twigBrown);
                    break;
                }
                case SnowmanPhase.Standing:
                {
                    float wave = sm.HoverExcitement > 0.05f
                        ? MathF.Sin(time * 10.5f + sm.SwayPhase) * 0.65f * sm.HoverExcitement
                        : MathF.Sin(time * 2.1f + sm.SwayPhase) * 0.12f;
                    DrawAssembledSnowman(sm, time, 1f, 1f, -wave, wave, shapes, snowWhite, carrotOrange, coalDark, twigBrown);
                    break;
                }
                case SnowmanPhase.Throwing:
                {
                    float swing = sm.PhaseTime < 0.34f
                        ? -1.1f * (sm.PhaseTime / 0.34f)
                        : -1.1f + 2.2f * MathF.Min(1f, (sm.PhaseTime - 0.34f) / 0.25f);
                    DrawAssembledSnowman(sm, time, 1f, 1f, sm.FacingRight ? 0f : swing, sm.FacingRight ? swing : 0f, shapes, snowWhite, carrotOrange, coalDark, twigBrown);
                    break;
                }
                case SnowmanPhase.Toppled:
                {
                    float fade = MathF.Max(0f, 1.0f - MathF.Max(0f, sm.PhaseTime - 0.9f) / 0.85f);
                    for (int bIdx = 0; bIdx < sm.ToppledBalls.Count; bIdx++)
                    {
                        var b = sm.ToppledBalls[bIdx];
                        shapes.Add(new SnowShapeInstance(new(b.X, b.Y), new(b.Radius, b.Radius), b.Rotation, SnowShapeType.SnowSphere, b.Rotation, fade, snowWhite));
                    }
                    break;
                }
            }
        }

        for (int i = 0; i < Projectiles.Count; i++)
        {
            var proj = Projectiles[i];
            shapes.Add(new SnowShapeInstance(new(proj.X, proj.Y), new(proj.Radius, proj.Radius), proj.Age * 8f, SnowShapeType.SnowSphere, proj.Age * 8f, 1f, snowWhite));
        }
    }

    private static float EaseOutBack(float x)
    {
        const float c1 = 1.70158f;
        const float c3 = c1 + 1.0f;
        float t = x - 1.0f;
        return 1.0f + c3 * t * t * t + c1 * t * t;
    }

    private static void DrawAssembledSnowman(
        Snowman sm,
        float time,
        float propsScale,
        float propsAlpha,
        float leftArmSwing,
        float rightArmSwing,
        List<SnowShapeInstance> shapes,
        Vector4 snowWhite,
        Vector4 carrotOrange,
        Vector4 coalDark,
        Vector4 twigBrown)
    {
        float s = sm.Scale;
        float hopBob = sm.HoverExcitement > 0.05f
            ? MathF.Abs(MathF.Sin(time * 7.5f + sm.SwayPhase)) * 3.2f * sm.HoverExcitement * s
            : 0f;
        float sway = MathF.Sin(time * 1.6f + sm.SwayPhase) * 1.4f * s + sm.LookOffset.X * 1.6f * s;
        float dir = sm.FacingRight ? 1f : -1f;

        shapes.Add(new SnowShapeInstance(new(sm.X, sm.GroundY - sm.BaseRadius - hopBob * 0.25f), new(sm.BaseRadius, sm.BaseRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));

        float torsoY = sm.GroundY - sm.BaseRadius * 1.75f - sm.TorsoRadius * 0.72f - hopBob * 0.65f;
        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.45f, torsoY), new(sm.TorsoRadius, sm.TorsoRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));

        float headY = torsoY - sm.TorsoRadius * 0.88f - sm.HeadRadius * 0.72f + sm.LookOffset.Y * 0.9f * s - hopBob * 0.35f;
        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.85f, headY), new(sm.HeadRadius, sm.HeadRadius), 0f, SnowShapeType.SnowSphere, 0f, 1f, snowWhite));

        if (propsAlpha <= 0.02f) return;

        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.45f - 12.5f * s, torsoY - 2f * s), new(9.0f * s * propsScale, 1.4f * s), -0.45f + leftArmSwing, SnowShapeType.TwigCapsule, 0f, propsAlpha, twigBrown));
        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.45f + 12.5f * s, torsoY - 2f * s), new(9.0f * s * propsScale, 1.4f * s), 0.45f + rightArmSwing, SnowShapeType.TwigCapsule, 0f, propsAlpha, twigBrown));

        float neckY = torsoY - sm.TorsoRadius * 0.78f;
        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.65f, neckY), new(8.6f * s * propsScale, 2.5f * s), 0f, SnowShapeType.ScarfCapsule, 0f, propsAlpha, sm.ScarfColor));
        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.65f - dir * 4.2f * s, neckY + 5.2f * s), new(2.4f * s, 5.0f * s * propsScale), -dir * 0.15f, SnowShapeType.ScarfCapsule, 0f, propsAlpha, sm.ScarfColor));

        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.45f + dir * 2.2f * s, torsoY - 2.8f * s), new(1.3f * s * propsScale, 1.3f * s * propsScale), 0f, SnowShapeType.CoalOrCircle, 0f, propsAlpha, coalDark));
        shapes.Add(new SnowShapeInstance(new(sm.X + sway * 0.45f + dir * 2.2f * s, torsoY + 2.8f * s), new(1.3f * s * propsScale, 1.3f * s * propsScale), 0f, SnowShapeType.CoalOrCircle, 0f, propsAlpha, coalDark));

        float headX = sm.X + sway * 0.85f;
        float lookEyeX = sm.LookOffset.X * 1.1f * s;
        float lookEyeY = sm.LookOffset.Y * 1.1f * s;
        shapes.Add(new SnowShapeInstance(new(headX + dir * 1.4f * s + lookEyeX, headY - 2.0f * s + lookEyeY), new(1.15f * s * propsScale, 1.15f * s * propsScale), 0f, SnowShapeType.CoalOrCircle, 0f, propsAlpha, coalDark));
        shapes.Add(new SnowShapeInstance(new(headX + dir * 4.3f * s + lookEyeX, headY - 2.0f * s + lookEyeY), new(1.15f * s * propsScale, 1.15f * s * propsScale), 0f, SnowShapeType.CoalOrCircle, 0f, propsAlpha, coalDark));

        float noseAngle = (dir > 0f ? 0f : MathF.PI) + sm.LookOffset.Y * 0.22f * dir;
        shapes.Add(new SnowShapeInstance(new(headX + dir * 6.5f * s + lookEyeX * 0.7f, headY + 0.5f * s + lookEyeY * 0.7f), new(4.5f * s * propsScale, 1.8f * s * propsScale), noseAngle, SnowShapeType.Cone, 0f, propsAlpha, carrotOrange));
    }
}
