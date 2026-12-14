import Testing
import CoreGraphics
@testable import SnowfallCore

@Suite("SnowfallCore Physics, Occlusion & Layout Tests")
struct SnowfallCoreTests {

    @Test("Metal struct layouts and offsets match Shaders.metal")
    func metalStructLayoutsMatchShaders() {
        #expect(MemoryLayout<DriftVertex>.stride == 32)
        #expect(MemoryLayout<DriftVertex>.offset(of: \.position) == 0)
        #expect(MemoryLayout<DriftVertex>.offset(of: \.normal) == 8)
        #expect(MemoryLayout<DriftVertex>.offset(of: \.heightNorm) == 16)
        #expect(MemoryLayout<DriftVertex>.offset(of: \.worldX) == 20)
        #expect(MemoryLayout<DriftVertex>.offset(of: \.alpha) == 24)

        #expect(MemoryLayout<IcicleVertex>.stride == 24)
        #expect(MemoryLayout<IcicleVertex>.offset(of: \.position) == 0)
        #expect(MemoryLayout<IcicleVertex>.offset(of: \.uv) == 8)
        #expect(MemoryLayout<IcicleVertex>.offset(of: \.seed) == 16)
        #expect(MemoryLayout<IcicleVertex>.offset(of: \.alpha) == 20)

        #expect(MemoryLayout<SnowflakeRenderInstance>.stride == 32)
        #expect(MemoryLayout<SnowflakeRenderInstance>.offset(of: \.position) == 0)
        #expect(MemoryLayout<SnowflakeRenderInstance>.offset(of: \.size) == 8)
        #expect(MemoryLayout<SnowflakeRenderInstance>.offset(of: \.depth) == 12)
        #expect(MemoryLayout<SnowflakeRenderInstance>.offset(of: \.rotation) == 16)
        #expect(MemoryLayout<SnowflakeRenderInstance>.offset(of: \.kind) == 20)
        #expect(MemoryLayout<SnowflakeRenderInstance>.offset(of: \.alpha) == 24)

        #expect(MemoryLayout<SnowShapeInstance>.stride == 48)
        #expect(MemoryLayout<SnowShapeInstance>.offset(of: \.center) == 0)
        #expect(MemoryLayout<SnowShapeInstance>.offset(of: \.halfSize) == 8)
        #expect(MemoryLayout<SnowShapeInstance>.offset(of: \.rotation) == 16)
        #expect(MemoryLayout<SnowShapeInstance>.offset(of: \.shapeType) == 20)
        #expect(MemoryLayout<SnowShapeInstance>.offset(of: \.extra) == 24)
        #expect(MemoryLayout<SnowShapeInstance>.offset(of: \.color) == 32)
    }

    @Test("Multi-monitor CGWindowBounds to screen-local coordinate conversion")
    func coordinateMappingMultiMonitor() {
        let primaryHeight: CGFloat = 900
        let secondaryAppKitFrame = CGRect(x: 0, y: 900, width: 1920, height: 1080)

        let cgWin = CGRect(x: 100, y: -1030, width: 400, height: 300)
        let appKitWin = CoordinateMapper.cgRectToAppKitGlobal(cgWin, primaryScreenHeight: primaryHeight)
        let localWin = CoordinateMapper.appKitGlobalToScreenLocal(appKitWin, screenFrame: secondaryAppKitFrame)

        #expect(abs(localWin.x - 100) < 0.01)
        #expect(abs(localWin.y - 50) < 0.01)
        #expect(abs(localWin.width - 400) < 0.01)
        #expect(abs(localWin.height - 300) < 0.01)

        let localMouse = CoordinateMapper.appKitPointToScreenLocal(CGPoint(x: 200, y: 1880), screenFrame: secondaryAppKitFrame)
        #expect(abs(localMouse.x - 200) < 0.01)
        #expect(abs(localMouse.y - 100) < 0.01)
    }

    @Test("Occlusion solver splits and hides covered top edges")
    func occlusionSolverSplitsAndHidesCoveredTopEdges() {
        let front = WindowSnapshot(id: 1, ownerName: "Front", frame: SimRect(x: 200, y: 150, width: 300, height: 300))
        let back = WindowSnapshot(id: 2, ownerName: "Back", frame: SimRect(x: 100, y: 200, width: 500, height: 300))
        let fullyCovered = WindowSnapshot(id: 3, ownerName: "Hidden", frame: SimRect(x: 220, y: 200, width: 200, height: 150))

        let resolved = OcclusionSolver.resolveWindowSpans(
            windowsFrontToBack: [front, back, fullyCovered],
            screenWidth: 1440,
            screenHeight: 900,
            menuBarHeight: 25
        )

        #expect(resolved.count == 3)
        #expect(resolved[0].topSpans == [Span1D(start: 208, end: 492)])
        #expect(resolved[1].topSpans == [Span1D(start: 108, end: 200), Span1D(start: 500, end: 592)])
        #expect(resolved[2].topSpans.isEmpty)
    }

    @Test("Snow accumulates on windows, sheds when shaken, and drops when closed")
    func snowAccumulationWindowShakeAndCloseDrop() throws {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let winRect = SimRect(x: 200, y: 180, width: 420, height: 300)
        let win = WindowSnapshot(id: 42, ownerName: "Notes", frame: winRect)
        let layout = DisplayLayout(
            screenSize: SimPoint(x: 1280, y: 800),
            menuBarHeight: 25,
            dockRect: SimRect(x: 340, y: 740, width: 600, height: 56),
            windows: [win]
        )

        _ = engine.step(dt: 0.016, layout: layout, cursorPos: nil)
        let drift = try #require(engine.windowDrifts[42])

        for x in stride(from: Float(240), through: Float(560), by: 8) {
            #expect(drift.deposit(atWorldX: x, amount: 10.0, maxHeight: 18.0))
        }
        drift.relaxAndSmooth(maxHeight: 18.0)
        let initialVolume = drift.totalSnowVolume
        #expect(initialVolume > 100.0)

        var verts: [DriftVertex] = []
        drift.appendMeshVertices(into: &verts, maxHeight: 18.0)
        #expect(verts.count > 12)

        // Shake / rapidly drag window downward -> snow sheds off
        let shakenWin = WindowSnapshot(id: 42, ownerName: "Notes", frame: SimRect(x: 260, y: 210, width: 420, height: 300))
        let shakenLayout = DisplayLayout(screenSize: layout.screenSize, menuBarHeight: 25, dockRect: layout.dockRect, windows: [shakenWin])
        _ = engine.step(dt: 0.016, layout: shakenLayout, cursorPos: nil)
        let afterShakeVolume = engine.windowDrifts[42]?.totalSnowVolume ?? 0
        #expect(afterShakeVolume < initialVolume)

        // Close window -> drift removed & burst particles spawned
        let preBurstCount = engine.particles.particles.count
        let closedLayout = DisplayLayout(screenSize: layout.screenSize, menuBarHeight: 25, dockRect: layout.dockRect, windows: [])
        _ = engine.step(dt: 0.016, layout: closedLayout, cursorPos: nil)
        #expect(engine.windowDrifts[42] == nil)
        #expect(engine.particles.particles.count > preBurstCount)
    }

    @Test("Icicles grow on stationary windows and snap into ice shards on drag")
    func iciclesGrowWhenIdleAndSnapOnShake() {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let win = WindowSnapshot(id: 77, ownerName: "Safari", frame: SimRect(x: 180, y: 140, width: 500, height: 320))
        let layout = DisplayLayout(screenSize: SimPoint(x: 1280, y: 800), menuBarHeight: 25, windows: [win])

        var frame = RenderFrameData.empty
        for _ in 0..<250 {
            frame = engine.step(dt: 0.04, layout: layout, cursorPos: nil)
        }
        #expect(frame.activeIcicleCount > 0)
        #expect(frame.icicleVertices.count > 0)

        let movedWin = WindowSnapshot(id: 77, ownerName: "Safari", frame: SimRect(x: 260, y: 200, width: 500, height: 320))
        let movedLayout = DisplayLayout(screenSize: layout.screenSize, menuBarHeight: 25, windows: [movedWin])
        let afterMove = engine.step(dt: 0.016, layout: movedLayout, cursorPos: nil)
        #expect(afterMove.activeIcicleCount == 0)
        #expect(engine.particles.particles.contains { $0.kind == .iceShard })
    }

    @Test("Snowman rolls in, builds, throws snowball at window, and knocks down")
    func snowmanBuildsThrowsAndKnocksDown() throws {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let targetWin = WindowSnapshot(id: 99, ownerName: "Terminal", frame: SimRect(x: 350, y: 180, width: 480, height: 240))
        let layout = DisplayLayout(
            screenSize: SimPoint(x: 1280, y: 800),
            menuBarHeight: 25,
            dockRect: SimRect(x: 340, y: 740, width: 600, height: 56),
            windows: [targetWin]
        )

        #expect(engine.spawnSnowman(layout: layout))
        #expect(engine.snowmanSystem.snowmen.count == 1)

        var seenPhases: Set<SnowmanPhase> = []
        var sawProjectile = false
        for _ in 0..<600 {
            _ = engine.step(dt: 0.035, layout: layout, cursorPos: nil)
            if let sm = engine.snowmanSystem.snowmen.first {
                seenPhases.insert(sm.phase)
            }
            if !engine.snowmanSystem.projectiles.isEmpty {
                sawProjectile = true
            }
        }
        #expect(seenPhases.contains(.rollingBase))
        #expect(seenPhases.contains(.rollingTorso))
        #expect(seenPhases.contains(.hoppingTorso))
        #expect(seenPhases.contains(.rollingHead))
        #expect(seenPhases.contains(.hoppingHead))
        #expect(seenPhases.contains(.dressing))
        #expect(seenPhases.contains(.standing))
        #expect(sawProjectile)
        let sm = try #require(engine.snowmanSystem.snowmen.first)

        let hitCenter = SimPoint(x: sm.hitRect.midX, y: sm.hitRect.midY)
        #expect(engine.knockDownSnowman(at: hitCenter))
        #expect(sm.phase == .toppled)
    }

    @Test("Cursor sweep scoops snow from drifts")
    func cursorScoopsSnowFromDrift() throws {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let win = WindowSnapshot(id: 55, ownerName: "Finder", frame: SimRect(x: 200, y: 300, width: 400, height: 250))
        let layout = DisplayLayout(screenSize: SimPoint(x: 1280, y: 800), menuBarHeight: 25, windows: [win])

        _ = engine.step(dt: 0.016, layout: layout, cursorPos: SimPoint(x: 250, y: 294))
        let drift = try #require(engine.windowDrifts[55])
        for x in stride(from: Float(260), through: Float(380), by: 4) {
            _ = drift.deposit(atWorldX: x, amount: 12.0, maxHeight: 18.0)
        }
        let before = drift.totalSnowVolume
        #expect(before > 50.0)

        // Rapid horizontal cursor swipe right along the snow drift
        _ = engine.step(dt: 0.016, layout: layout, cursorPos: SimPoint(x: 320, y: 294))
        _ = engine.step(dt: 0.016, layout: layout, cursorPos: SimPoint(x: 360, y: 294))
        let after = drift.totalSnowVolume
        #expect(after < before)
    }

    @Test("Fullscreen app pauses simulation cleanly")
    func fullscreenPauseReturnsEmptyFrame() {
        var cfg = SnowfallConfig()
        cfg.pauseOnFullscreen = true
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1440, y: 900), config: cfg)
        let fsLayout = DisplayLayout(screenSize: SimPoint(x: 1440, y: 900), hasFullscreenApp: true)

        let frame = engine.step(dt: 0.016, layout: fsLayout, cursorPos: nil)
        #expect(frame.isPausedForFullscreen)
        #expect(frame.flakeInstances.isEmpty)
        #expect(frame.driftVertices.isEmpty)
    }

    @Test("Snowplow sweep clears drifts, snaps icicles, topples snowmen, and emits truck shapes")
    func snowplowClearsDriftsIciclesAndSnowman() throws {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let win = WindowSnapshot(id: 88, ownerName: "Xcode", frame: SimRect(x: 220, y: 180, width: 420, height: 260))
        let dock = SimRect(x: 340, y: 740, width: 600, height: 56)
        let layout = DisplayLayout(screenSize: SimPoint(x: 1280, y: 800), menuBarHeight: 25, dockRect: dock, windows: [win])

        // Let icicles grow and deposit snow on both window & Dock, plus spawn a snowman
        for _ in 0..<220 {
            _ = engine.step(dt: 0.04, layout: layout, cursorPos: nil)
        }
        let winDrift = try #require(engine.windowDrifts[88])
        let dockDrift = try #require(engine.dockDrift)
        for x in stride(from: Float(240), through: Float(610), by: 8) {
            _ = winDrift.deposit(atWorldX: x, amount: 10.0, maxHeight: 18.0)
        }
        for x in stride(from: Float(360), through: Float(910), by: 8) {
            _ = dockDrift.deposit(atWorldX: x, amount: 10.0, maxHeight: 18.0)
        }
        _ = engine.spawnSnowman(layout: layout)
        // Advance slightly so snowman rolls into Dock center
        for _ in 0..<60 {
            _ = engine.step(dt: 0.03, layout: layout, cursorPos: nil)
        }
        #expect(winDrift.totalSnowVolume > 50.0)
        #expect(dockDrift.totalSnowVolume > 50.0)
        #expect((engine.icicleGroups[88]?.icicles.count ?? 0) > 0)

        engine.triggerSnowplowClear(layout: layout)
        #expect(engine.snowplowSystem.isPlowing)
        #expect(engine.snowplowSystem.plows.allSatisfy { $0.speed >= 115 && $0.speed <= 260 })

        let firstFrame = engine.step(dt: 0.02, layout: layout, cursorPos: nil)
        #expect(firstFrame.activeSnowplowCount >= 2)
        #expect(firstFrame.shapeInstances.contains { $0.shapeType == 5 })
        #expect(firstFrame.shapeInstances.contains { $0.shapeType == 6 })

        // Step at normal snowplow speed until all plows exit (~4.5s)
        var sawSprayClump = false
        var finalFrame = firstFrame
        for _ in 0..<260 {
            finalFrame = engine.step(dt: 0.03, layout: layout, cursorPos: nil)
            if engine.particles.particles.contains(where: { $0.kind == .clump }) {
                sawSprayClump = true
            }
            if finalFrame.activeSnowplowCount == 0 {
                break
            }
        }

        #expect(sawSprayClump)
        #expect(winDrift.totalSnowVolume < 0.01)
        #expect(dockDrift.totalSnowVolume < 0.01)
        #expect((engine.icicleGroups[88]?.icicles.count ?? 0) == 0)
        #expect(finalFrame.activeSnowplowCount == 0)
    }

    @Test("Snowplow always spawns on empty desktop when Clear Snow is triggered")
    func snowplowSpawnsOnEmptyDesktop() {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let layout = DisplayLayout(screenSize: SimPoint(x: 1280, y: 800), menuBarHeight: 25, dockRect: nil, windows: [])
        engine.triggerSnowplowClear(layout: layout)
        let frame = engine.step(dt: 0.016, layout: layout, cursorPos: nil)
        #expect(frame.activeSnowplowCount >= 1)
        #expect(frame.shapeInstances.contains { $0.shapeType == 6 })
    }

    @Test("Cursor rolling snow builds a snowman and interacts with hover and snowball swat")
    func cursorRollsSnowballBuildsAndInteractsWithSnowman() throws {
        let engine = SnowfallEngine(screenSize: SimPoint(x: 1280, y: 800))
        let dock = SimRect(x: 340, y: 740, width: 600, height: 56)
        let layout = DisplayLayout(screenSize: SimPoint(x: 1280, y: 800), menuBarHeight: 25, dockRect: dock, windows: [])

        _ = engine.step(dt: 0.016, layout: layout, cursorPos: SimPoint(x: 500, y: 734))
        let dockDrift = try #require(engine.dockDrift)
        for x in stride(from: Float(380), through: Float(820), by: 4) {
            _ = dockDrift.deposit(atWorldX: x, amount: 14.0, maxHeight: 18.0)
        }
        let initialDockSnow = dockDrift.totalSnowVolume
        #expect(initialDockSnow > 100.0)

        // Rub cursor smoothly across Dock snow to gather and roll snowballs
        var cx: Float = 500
        var dir: Float = 1
        var cursorBuiltStarted = false
        for _ in 0..<180 {
            cx += dir * 6.0
            if cx > 620 { dir = -1 }
            if cx < 480 { dir = 1 }
            _ = engine.step(dt: 0.025, layout: layout, cursorPos: SimPoint(x: cx, y: 734), isLeftMouseDown: false)
            if engine.snowmanSystem.snowmen.contains(where: { $0.isCursorDriven }) {
                cursorBuiltStarted = true
            }
            if engine.snowmanSystem.snowmen.contains(where: { $0.isCursorDriven && $0.phase == .standing }) {
                break
            }
        }

        #expect(cursorBuiltStarted)
        #expect(dockDrift.totalSnowVolume < initialDockSnow)

        let sm = try #require(engine.snowmanSystem.snowmen.first(where: { $0.isCursorDriven }))
        // Ensure snowman finishes dressing if still in dressing/hopping
        for _ in 0..<60 where sm.phase != .standing {
            _ = engine.step(dt: 0.03, layout: layout, cursorPos: nil)
        }
        #expect(sm.phase == .standing)

        // Hover cursor beside the snowman -> tracks facing direction, excites & playfully throws snowball
        let hoverPoint = SimPoint(x: sm.x + 28, y: sm.groundY - 30)
        var threwAtCursor = false
        for _ in 0..<80 {
            _ = engine.step(dt: 0.025, layout: layout, cursorPos: hoverPoint)
            if sm.phase == .throwing || !engine.snowmanSystem.projectiles.isEmpty {
                threwAtCursor = true
            }
        }
        #expect(sm.facingRight == true)
        #expect(sm.hoverExcitement > 0.25)
        #expect(threwAtCursor)

        // Swat flying snowball out of the air with a fast cursor swipe
        if let proj = engine.snowmanSystem.projectiles.first {
            let preSwatCount = engine.snowmanSystem.projectiles.count
            _ = engine.step(dt: 0.02, layout: layout, cursorPos: SimPoint(x: proj.x - 40, y: proj.y))
            _ = engine.step(dt: 0.02, layout: layout, cursorPos: SimPoint(x: proj.x + 5, y: proj.y))
            #expect(engine.snowmanSystem.projectiles.count < preSwatCount)
        }
    }
}
