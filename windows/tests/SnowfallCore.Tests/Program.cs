using System;
using System.Collections.Generic;
using System.Linq;
using SnowfallCore;

var tests = new (string Name, Action Run)[]
{
    ("Windows DPI multi-monitor coordinate mapping", () =>
    {
        // Secondary 1920x1080 monitor at (1920, 0) with 150% (1.5x) DPI scaling
        var local = WindowsCoordinateMapper.PhysicalRectToScreenLocal(2070, 150, 2670, 600, 1920, 0, 1.5f);
        AssertEx.Near(100f, local.X, 0.01f, "local X");
        AssertEx.Near(100f, local.Y, 0.01f, "local Y");
        AssertEx.Near(400f, local.Width, 0.01f, "local Width");
        AssertEx.Near(300f, local.Height, 0.01f, "local Height");

        var cursor = WindowsCoordinateMapper.PhysicalPointToScreenLocal(2220, 300, 1920, 0, 1.5f);
        AssertEx.Near(200f, cursor.X, 0.01f, "cursor X");
        AssertEx.Near(200f, cursor.Y, 0.01f, "cursor Y");
    }),

    ("Occlusion solver splits and hides covered window top edges", () =>
    {
        var windows = new List<WindowSnapshot>
        {
            new(1, "Front", new SimRect(200, 150, 300, 300)),
            new(2, "Back", new SimRect(100, 200, 500, 300)),
            new(3, "Hidden", new SimRect(220, 200, 200, 150))
        };
        var resolved = OcclusionSolver.ResolveWindowSpans(windows, 1920, 1080);
        AssertEx.Equal(3, resolved.Count, "window count");
        AssertEx.Equal(1, resolved[0].TopSpans.Count, "front span count");
        AssertEx.Near(206f, resolved[0].TopSpans[0].Start, 0.01f, "front start");
        AssertEx.Equal(2, resolved[1].TopSpans.Count, "back split span count");
        AssertEx.Near(106f, resolved[1].TopSpans[0].Start, 0.01f, "back left start");
        AssertEx.Near(200f, resolved[1].TopSpans[0].End, 0.01f, "back left end");
        AssertEx.Near(500f, resolved[1].TopSpans[1].Start, 0.01f, "back right start");
        AssertEx.Near(594f, resolved[1].TopSpans[1].End, 0.01f, "back right end");
        AssertEx.Equal(0, resolved[2].TopSpans.Count, "hidden span count");
    }),

    ("Snow accumulates on windows, sheds when shaken, and drops when closed", () =>
    {
        var engine = new SnowfallEngine(new SimPoint(1280, 800));
        var layout = new DisplayLayout(new SimPoint(1280, 800), new SimRect(0, 752, 1280, 48), false,
            new List<WindowSnapshot> { new(42, "Notepad", new SimRect(200, 180, 420, 300)) });

        _ = engine.Step(0.016f, layout, null);
        AssertEx.True(engine.WindowDrifts.TryGetValue(42, out var drift) && drift != null, "window drift created");
        for (float x = 240; x <= 560; x += 8)
        {
            AssertEx.True(drift!.Deposit(x, 10f, 18f), "deposit on visible window");
        }
        drift!.RelaxAndSmooth(18f);
        float initialVol = drift.TotalSnowVolume;
        AssertEx.True(initialVol > 100f, "initial snow volume > 100");

        var frame = engine.Step(0.016f, layout, null);
        AssertEx.True(frame.DriftCurves.Count > 0, "drift curves emitted");

        var shakenLayout = new DisplayLayout(layout.ScreenSize, layout.TaskbarRect, false,
            new List<WindowSnapshot> { new(42, "Notepad", new SimRect(260, 210, 420, 300)) });
        _ = engine.Step(0.016f, shakenLayout, null);
        AssertEx.True(drift.TotalSnowVolume < initialVol, "shake sheds snow");

        int preBurstCount = engine.Particles.Particles.Count;
        var closedLayout = new DisplayLayout(layout.ScreenSize, layout.TaskbarRect, false, new List<WindowSnapshot>());
        _ = engine.Step(0.016f, closedLayout, null);
        AssertEx.True(!engine.WindowDrifts.ContainsKey(42), "closed window drift removed");
        AssertEx.True(engine.Particles.Particles.Count > preBurstCount, "closing window drops snow burst");
    }),

    ("Icicles grow on stationary windows and snap into ice shards on drag", () =>
    {
        var engine = new SnowfallEngine(new SimPoint(1280, 800));
        var layout = new DisplayLayout(new SimPoint(1280, 800), null, false,
            new List<WindowSnapshot> { new(77, "Edge", new SimRect(180, 140, 500, 320)) });

        RenderFrameData frame = new();
        for (int i = 0; i < 250; i++) frame = engine.Step(0.04f, layout, null);
        AssertEx.True(frame.ActiveIcicleCount > 0, "icicles grew");
        AssertEx.True(frame.Icicles.Count > 0, "icicle render instances emitted");

        var movedLayout = new DisplayLayout(layout.ScreenSize, null, false,
            new List<WindowSnapshot> { new(77, "Edge", new SimRect(260, 200, 500, 320)) });
        var afterMove = engine.Step(0.016f, movedLayout, null);
        AssertEx.Equal(0, afterMove.ActiveIcicleCount, "icicles snapped");
        AssertEx.True(engine.Particles.Particles.Any(p => p.Kind == SnowflakeKind.IceShard), "ice shards spawned");
    }),

    ("Multi-stage snowman rolls, hops, dresses, throws snowball, and knocks down", () =>
    {
        var engine = new SnowfallEngine(new SimPoint(1280, 800));
        var layout = new DisplayLayout(new SimPoint(1280, 800), new SimRect(0, 752, 1280, 48), false,
            new List<WindowSnapshot> { new(99, "Terminal", new SimRect(350, 180, 480, 240)) });

        AssertEx.True(engine.SpawnSnowman(layout), "snowman spawned");
        var seenPhases = new HashSet<SnowmanPhase>();
        bool sawProjectile = false;

        for (int i = 0; i < 600; i++)
        {
            _ = engine.Step(0.035f, layout, null);
            if (engine.SnowmanSystem.Snowmen.Count > 0)
                seenPhases.Add(engine.SnowmanSystem.Snowmen[0].Phase);
            if (engine.SnowmanSystem.Projectiles.Count > 0)
                sawProjectile = true;
        }

        AssertEx.True(seenPhases.Contains(SnowmanPhase.RollingBase), "RollingBase");
        AssertEx.True(seenPhases.Contains(SnowmanPhase.RollingTorso), "RollingTorso");
        AssertEx.True(seenPhases.Contains(SnowmanPhase.HoppingTorso), "HoppingTorso");
        AssertEx.True(seenPhases.Contains(SnowmanPhase.RollingHead), "RollingHead");
        AssertEx.True(seenPhases.Contains(SnowmanPhase.HoppingHead), "HoppingHead");
        AssertEx.True(seenPhases.Contains(SnowmanPhase.Dressing), "Dressing");
        AssertEx.True(seenPhases.Contains(SnowmanPhase.Standing), "Standing");
        AssertEx.True(sawProjectile, "snowball thrown");

        var sm = engine.SnowmanSystem.Snowmen[0];
        AssertEx.True(engine.KnockDownSnowman(new SimPoint(sm.HitRect.MidX, sm.HitRect.MidY)), "knockdown succeeded");
        AssertEx.Equal(SnowmanPhase.Toppled, sm.Phase, "snowman toppled");
    }),

    ("Cursor rolling builds snowman on Taskbar snow and interacts with hover and swat", () =>
    {
        var engine = new SnowfallEngine(new SimPoint(1280, 800));
        var layout = new DisplayLayout(new SimPoint(1280, 800), new SimRect(0, 752, 1280, 48), false, new List<WindowSnapshot>());

        _ = engine.Step(0.016f, layout, new SimPoint(500, 746));
        var tbDrift = engine.TaskbarDrift!;
        for (float x = 380; x <= 820; x += 4) tbDrift.Deposit(x, 14f, 18f);
        float initialSnow = tbDrift.TotalSnowVolume;

        float cx = 500f, dir = 1f;
        bool started = false;
        for (int i = 0; i < 180; i++)
        {
            cx += dir * 6f;
            if (cx > 620f) dir = -1f;
            if (cx < 480f) dir = 1f;
            _ = engine.Step(0.025f, layout, new SimPoint(cx, 746));
            if (engine.SnowmanSystem.Snowmen.Any(s => s.IsCursorDriven)) started = true;
            if (engine.SnowmanSystem.Snowmen.Any(s => s.IsCursorDriven && s.Phase == SnowmanPhase.Standing)) break;
        }
        AssertEx.True(started, "cursor rolling started snowman");
        AssertEx.True(tbDrift.TotalSnowVolume < initialSnow, "rolling consumed taskbar snow");

        var sm = engine.SnowmanSystem.Snowmen.First(s => s.IsCursorDriven);
        for (int i = 0; i < 60 && sm.Phase != SnowmanPhase.Standing; i++)
            _ = engine.Step(0.03f, layout, null);
        AssertEx.Equal(SnowmanPhase.Standing, sm.Phase, "cursor snowman reached standing");

        var hover = new SimPoint(sm.X + 28f, sm.GroundY - 30f);
        bool threw = false;
        for (int i = 0; i < 80; i++)
        {
            _ = engine.Step(0.025f, layout, hover);
            if (sm.Phase == SnowmanPhase.Throwing || engine.SnowmanSystem.Projectiles.Count > 0) threw = true;
        }
        AssertEx.True(sm.FacingRight, "tracks cursor direction");
        AssertEx.True(sm.HoverExcitement > 0.25f, "waves/bounces on hover");
        AssertEx.True(threw, "playfully throws snowball on tease");

        if (engine.SnowmanSystem.Projectiles.Count > 0)
        {
            var proj = engine.SnowmanSystem.Projectiles[0];
            int preCount = engine.SnowmanSystem.Projectiles.Count;
            _ = engine.Step(0.02f, layout, new SimPoint(proj.X - 40f, proj.Y));
            _ = engine.Step(0.02f, layout, new SimPoint(proj.X + 5f, proj.Y));
            AssertEx.True(engine.SnowmanSystem.Projectiles.Count < preCount, "cursor swatted snowball");
        }
    }),

    ("Normal-speed snowplow sweep clears drifts, snaps icicles, and topples snowmen", () =>
    {
        var engine = new SnowfallEngine(new SimPoint(1280, 800));
        var layout = new DisplayLayout(new SimPoint(1280, 800), new SimRect(0, 752, 1280, 48), false,
            new List<WindowSnapshot> { new(88, "Code", new SimRect(220, 180, 420, 260)) });

        for (int i = 0; i < 220; i++) _ = engine.Step(0.04f, layout, null);
        var wd = engine.WindowDrifts[88];
        var td = engine.TaskbarDrift!;
        for (float x = 240; x <= 610; x += 8) wd.Deposit(x, 10f, 18f);
        for (float x = 100; x <= 1150; x += 8) td.Deposit(x, 10f, 18f);

        engine.TriggerSnowplowClear(layout);
        AssertEx.True(engine.SnowplowSystem.IsPlowing, "plowing started");
        AssertEx.True(engine.SnowplowSystem.Plows.All(p => p.Speed >= 115f && p.Speed <= 260f), "normal snowplow speed");

        var first = engine.Step(0.02f, layout, null);
        AssertEx.True(first.ActiveSnowplowCount >= 2, "window + taskbar plows spawned");
        AssertEx.True(first.Shapes.Any(s => s.ShapeType == SnowShapeType.CurvedPlowBlade), "plow blade emitted");

        bool sawSpray = false;
        var lastFrame = first;
        for (int i = 0; i < 340; i++)
        {
            lastFrame = engine.Step(0.03f, layout, null);
            if (engine.Particles.Particles.Any(p => p.Kind == SnowflakeKind.Clump)) sawSpray = true;
            if (lastFrame.ActiveSnowplowCount == 0) break;
        }
        AssertEx.True(sawSpray, "plow spray clumps emitted");
        AssertEx.True(wd.TotalSnowVolume < 0.01f, "window drift cleared");
        AssertEx.True(td.TotalSnowVolume < 0.01f, "taskbar drift cleared");
        AssertEx.Equal(0, engine.IcicleGroups[88].Icicles.Count, "icicles snapped");
        AssertEx.Equal(0, lastFrame.ActiveSnowplowCount, "plows finished cleanly");
    }),

    ("Fullscreen app pauses simulation cleanly", () =>
    {
        var engine = new SnowfallEngine(new SimPoint(1920, 1080));
        var frame = engine.Step(0.016f, new DisplayLayout(new SimPoint(1920, 1080), null, true), null);
        AssertEx.True(frame.IsPausedForFullscreen, "paused on fullscreen");
        AssertEx.Equal(0, frame.Flakes.Count, "no flakes emitted");
        AssertEx.Equal(0, frame.DriftCurves.Count, "no drifts emitted");
    })
};

int passed = 0;
foreach (var (name, run) in tests)
{
    try
    {
        run();
        Console.WriteLine($"[PASS] {name}");
        passed++;
    }
    catch (Exception ex)
    {
        Console.Error.WriteLine($"[FAIL] {name}: {ex.Message}");
        return 1;
    }
}

Console.WriteLine($"All {passed}/{tests.Length} SnowfallCore tests passed.");
return 0;

static class AssertEx
{
    public static void True(bool cond, string message)
    {
        if (!cond) throw new Exception($"Assertion failed: {message}");
    }

    public static void Equal<T>(T expected, T actual, string message)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
        {
            throw new Exception($"Assertion failed ({message}): expected {expected}, got {actual}");
        }
    }

    public static void Near(float expected, float actual, float tol, string message)
    {
        if (MathF.Abs(expected - actual) > tol)
        {
            throw new Exception($"Assertion failed ({message}): expected {expected} ± {tol}, got {actual}");
        }
    }
}
