import Foundation

/// 32-byte Metal-compatible instance for falling flakes, clumps, and ice shards.
public struct SnowflakeRenderInstance: Sendable {
    public var position: SIMD2<Float>
    public var size: Float
    public var depth: Float
    public var rotation: Float
    public var kind: Float
    public var alpha: Float
    public var pad: Float

    public init(
        position: SIMD2<Float>,
        size: Float,
        depth: Float,
        rotation: Float,
        kind: Float,
        alpha: Float
    ) {
        self.position = position
        self.size = size
        self.depth = depth
        self.rotation = rotation
        self.kind = kind
        self.alpha = alpha
        self.pad = 0
    }
}

public struct RenderFrameData: Sendable {
    public var screenSize: SimPoint
    public var driftVertices: [DriftVertex]
    public var icicleVertices: [IcicleVertex]
    public var flakeInstances: [SnowflakeRenderInstance]
    public var shapeInstances: [SnowShapeInstance]
    public var interactiveSnowmanRects: [SimRect]
    public var isPausedForFullscreen: Bool
    public var activeFlakeCount: Int
    public var activeIcicleCount: Int
    public var activeSnowmanCount: Int
    public var activeSnowplowCount: Int

    public static let empty = RenderFrameData(
        screenSize: SimPoint(x: 1, y: 1),
        driftVertices: [],
        icicleVertices: [],
        flakeInstances: [],
        shapeInstances: [],
        interactiveSnowmanRects: [],
        isPausedForFullscreen: false,
        activeFlakeCount: 0,
        activeIcicleCount: 0,
        activeSnowmanCount: 0,
        activeSnowplowCount: 0
    )
}

public final class SnowfallEngine {
    public var config: SnowfallConfig
    public private(set) var screenSize: SimPoint
    public private(set) var time: Float = 0

    public let particles = ParticleSystem()
    public let snowmanSystem = SnowmanSystem()
    public let snowplowSystem = SnowplowSystem()

    public private(set) var windowDrifts: [UInt32: SurfaceDrift] = [:]
    public private(set) var icicleGroups: [UInt32: WindowIcicleGroup] = [:]
    public private(set) var dockDrift: SurfaceDrift?
    public private(set) var bottomDrift: SurfaceDrift?
    public private(set) var menuBarDrift: SurfaceDrift?

    private var orderedWindowDrifts: [SurfaceDrift] = []
    private var lastCursorPos: SimPoint?
    private var cursorVelocity = SimPoint(x: 0, y: 0)
    private var didPrewarm = false

    public init(screenSize: SimPoint, config: SnowfallConfig = SnowfallConfig()) {
        self.screenSize = screenSize
        self.config = config
    }

    public func updateScreenSize(_ newSize: SimPoint) {
        if abs(newSize.x - screenSize.x) > 1 || abs(newSize.y - screenSize.y) > 1 {
            screenSize = newSize
            dockDrift = nil
            bottomDrift = nil
            menuBarDrift = nil
            didPrewarm = false
        }
    }

    public func clearAllSnow() {
        particles.clear()
        for drift in windowDrifts.values { drift.clear() }
        dockDrift?.clear()
        bottomDrift?.clear()
        menuBarDrift?.clear()
        icicleGroups.removeAll()
        snowmanSystem.clear()
        snowplowSystem.clear()
        didPrewarm = false
    }

    public func triggerSnowplowClear(layout: DisplayLayout) {
        updateScreenSize(layout.screenSize)
        guard config.isRunning && !(config.pauseOnFullscreen && layout.hasFullscreenApp) else {
            clearAllSnow()
            return
        }
        syncSurfaces(dt: 0.016, layout: layout)
        particles.clearAmbient()
        didPrewarm = true
        snowplowSystem.launchClearSweep(
            screenSize: screenSize,
            layout: layout,
            windowDrifts: windowDrifts,
            icicleGroups: icicleGroups,
            dockDrift: dockDrift,
            bottomDrift: bottomDrift,
            menuBarDrift: menuBarDrift
        )
    }

    @discardableResult
    public func spawnSnowman(layout: DisplayLayout) -> Bool {
        snowmanSystem.spawnSnowman(layout: layout)
    }

    @discardableResult
    public func knockDownSnowman(at point: SimPoint) -> Bool {
        let bursts = snowmanSystem.knockDown(at: point)
        guard !bursts.isEmpty else { return false }
        for b in bursts {
            particles.spawnSnowBurst(
                x: b.x,
                y: b.y,
                vx: b.vx,
                vy: b.vy,
                count: 18,
                spreadX: 65,
                spreadY: 55,
                sizeRange: 2.2...5.2,
                kind: .clump
            )
        }
        return true
    }

    public func step(
        dt: Float,
        layout: DisplayLayout,
        cursorPos: SimPoint?,
        isLeftMouseDown: Bool = false,
        isOptionKeyDown: Bool = false,
        isOnBatteryOrLowPower: Bool = false
    ) -> RenderFrameData {
        updateScreenSize(layout.screenSize)

        if !config.isRunning {
            return RenderFrameData(
                screenSize: screenSize,
                driftVertices: [],
                icicleVertices: [],
                flakeInstances: [],
                shapeInstances: [],
                interactiveSnowmanRects: [],
                isPausedForFullscreen: false,
                activeFlakeCount: 0,
                activeIcicleCount: 0,
                activeSnowmanCount: 0,
                activeSnowplowCount: 0
            )
        }

        if config.pauseOnFullscreen && layout.hasFullscreenApp {
            return RenderFrameData(
                screenSize: screenSize,
                driftVertices: [],
                icicleVertices: [],
                flakeInstances: [],
                shapeInstances: [],
                interactiveSnowmanRects: [],
                isPausedForFullscreen: true,
                activeFlakeCount: 0,
                activeIcicleCount: 0,
                activeSnowmanCount: 0,
                activeSnowplowCount: 0
            )
        }

        let clampedDt = max(0.001, min(dt, 0.05))
        time += clampedDt

        let powerScale: Float = (config.batterySaverEnabled && isOnBatteryOrLowPower)
            ? 0.50
            : (config.batterySaverEnabled ? 0.72 : 1.0)

        if !didPrewarm {
            particles.prewarm(screenSize: screenSize, config: config, powerScale: powerScale)
            didPrewarm = true
        }

        // Update cursor velocity & delta
        let cursorDelta: SimPoint
        if let cur = cursorPos {
            if let prev = lastCursorPos {
                cursorDelta = SimPoint(x: cur.x - prev.x, y: cur.y - prev.y)
                let rawVX = cursorDelta.x / clampedDt
                let rawVY = cursorDelta.y / clampedDt
                cursorVelocity.x = cursorVelocity.x * 0.45 + rawVX * 0.55
                cursorVelocity.y = cursorVelocity.y * 0.45 + rawVY * 0.55
            } else {
                cursorDelta = SimPoint(x: 0, y: 0)
                cursorVelocity = SimPoint(x: 0, y: 0)
            }
            lastCursorPos = cur
        } else {
            cursorDelta = SimPoint(x: 0, y: 0)
            lastCursorPos = nil
            cursorVelocity = SimPoint(x: 0, y: 0)
        }

        // 1. Resolve window occlusion and sync window surfaces & icicles
        syncSurfaces(dt: clampedDt, layout: layout)

        // 2. Maintain & advance particles (briefly pause ambient spawn while plows sweep)
        if !snowplowSystem.isPlowing {
            particles.maintainAmbientPopulation(screenSize: screenSize, config: config, dt: clampedDt, powerScale: powerScale)
        }
        particles.step(
            dt: clampedDt,
            time: time,
            screenSize: screenSize,
            config: config,
            cursorPos: cursorPos,
            cursorVel: cursorVelocity
        )

        // 3. Cursor scooping across snow drifts & fast swipe knocking snowmen
        if config.cursorInteractionEnabled, let cur = cursorPos {
            if !snowmanSystem.isActivelyCursorBuilding {
                for drift in allActiveDrifts() {
                    let bursts = drift.scoopWithCursor(cursorX: cur.x, cursorY: cur.y, cursorVX: cursorVelocity.x, cursorVY: cursorVelocity.y)
                    emitShedBursts(bursts, kind: .clump)
                }
            }
            let swipeBursts = snowmanSystem.checkSwipeKnockDown(cursor: cur, cursorVel: cursorVelocity)
            for b in swipeBursts {
                particles.spawnSnowBurst(x: b.x, y: b.y, vx: b.vx, vy: b.vy, count: 16, spreadX: 60, spreadY: 50, sizeRange: 2.2...5.0, kind: .clump)
            }
        }

        // 4. Swept flake-to-surface accumulation (wait until active snowplow sweep completes)
        if !snowplowSystem.isPlowing {
            collideParticlesWithSurfaces()
        }

        // 5. Relax drifts & step icicles
        for drift in allActiveDrifts() {
            drift.relaxAndSmooth(maxHeight: config.maxAccumulationHeight)
        }

        if config.iciclesEnabled {
            for (winID, group) in icicleGroups {
                let idle = max(windowDrifts[winID]?.idleSeconds ?? 0, group.idleSeconds)
                let snowAmt = windowDrifts[winID]?.maxCurrentHeight ?? 0
                group.step(dt: clampedDt, idleSeconds: idle, hasSnowOrCold: snowAmt > 1.2 || idle > 5.0)
            }
        } else if !icicleGroups.isEmpty {
            for group in icicleGroups.values {
                emitShedBursts(group.snapAll(), kind: .iceShard)
            }
            icicleGroups.removeAll()
        }

        // 6. Step snowmen, cursor snowball rolling/building, & snowball projectiles
        snowmanSystem.step(
            dt: clampedDt,
            time: time,
            layout: layout,
            enabled: config.snowmenEnabled,
            cursorInteractionEnabled: config.cursorInteractionEnabled,
            cursorPos: cursorPos,
            cursorDelta: cursorDelta,
            cursorVel: cursorVelocity,
            isLeftMouseDown: isLeftMouseDown,
            isOptionKeyDown: isOptionKeyDown,
            windowDrifts: windowDrifts,
            dockDrift: dockDrift,
            bottomDrift: bottomDrift,
            spawnSnowBurst: { burst, count in
                self.particles.spawnSnowBurst(
                    x: burst.x,
                    y: burst.y,
                    vx: burst.vx,
                    vy: burst.vy,
                    count: count,
                    spreadX: 48,
                    spreadY: 42,
                    sizeRange: 2.0...4.8,
                    kind: .clump
                )
            },
            onSnowballImpact: { impact in
                if let winID = impact.targetWindowID, let drift = self.windowDrifts[winID] {
                    _ = drift.deposit(atWorldX: impact.x, amount: 2.2, maxHeight: self.config.maxAccumulationHeight)
                }
            }
        )

        // 7. Step active snowplows (clearing drifts, icicles & snowmen in path)
        let plowOut = snowplowSystem.step(
            dt: clampedDt,
            layout: layout,
            windowDrifts: windowDrifts,
            icicleGroups: icicleGroups,
            dockDrift: dockDrift,
            bottomDrift: bottomDrift,
            menuBarDrift: menuBarDrift,
            snowmanSystem: snowmanSystem
        )
        if !plowOut.bursts.isEmpty {
            emitShedBursts(plowOut.bursts, kind: .clump)
        }
        if !plowOut.icicleShards.isEmpty {
            emitShedBursts(plowOut.icicleShards, kind: .iceShard)
        }

        // 8. Assemble render-ready frame data
        return buildRenderFrameData()
    }

    private func syncSurfaces(dt: Float, layout: DisplayLayout) {
        let resolvedWindows = OcclusionSolver.resolveWindowSpans(
            windowsFrontToBack: layout.windows,
            screenWidth: screenSize.x,
            screenHeight: screenSize.y,
            menuBarHeight: layout.menuBarHeight
        )

        var seenWindowIDs = Set<UInt32>()
        var seenIcicleWindowIDs = Set<UInt32>()
        orderedWindowDrifts.removeAll(keepingCapacity: true)

        for item in resolvedWindows {
            let w = item.window
            if config.accumulateOnWindows {
                seenWindowIDs.insert(w.id)

                if let existing = windowDrifts[w.id] {
                    let bursts = existing.updateGeometry(
                        newX: w.frame.minX,
                        newY: w.frame.minY,
                        newWidth: w.frame.width,
                        dt: dt,
                        visibleSpans: item.topSpans
                    )
                    if !bursts.isEmpty {
                        emitShedBursts(bursts, kind: .clump)
                        // Shake / fast move snaps icicles underneath that window!
                        if let icGroup = icicleGroups[w.id], existing.lastShakeIntensity > 0.08 {
                            emitShedBursts(icGroup.snapAll(inheritVX: existing.vx, inheritVY: existing.vy), kind: .iceShard)
                        }
                    }
                    orderedWindowDrifts.append(existing)
                } else {
                    let drift = SurfaceDrift(
                        id: .window(w.id),
                        x: w.frame.minX,
                        y: w.frame.minY,
                        width: w.frame.width,
                        catchProbability: 1.0,
                        visibleSpans: item.topSpans
                    )
                    windowDrifts[w.id] = drift
                    orderedWindowDrifts.append(drift)
                }
            }

            // Sync icicle group for this window independently
            if config.iciclesEnabled {
                seenIcicleWindowIDs.insert(w.id)
                if let icGroup = icicleGroups[w.id] {
                    let movedDist = hypotf(w.frame.minX - icGroup.windowFrame.minX, w.frame.minY - icGroup.windowFrame.minY)
                    if movedDist > 1.2 {
                        icGroup.idleSeconds = 0
                    } else {
                        icGroup.idleSeconds += dt
                    }
                    if !config.accumulateOnWindows && movedDist > 18.0 {
                        emitShedBursts(icGroup.snapAll(), kind: .iceShard)
                    }
                    icGroup.windowFrame = w.frame
                    icGroup.visibleBottomSpans = item.bottomSpans
                } else {
                    icicleGroups[w.id] = WindowIcicleGroup(
                        windowID: w.id,
                        windowFrame: w.frame,
                        visibleBottomSpans: item.bottomSpans
                    )
                }
            }
        }

        // Release snow & icicles for closed / minimized / disappeared windows!
        let closedIDs = windowDrifts.keys.filter { !seenWindowIDs.contains($0) }
        for closedID in closedIDs {
            if let removed = windowDrifts.removeValue(forKey: closedID) {
                emitShedBursts(removed.releaseAllSnow(), kind: .clump)
            }
        }
        let closedIcicleIDs = icicleGroups.keys.filter { !seenIcicleWindowIDs.contains($0) }
        for closedID in closedIcicleIDs {
            if let removedIcicles = icicleGroups.removeValue(forKey: closedID) {
                emitShedBursts(removedIcicles.snapAll(), kind: .iceShard)
            }
        }

        // Dock & screen bottom shelf
        if config.accumulateOnDock {
            if let dock = layout.dockRect, dock.width >= 40 {
                let dockSpan = [Span1D(start: dock.minX + 6, end: dock.maxX - 6)]
                if let existingDock = dockDrift {
                    _ = existingDock.updateGeometry(newX: dock.minX, newY: dock.minY, newWidth: dock.width, dt: dt, visibleSpans: dockSpan)
                } else {
                    dockDrift = SurfaceDrift(id: .dock, x: dock.minX, y: dock.minY, width: dock.width, visibleSpans: dockSpan)
                }
            } else {
                dockDrift = nil
            }

            // Screen bottom shelf (areas outside the Dock, or full bottom if Dock is hidden)
            let bottomY = screenSize.y - 1.0
            let bottomSpans: [Span1D]
            if let dock = layout.dockRect {
                bottomSpans = Span1D(start: 0, end: screenSize.x).subtracting(start: dock.minX - 2, end: dock.maxX + 2)
            } else {
                bottomSpans = [Span1D(start: 0, end: screenSize.x)]
            }
            if let existingBottom = bottomDrift {
                _ = existingBottom.updateGeometry(newX: 0, newY: bottomY, newWidth: screenSize.x, dt: dt, visibleSpans: bottomSpans)
            } else {
                bottomDrift = SurfaceDrift(id: .screenBottom, x: 0, y: bottomY, width: screenSize.x, visibleSpans: bottomSpans)
            }
        } else {
            dockDrift = nil
            bottomDrift = nil
        }

        // Menu bar delicate frosting rim
        if config.accumulateOnMenuBar && layout.menuBarHeight > 8 {
            let menuSpan = [Span1D(start: 8, end: max(16, screenSize.x - 8))]
            if let existingMenu = menuBarDrift {
                _ = existingMenu.updateGeometry(newX: 0, newY: layout.menuBarHeight, newWidth: screenSize.x, dt: dt, visibleSpans: menuSpan)
            } else {
                menuBarDrift = SurfaceDrift(
                    id: .menuBar,
                    x: 0,
                    y: layout.menuBarHeight,
                    width: screenSize.x,
                    catchProbability: 0.14,
                    visibleSpans: menuSpan
                )
            }
        } else {
            menuBarDrift = nil
        }
    }

    private func collideParticlesWithSurfaces() {
        let accAmountBase = 0.42 * config.accumulationRate * config.flakeSize
        let maxH = config.maxAccumulationHeight

        // Surfaces checked in top-down/Z-order
        var surfaces: [SurfaceDrift] = []
        surfaces.reserveCapacity(orderedWindowDrifts.count + 3)
        if let menu = menuBarDrift { surfaces.append(menu) }
        surfaces.append(contentsOf: orderedWindowDrifts)
        if let dock = dockDrift { surfaces.append(dock) }
        if let bottom = bottomDrift { surfaces.append(bottom) }

        var idx = particles.particles.count - 1
        while idx >= 0 {
            let p = particles.particles[idx]
            if p.canAccumulate && p.vy > 0 {
                var landed = false
                for surf in surfaces {
                    if p.prevY <= surf.y + 1.5 && p.y >= surf.y - 1.5 {
                        let amount = accAmountBase * (0.55 + 0.65 * p.depth)
                        if surf.deposit(atWorldX: p.x, amount: amount, maxHeight: maxH) {
                            landed = true
                            break
                        }
                    }
                }
                if landed {
                    particles.recycleOrRemove(at: idx, screenWidth: screenSize.x, config: config)
                }
            }
            idx -= 1
        }
    }

    private func emitShedBursts(_ bursts: [SnowShedBurst], kind: SnowflakeKind) {
        for b in bursts {
            let count = max(1, min(6, Int((b.amount * 0.7).rounded())))
            particles.spawnSnowBurst(
                x: b.x,
                y: b.y,
                vx: b.vx,
                vy: b.vy,
                count: count,
                spreadX: 22,
                spreadY: 16,
                sizeRange: kind == .iceShard ? 2.2...4.4 : 2.0...4.8,
                kind: kind,
                canAccumulate: false
            )
        }
    }

    private func allActiveDrifts() -> [SurfaceDrift] {
        var result = orderedWindowDrifts
        if let dock = dockDrift { result.append(dock) }
        if let bottom = bottomDrift { result.append(bottom) }
        if let menu = menuBarDrift { result.append(menu) }
        return result
    }

    private func buildRenderFrameData() -> RenderFrameData {
        var driftVerts: [DriftVertex] = []
        driftVerts.reserveCapacity(1024)
        for drift in allActiveDrifts() {
            drift.appendMeshVertices(into: &driftVerts, maxHeight: config.maxAccumulationHeight)
        }

        var icicleVerts: [IcicleVertex] = []
        var icicleTotal = 0
        for group in icicleGroups.values {
            icicleTotal += group.icicles.count
            group.appendVertices(into: &icicleVerts)
        }

        var flakeInstances: [SnowflakeRenderInstance] = []
        flakeInstances.reserveCapacity(particles.particles.count)
        for p in particles.particles {
            flakeInstances.append(
                SnowflakeRenderInstance(
                    position: SIMD2<Float>(p.x, p.y),
                    size: p.size,
                    depth: p.depth,
                    rotation: p.rotation,
                    kind: Float(p.kind.rawValue),
                    alpha: p.alpha
                )
            )
        }

        var shapeInstances: [SnowShapeInstance] = []
        snowmanSystem.appendShapeInstances(into: &shapeInstances, time: time)
        snowplowSystem.appendShapeInstances(into: &shapeInstances, time: time)

        return RenderFrameData(
            screenSize: screenSize,
            driftVertices: driftVerts,
            icicleVertices: icicleVerts,
            flakeInstances: flakeInstances,
            shapeInstances: shapeInstances,
            interactiveSnowmanRects: snowmanSystem.interactiveHitRects(),
            isPausedForFullscreen: false,
            activeFlakeCount: particles.particles.count,
            activeIcicleCount: icicleTotal,
            activeSnowmanCount: snowmanSystem.snowmen.count,
            activeSnowplowCount: snowplowSystem.plows.count
        )
    }
}
