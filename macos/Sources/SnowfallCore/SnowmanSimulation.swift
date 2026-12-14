import Foundation

public enum SnowmanPhase: Equatable, Sendable {
    case rollingBase
    case rollingTorso
    case hoppingTorso
    case rollingHead
    case hoppingHead
    case dressing
    case standing
    case throwing
    case toppled
}

/// 48-byte Metal-compatible instance for 3D-shaded snowman parts, snowballs & snowplows.
/// Matches Metal `struct SnowShapeInstance` with 16-byte alignment (`float4 color`).
public struct SnowShapeInstance: Sendable {
    public var center: SIMD2<Float>
    public var halfSize: SIMD2<Float>
    public var rotation: Float
    /// 0 = 3D snow sphere, 1 = carrot/beam cone, 2 = coal/wheel/beacon, 3 = scarf/arm, 4 = twig, 5 = beveled box, 6 = curved plow blade
    public var shapeType: Float
    public var extra: SIMD2<Float>   // x = rollAngle / gloss / dir, y = alpha
    public var color: SIMD4<Float>

    public init(
        center: SIMD2<Float>,
        halfSize: SIMD2<Float>,
        rotation: Float = 0,
        shapeType: Float = 0,
        rollAngle: Float = 0,
        alpha: Float = 1,
        color: SIMD4<Float>
    ) {
        self.center = center
        self.halfSize = halfSize
        self.rotation = rotation
        self.shapeType = shapeType
        self.extra = SIMD2<Float>(rollAngle, alpha)
        self.color = color
    }
}

public struct SnowballProjectile: Sendable {
    public var x: Float
    public var y: Float
    public var vx: Float
    public var vy: Float
    public var radius: Float
    public var age: Float
    public var targetWindowID: UInt32?

    public init(
        x: Float,
        y: Float,
        vx: Float,
        vy: Float,
        radius: Float = 5.5,
        age: Float = 0,
        targetWindowID: UInt32? = nil
    ) {
        self.x = x
        self.y = y
        self.vx = vx
        self.vy = vy
        self.radius = radius
        self.age = age
        self.targetWindowID = targetWindowID
    }
}

public struct ToppledBall: Sendable {
    public var x: Float
    public var y: Float
    public var vx: Float
    public var vy: Float
    public var radius: Float
    public var rotation: Float
    public var angularVelocity: Float
}

public final class Snowman {
    public let id: UUID
    public var surfaceID: SurfaceID
    public var phase: SnowmanPhase
    public var x: Float
    public var groundY: Float
    public var targetX: Float
    public var startX: Float
    public var scale: Float
    public var facingRight: Bool
    public var isCursorDriven: Bool

    public var phaseTime: Float = 0
    public var ballProgress: Float = 0
    public var rollingBallX: Float
    public var rollingAngle: Float = 0
    public var hopStartX: Float
    public var landingBounce: Float = 0
    public var cursorIdleGrace: Float = 0
    public var sparkleTimer: Float = 0

    public var swayPhase: Float
    public var throwCooldown: Float
    public var didLaunchThrow: Bool = false
    public var hoverExcitement: Float = 0
    public var hoverTeaseTimer: Float = 0
    public var lookOffset: SimPoint = SimPoint(x: 0, y: 0)
    public var anchorLastWinX: Float = 0

    public var scarfColor: SIMD4<Float>
    public var toppledBalls: [ToppledBall] = []

    public var baseRadius: Float { 15.0 * scale }
    public var torsoRadius: Float { 11.0 * scale }
    public var headRadius: Float { 8.0 * scale }

    public init(
        id: UUID = UUID(),
        surfaceID: SurfaceID = .dock,
        startX: Float,
        targetX: Float,
        groundY: Float,
        scale: Float = 1.0,
        facingRight: Bool,
        isCursorDriven: Bool = false,
        initialPhase: SnowmanPhase = .rollingBase,
        swayPhase: Float,
        throwCooldown: Float,
        scarfColor: SIMD4<Float>,
        anchorLastWinX: Float = 0
    ) {
        self.id = id
        self.surfaceID = surfaceID
        self.phase = initialPhase
        self.x = isCursorDriven ? targetX : startX
        self.startX = startX
        self.targetX = targetX
        self.groundY = groundY
        self.scale = scale
        self.facingRight = facingRight
        self.isCursorDriven = isCursorDriven
        self.rollingBallX = isCursorDriven ? targetX : startX
        self.hopStartX = targetX
        self.swayPhase = swayPhase
        self.throwCooldown = throwCooldown
        self.scarfColor = scarfColor
        self.anchorLastWinX = anchorLastWinX
    }

    public var isInteractive: Bool {
        phase == .standing || phase == .throwing || phase == .dressing
    }

    public var isBuildingPhase: Bool {
        switch phase {
        case .rollingBase, .rollingTorso, .hoppingTorso, .rollingHead, .hoppingHead:
            return true
        default:
            return false
        }
    }

    /// Clickable / swipeable bounding rectangle in screen-local points.
    public var hitRect: SimRect {
        let halfW: Float = 26.0 * scale
        let totalH: Float = 62.0 * scale
        return SimRect(x: x - halfW, y: groundY - totalH, width: halfW * 2, height: totalH + 4)
    }

    public var isFinished: Bool {
        phase == .toppled && phaseTime > 1.75
    }
}

public struct SnowballImpactEvent: Sendable {
    public var x: Float
    public var y: Float
    public var targetWindowID: UInt32?
}

public struct CursorBuildState: Sendable {
    public var targetSurface: SurfaceID?
    public var gatherEffort: Float = 0
}

public final class SnowmanSystem {
    public private(set) var snowmen: [Snowman] = []
    public private(set) var projectiles: [SnowballProjectile] = []
    private var rng = FastRNG(seed: 0x5A0F_AA11_BEEF_1234)
    private var nextAutoSpawnTimer: Float = 12.0
    private let maxActiveSnowmen = 2
    private var cursorBuildState = CursorBuildState()

    private let scarfPalette: [SIMD4<Float>] = [
        SIMD4<Float>(0.88, 0.23, 0.25, 1.0), // festive crimson
        SIMD4<Float>(0.16, 0.62, 0.72, 1.0), // winter teal
        SIMD4<Float>(0.24, 0.48, 0.85, 1.0), // cobalt blue
        SIMD4<Float>(0.86, 0.56, 0.16, 1.0)  // warm amber
    ]

    public init() {}

    /// True while the user's cursor is actively gathering/rolling snow into a snowman.
    public var isActivelyCursorBuilding: Bool {
        snowmen.contains { $0.isCursorDriven && $0.isBuildingPhase }
    }

    public func clear() {
        snowmen.removeAll(keepingCapacity: true)
        projectiles.removeAll(keepingCapacity: true)
        cursorBuildState = CursorBuildState()
        nextAutoSpawnTimer = 10.0
    }

    public func interactiveHitRects() -> [SimRect] {
        snowmen.filter { $0.isInteractive }.map { $0.hitRect }
    }

    @discardableResult
    public func spawnSnowman(layout: DisplayLayout) -> Bool {
        guard snowmen.count < maxActiveSnowmen else { return false }
        let shelf = resolveShelf(layout: layout)
        guard shelf.endX - shelf.startX >= 70 else { return false }

        var chosenTarget = rng.range(shelf.startX + 26, shelf.endX - 26)
        for _ in 0..<6 {
            let candidate = rng.range(shelf.startX + 26, shelf.endX - 26)
            let clear = snowmen.allSatisfy { abs($0.targetX - candidate) > 78 }
            if clear {
                chosenTarget = candidate
                break
            }
        }

        let fromLeft = chosenTarget < layout.screenSize.x * 0.5 ? true : (rng.nextFloat() < 0.5)
        let startX = fromLeft ? max(0, shelf.startX - 22) : min(layout.screenSize.x, shelf.endX + 22)
        let scarf = scarfPalette[Int(rng.nextUInt64() % UInt64(scarfPalette.count))]

        let surfaceID: SurfaceID = layout.dockRect != nil ? .dock : .screenBottom
        let snowman = Snowman(
            surfaceID: surfaceID,
            startX: startX,
            targetX: chosenTarget,
            groundY: shelf.y,
            scale: 1.0,
            facingRight: chosenTarget > startX,
            isCursorDriven: false,
            initialPhase: .rollingBase,
            swayPhase: rng.range(0, .pi * 2),
            throwCooldown: rng.range(5.5, 10.5),
            scarfColor: scarf
        )
        snowmen.append(snowman)
        return true
    }

    /// Knocks down a snowman if `point` hits its interactive rect. Returns snow burst locations.
    public func knockDown(at point: SimPoint) -> [SnowShedBurst] {
        for sm in snowmen where sm.isInteractive && sm.hitRect.contains(x: point.x, y: point.y) {
            return topple(sm, impulseX: (sm.x - point.x) * 3.0)
        }
        return []
    }

    public func checkSwipeKnockDown(cursor: SimPoint, cursorVel: SimPoint) -> [SnowShedBurst] {
        let speed = hypotf(cursorVel.x, cursorVel.y)
        guard speed > 620 else { return [] }
        for sm in snowmen where sm.isInteractive && sm.hitRect.contains(x: cursor.x, y: cursor.y) {
            return topple(sm, impulseX: cursorVel.x * 0.25)
        }
        return []
    }

    /// Topples any snowmen caught in the path of a passing snowplow.
    public func toppleInsideRange(
        minX: Float,
        maxX: Float,
        impulseDir: Float,
        matchingSurface: SurfaceID? = nil
    ) -> [SnowShedBurst] {
        let lo = min(minX, maxX)
        let hi = max(minX, maxX)
        var bursts: [SnowShedBurst] = []
        for sm in snowmen where sm.phase != .toppled && sm.x >= lo && sm.x <= hi {
            if let filter = matchingSurface, sm.surfaceID != filter { continue }
            bursts.append(contentsOf: topple(sm, impulseX: impulseDir * 120.0))
        }
        return bursts
    }

    public func step(
        dt: Float,
        time: Float,
        layout: DisplayLayout,
        enabled: Bool,
        cursorInteractionEnabled: Bool = true,
        cursorPos: SimPoint? = nil,
        cursorDelta: SimPoint = SimPoint(x: 0, y: 0),
        cursorVel: SimPoint = SimPoint(x: 0, y: 0),
        isLeftMouseDown: Bool = false,
        isOptionKeyDown: Bool = false,
        windowDrifts: [UInt32: SurfaceDrift] = [:],
        dockDrift: SurfaceDrift? = nil,
        bottomDrift: SurfaceDrift? = nil,
        spawnSnowBurst: (SnowShedBurst, Int) -> Void,
        onSnowballImpact: (SnowballImpactEvent) -> Void
    ) {
        let clampedDt = min(dt, 0.05)

        if !enabled {
            if !snowmen.isEmpty || !projectiles.isEmpty {
                clear()
            }
            return
        }

        let shelf = resolveShelf(layout: layout)

        // 1. Detect cursor rolling snow along Dock, screen bottom, or window tops to start a cursor-built snowman
        if cursorInteractionEnabled, let cursor = cursorPos {
            handleCursorRollDetection(
                dt: clampedDt,
                cursor: cursor,
                cursorDelta: cursorDelta,
                cursorVel: cursorVel,
                isLeftMouseDown: isLeftMouseDown,
                isOptionKeyDown: isOptionKeyDown,
                layout: layout,
                shelf: shelf,
                windowDrifts: windowDrifts,
                dockDrift: dockDrift,
                bottomDrift: bottomDrift
            )
        } else {
            cursorBuildState.gatherEffort = max(0, cursorBuildState.gatherEffort - clampedDt * 120)
        }

        // 2. Auto spawn periodically on Dock/floor
        if snowmen.count < maxActiveSnowmen {
            nextAutoSpawnTimer -= clampedDt
            if nextAutoSpawnTimer <= 0 {
                _ = spawnSnowman(layout: layout)
                nextAutoSpawnTimer = rng.range(24.0, 42.0)
            }
        }

        let cursorSpeed = hypotf(cursorVel.x, cursorVel.y)

        // 3. Step snowmen
        var i = 0
        while i < snowmen.count {
            let sm = snowmen[i]
            sm.phaseTime += clampedDt
            sm.landingBounce = max(0, sm.landingBounce - clampedDt * 4.0)

            // Sync surface anchor & handle window movement / shake / close
            if sm.phase != .toppled {
                if !syncSurfaceAnchor(sm, layout: layout, windowDrifts: windowDrifts) {
                    let dropBursts = topple(sm, impulseX: rng.range(-40, 40))
                    for b in dropBursts {
                        spawnSnowBurst(b, 14)
                    }
                    i += 1
                    continue
                }
            }

            switch sm.phase {
            case .rollingBase:
                stepRollingBase(
                    sm,
                    dt: clampedDt,
                    cursorPos: cursorInteractionEnabled ? cursorPos : nil,
                    cursorDelta: cursorDelta,
                    isBoosted: isLeftMouseDown || isOptionKeyDown,
                    layout: layout,
                    windowDrifts: windowDrifts,
                    dockDrift: dockDrift,
                    bottomDrift: bottomDrift,
                    spawnSnowBurst: spawnSnowBurst
                )

            case .rollingTorso:
                stepRollingNextBall(
                    sm,
                    dt: clampedDt,
                    ballRadius: sm.torsoRadius,
                    targetOffset: sm.facingRight ? -26.0 * sm.scale : 26.0 * sm.scale,
                    nextPhase: .hoppingTorso,
                    cursorPos: cursorInteractionEnabled ? cursorPos : nil,
                    cursorDelta: cursorDelta,
                    isBoosted: isLeftMouseDown || isOptionKeyDown,
                    layout: layout,
                    windowDrifts: windowDrifts,
                    dockDrift: dockDrift,
                    bottomDrift: bottomDrift,
                    spawnSnowBurst: spawnSnowBurst
                )

            case .hoppingTorso:
                let duration: Float = 0.38
                if sm.phaseTime >= duration {
                    sm.phase = .rollingHead
                    sm.phaseTime = 0
                    sm.ballProgress = 0
                    sm.landingBounce = 1.0
                    let side: Float = sm.facingRight ? 28.0 * sm.scale : -28.0 * sm.scale
                    sm.rollingBallX = sm.isCursorDriven ? sm.x + side * 0.6 : sm.startX
                    let torsoY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 0.72
                    spawnSnowBurst(SnowShedBurst(x: sm.x, y: torsoY, vx: 0, vy: -45, amount: 5), 10)
                }

            case .rollingHead:
                stepRollingNextBall(
                    sm,
                    dt: clampedDt,
                    ballRadius: sm.headRadius,
                    targetOffset: sm.facingRight ? 22.0 * sm.scale : -22.0 * sm.scale,
                    nextPhase: .hoppingHead,
                    cursorPos: cursorInteractionEnabled ? cursorPos : nil,
                    cursorDelta: cursorDelta,
                    isBoosted: isLeftMouseDown || isOptionKeyDown,
                    layout: layout,
                    windowDrifts: windowDrifts,
                    dockDrift: dockDrift,
                    bottomDrift: bottomDrift,
                    spawnSnowBurst: spawnSnowBurst
                )

            case .hoppingHead:
                let duration: Float = 0.36
                if sm.phaseTime >= duration {
                    sm.phase = .dressing
                    sm.phaseTime = 0
                    sm.landingBounce = 1.0
                    let headY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 1.60 - sm.headRadius * 0.72
                    spawnSnowBurst(SnowShedBurst(x: sm.x, y: headY, vx: 0, vy: -55, amount: 6), 14)
                }

            case .dressing:
                if sm.phaseTime >= 0.85 {
                    sm.phase = .standing
                    sm.phaseTime = 0
                }

            case .standing:
                updateCursorReactivity(
                    sm,
                    dt: clampedDt,
                    cursorPos: cursorInteractionEnabled ? cursorPos : nil,
                    cursorSpeed: cursorSpeed,
                    layout: layout
                )

                sm.throwCooldown -= clampedDt
                let teaseThrow = sm.hoverTeaseTimer >= 1.35
                if sm.throwCooldown <= 0 || teaseThrow {
                    sm.phase = .throwing
                    sm.phaseTime = 0
                    sm.didLaunchThrow = false
                    sm.hoverTeaseTimer = 0
                    if teaseThrow, let cur = cursorPos {
                        sm.facingRight = cur.x >= sm.x
                    } else if let target = pickThrowTarget(fromX: sm.x, fromY: sm.groundY - 38 * sm.scale, layout: layout, cursorPos: cursorInteractionEnabled ? cursorPos : nil) {
                        sm.facingRight = target.point.x >= sm.x
                    }
                }

            case .throwing:
                updateCursorReactivity(
                    sm,
                    dt: clampedDt,
                    cursorPos: cursorInteractionEnabled ? cursorPos : nil,
                    cursorSpeed: cursorSpeed,
                    layout: layout
                )
                if !sm.didLaunchThrow && sm.phaseTime >= 0.34 {
                    sm.didLaunchThrow = true
                    launchSnowball(from: sm, layout: layout, cursorPos: cursorInteractionEnabled ? cursorPos : nil)
                }
                if sm.phaseTime >= 0.78 {
                    sm.phase = .standing
                    sm.phaseTime = 0
                    sm.throwCooldown = rng.range(7.0, 14.0)
                }

            case .toppled:
                let gravity: Float = 520.0
                for bIdx in 0..<sm.toppledBalls.count {
                    var b = sm.toppledBalls[bIdx]
                    b.vy += gravity * clampedDt
                    b.x += b.vx * clampedDt
                    b.y += b.vy * clampedDt
                    b.rotation += b.angularVelocity * clampedDt
                    if b.y + b.radius >= sm.groundY {
                        b.y = sm.groundY - b.radius
                        b.vy = -abs(b.vy) * 0.42
                        b.vx *= 0.78
                    }
                    sm.toppledBalls[bIdx] = b
                }
            }

            if sm.isFinished {
                snowmen.remove(at: i)
            } else {
                i += 1
            }
        }

        // 4. Update flying snowball projectiles + cursor deflection
        let gravity: Float = 440.0
        var pIdx = 0
        while pIdx < projectiles.count {
            var proj = projectiles[pIdx]
            proj.age += clampedDt
            proj.vy += gravity * clampedDt
            proj.x += proj.vx * clampedDt
            proj.y += proj.vy * clampedDt

            var hit: SnowballImpactEvent?

            // Swat/deflect flying snowball with moving cursor!
            if cursorInteractionEnabled, let cur = cursorPos, proj.age > 0.12 {
                let dCursor = hypotf(proj.x - cur.x, proj.y - cur.y)
                if dCursor <= proj.radius + 20.0 && cursorSpeed > 150.0 {
                    spawnSnowBurst(
                        SnowShedBurst(
                            x: proj.x,
                            y: proj.y,
                            vx: cursorVel.x * 0.35,
                            vy: cursorVel.y * 0.25 - 40,
                            amount: 6.5
                        ),
                        20
                    )
                    projectiles.swapAt(pIdx, projectiles.count - 1)
                    projectiles.removeLast()
                    continue
                }
            }

            for win in layout.windows {
                if win.frame.contains(x: proj.x, y: proj.y) && proj.age > 0.14 {
                    hit = SnowballImpactEvent(x: proj.x, y: proj.y, targetWindowID: win.id)
                    break
                }
            }

            if hit == nil && (proj.y >= layout.screenSize.y - 2 || proj.x < -30 || proj.x > layout.screenSize.x + 30 || proj.age > 4.5) {
                hit = SnowballImpactEvent(x: proj.x, y: min(proj.y, layout.screenSize.y - 4), targetWindowID: nil)
            }

            if let impact = hit {
                spawnSnowBurst(
                    SnowShedBurst(
                        x: impact.x,
                        y: impact.y,
                        vx: proj.vx * 0.15,
                        vy: -45,
                        amount: 8.0
                    ),
                    22
                )
                onSnowballImpact(impact)
                projectiles.swapAt(pIdx, projectiles.count - 1)
                projectiles.removeLast()
            } else {
                projectiles[pIdx] = proj
                pIdx += 1
            }
        }
    }

    // MARK: - Cursor Snowball Rolling & Building Helpers

    private func handleCursorRollDetection(
        dt: Float,
        cursor: SimPoint,
        cursorDelta: SimPoint,
        cursorVel: SimPoint,
        isLeftMouseDown: Bool,
        isOptionKeyDown: Bool,
        layout: DisplayLayout,
        shelf: (startX: Float, endX: Float, y: Float),
        windowDrifts: [UInt32: SurfaceDrift],
        dockDrift: SurfaceDrift?,
        bottomDrift: SurfaceDrift?
    ) {
        // If already building with cursor, no need to start another one
        guard !isActivelyCursorBuilding else {
            cursorBuildState.gatherEffort = 0
            return
        }
        guard snowmen.count < maxActiveSnowmen + 1 else { return }

        let speed = hypotf(cursorVel.x, cursorVel.y)
        let horizMove = abs(cursorDelta.x)
        let forceIntent = isLeftMouseDown || isOptionKeyDown

        var candidateSurface: SurfaceID?
        var candidateY: Float = shelf.y
        var candidateScale: Float = 1.0
        var anchorWinX: Float = 0

        // Check visible windows first (front-to-back)
        for win in layout.windows {
            let drift = windowDrifts[win.id]
            let snowH = drift?.maxCurrentHeight ?? 0
            let hasSnow = (drift?.totalSnowVolume ?? 0) > 0.8
            if cursor.x >= win.frame.minX + 14 && cursor.x <= win.frame.maxX - 14
                && cursor.y >= win.frame.minY - max(22, snowH + 16) && cursor.y <= win.frame.minY + 18
                && (hasSnow || forceIntent) {
                candidateSurface = .window(win.id)
                candidateY = win.frame.minY
                candidateScale = 0.80
                anchorWinX = win.frame.minX
                break
            }
        }

        // Check Dock shelf
        if candidateSurface == nil, let dock = layout.dockRect, dock.width >= 70 {
            let snowH = dockDrift?.maxCurrentHeight ?? 0
            let hasSnow = (dockDrift?.totalSnowVolume ?? 0) > 0.6
            if cursor.x >= dock.minX && cursor.x <= dock.maxX
                && cursor.y >= dock.minY - max(32, snowH + 20) && cursor.y <= dock.minY + 24
                && (hasSnow || forceIntent) {
                candidateSurface = .dock
                candidateY = dock.minY
                candidateScale = 1.0
            }
        }

        // Check screen bottom shelf
        if candidateSurface == nil {
            let snowH = bottomDrift?.maxCurrentHeight ?? 0
            let hasSnow = (bottomDrift?.totalSnowVolume ?? 0) > 0.6
            if cursor.x >= 20 && cursor.x <= layout.screenSize.x - 20
                && cursor.y >= layout.screenSize.y - max(36, snowH + 22)
                && (hasSnow || forceIntent) {
                candidateSurface = .screenBottom
                candidateY = layout.screenSize.y - 2.0
                candidateScale = 1.0
            }
        }

        guard let surface = candidateSurface, horizMove > 0.35, speed >= 10 && speed <= 640 else {
            cursorBuildState.gatherEffort = max(0, cursorBuildState.gatherEffort - dt * 130)
            return
        }

        if cursorBuildState.targetSurface != surface {
            cursorBuildState.targetSurface = surface
            cursorBuildState.gatherEffort = 0
        }

        let multiplier: Float = forceIntent ? 2.1 : 1.0
        cursorBuildState.gatherEffort += horizMove * multiplier

        if cursorBuildState.gatherEffort >= 52.0 {
            // Avoid overlapping an existing snowman
            let tooClose = snowmen.contains { abs($0.x - cursor.x) < 46 && abs($0.groundY - candidateY) < 45 }
            if !tooClose {
                let scarf = scarfPalette[Int(rng.nextUInt64() % UInt64(scarfPalette.count))]
                let sm = Snowman(
                    surfaceID: surface,
                    startX: cursor.x,
                    targetX: cursor.x,
                    groundY: candidateY,
                    scale: candidateScale,
                    facingRight: cursorDelta.x >= 0,
                    isCursorDriven: true,
                    initialPhase: .rollingBase,
                    swayPhase: rng.range(0, .pi * 2),
                    throwCooldown: rng.range(6.0, 12.0),
                    scarfColor: scarf,
                    anchorLastWinX: anchorWinX
                )
                sm.ballProgress = 0.16
                snowmen.append(sm)
                cursorBuildState.gatherEffort = 0
            }
        }
    }

    private func stepRollingBase(
        _ sm: Snowman,
        dt: Float,
        cursorPos: SimPoint?,
        cursorDelta: SimPoint,
        isBoosted: Bool,
        layout: DisplayLayout,
        windowDrifts: [UInt32: SurfaceDrift],
        dockDrift: SurfaceDrift?,
        bottomDrift: SurfaceDrift?,
        spawnSnowBurst: (SnowShedBurst, Int) -> Void
    ) {
        if sm.isCursorDriven {
            let bounds = shelfBounds(for: sm.surfaceID, layout: layout)
            let nearCursor = cursorPos.map {
                abs($0.x - sm.x) < 175 && abs($0.y - sm.groundY) < 95
            } ?? false

            if nearCursor, let cur = cursorPos, abs(cursorDelta.x) > 0.25 {
                let clampedX = max(bounds.startX, min(bounds.endX, cur.x))
                let moveDX = clampedX - sm.x
                sm.x = clampedX
                sm.targetX = clampedX
                sm.rollingBallX = clampedX
                if abs(moveDX) > 0.2 {
                    sm.facingRight = moveDX >= 0
                }
                let r = 4.0 * sm.scale + (sm.baseRadius - 4.0 * sm.scale) * min(1, sm.ballProgress)
                sm.rollingAngle += moveDX / max(3.5, r)
                let gain = (abs(cursorDelta.x) / 88.0) * (isBoosted ? 1.45 : 1.0)
                sm.ballProgress = min(1.0, sm.ballProgress + gain)
                sm.cursorIdleGrace = 0

                // Scoop underlying snow drift into the rolling snowball & emit sparkles
                scoopDriftUnderBall(
                    surfaceID: sm.surfaceID,
                    ballX: sm.x,
                    radius: r,
                    windowDrifts: windowDrifts,
                    dockDrift: dockDrift,
                    bottomDrift: bottomDrift
                )
                sm.sparkleTimer += abs(cursorDelta.x)
                if sm.sparkleTimer >= 16.0 {
                    sm.sparkleTimer = 0
                    spawnSnowBurst(
                        SnowShedBurst(
                            x: sm.x - (moveDX >= 0 ? 1 : -1) * r * 0.5,
                            y: sm.groundY - 4,
                            vx: -moveDX * 1.4,
                            vy: -rng.range(18, 45),
                            amount: 2.0
                        ),
                        2
                    )
                }
            } else {
                sm.cursorIdleGrace += dt
                if sm.cursorIdleGrace > 0.85 {
                    let prevX = sm.x
                    sm.ballProgress = min(1.0, sm.ballProgress + dt * 0.72)
                    sm.rollingAngle += dt * 4.0 * (sm.facingRight ? 1 : -1)
                    sm.rollingBallX = sm.x
                    _ = prevX
                }
            }

            if sm.ballProgress >= 1.0 {
                sm.phase = .rollingTorso
                sm.phaseTime = 0
                sm.ballProgress = 0
                sm.cursorIdleGrace = 0
                sm.landingBounce = 0.85
                let offset: Float = sm.facingRight ? -26.0 * sm.scale : 26.0 * sm.scale
                sm.rollingBallX = max(bounds.startX, min(bounds.endX, sm.x + offset))
                spawnSnowBurst(SnowShedBurst(x: sm.x, y: sm.groundY - sm.baseRadius, vx: 0, vy: -35, amount: 4), 8)
            }
        } else {
            let travelDist = abs(sm.targetX - sm.startX)
            let duration = max(1.05, min(2.2, travelDist / 110.0))
            let t = min(1.0, sm.phaseTime / duration)
            let eased = 1.0 - powf(1.0 - t, 2.0)
            sm.x = sm.startX + (sm.targetX - sm.startX) * eased
            sm.rollingBallX = sm.x
            sm.ballProgress = t
            sm.rollingAngle = (sm.x - sm.startX) / max(4.0, sm.baseRadius)

            if t >= 1.0 {
                sm.x = sm.targetX
                sm.rollingBallX = sm.startX
                sm.phase = .rollingTorso
                sm.phaseTime = 0
                sm.ballProgress = 0
                sm.landingBounce = 0.85
                spawnSnowBurst(SnowShedBurst(x: sm.x, y: sm.groundY - sm.baseRadius, vx: 0, vy: -35, amount: 4), 8)
            }
        }
    }

    private func stepRollingNextBall(
        _ sm: Snowman,
        dt: Float,
        ballRadius: Float,
        targetOffset: Float,
        nextPhase: SnowmanPhase,
        cursorPos: SimPoint?,
        cursorDelta: SimPoint,
        isBoosted: Bool,
        layout: DisplayLayout,
        windowDrifts: [UInt32: SurfaceDrift],
        dockDrift: SurfaceDrift?,
        bottomDrift: SurfaceDrift?,
        spawnSnowBurst: (SnowShedBurst, Int) -> Void
    ) {
        let bounds = shelfBounds(for: sm.surfaceID, layout: layout)
        if sm.isCursorDriven {
            let nearCursor = cursorPos.map {
                abs($0.x - sm.x) < 175 && abs($0.y - sm.groundY) < 95
            } ?? false

            if nearCursor, let cur = cursorPos, abs(cursorDelta.x) > 0.25 {
                let desiredOffset = max(-54 * sm.scale, min(54 * sm.scale, cur.x - sm.x))
                let nextX = max(bounds.startX, min(bounds.endX, sm.x + desiredOffset))
                let moveDX = nextX - sm.rollingBallX
                sm.rollingBallX = nextX
                sm.rollingAngle += moveDX / max(3.0, ballRadius)
                let gain = (abs(cursorDelta.x) / 76.0) * (isBoosted ? 1.45 : 1.0)
                sm.ballProgress = min(1.0, sm.ballProgress + gain)
                sm.cursorIdleGrace = 0

                scoopDriftUnderBall(
                    surfaceID: sm.surfaceID,
                    ballX: sm.rollingBallX,
                    radius: ballRadius * (0.4 + 0.6 * sm.ballProgress),
                    windowDrifts: windowDrifts,
                    dockDrift: dockDrift,
                    bottomDrift: bottomDrift
                )
                sm.sparkleTimer += abs(cursorDelta.x)
                if sm.sparkleTimer >= 16.0 {
                    sm.sparkleTimer = 0
                    spawnSnowBurst(
                        SnowShedBurst(
                            x: sm.rollingBallX,
                            y: sm.groundY - 4,
                            vx: -moveDX * 1.2,
                            vy: -rng.range(16, 40),
                            amount: 2.0
                        ),
                        2
                    )
                }
            } else {
                sm.cursorIdleGrace += dt
                if sm.cursorIdleGrace > 0.85 {
                    let targetBallX = max(bounds.startX, min(bounds.endX, sm.x + targetOffset * 0.75))
                    let dir: Float = targetBallX >= sm.rollingBallX ? 1 : -1
                    sm.rollingBallX += (targetBallX - sm.rollingBallX) * min(1.0, dt * 4.5)
                    sm.rollingAngle += dir * dt * 5.0
                    sm.ballProgress = min(1.0, sm.ballProgress + dt * 0.85)
                }
            }
        } else {
            let duration: Float = 0.75
            let t = min(1.0, sm.phaseTime / duration)
            let desiredX = max(bounds.startX, min(bounds.endX, sm.x + targetOffset))
            let startRollX = sm.startX
            let prevX = sm.rollingBallX
            sm.rollingBallX = startRollX + (desiredX - startRollX) * (1.0 - powf(1.0 - t, 2.0))
            sm.rollingAngle += (sm.rollingBallX - prevX) / max(3.0, ballRadius)
            sm.ballProgress = t
        }

        if sm.ballProgress >= 1.0 {
            sm.hopStartX = sm.rollingBallX
            sm.phase = nextPhase
            sm.phaseTime = 0
        }
    }

    private func updateCursorReactivity(
        _ sm: Snowman,
        dt: Float,
        cursorPos: SimPoint?,
        cursorSpeed: Float,
        layout: DisplayLayout
    ) {
        let headCenterY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 1.60 - sm.headRadius * 0.72
        guard let cur = cursorPos else {
            sm.hoverExcitement = max(0, sm.hoverExcitement - dt * 3.0)
            sm.hoverTeaseTimer = 0
            sm.lookOffset.x += (0 - sm.lookOffset.x) * min(1, dt * 5.0)
            sm.lookOffset.y += (0 - sm.lookOffset.y) * min(1, dt * 5.0)
            return
        }

        let dx = cur.x - sm.x
        let dy = cur.y - headCenterY
        let dist = hypotf(dx, dy)

        if dist < 280 {
            if abs(dx) > 6 {
                sm.facingRight = dx >= 0
            }
            let normX = max(-1, min(1, dx / 120.0))
            let normY = max(-1, min(1, dy / 120.0))
            sm.lookOffset.x += (normX - sm.lookOffset.x) * min(1, dt * 8.0)
            sm.lookOffset.y += (normY - sm.lookOffset.y) * min(1, dt * 8.0)
        } else {
            sm.lookOffset.x += (0 - sm.lookOffset.x) * min(1, dt * 4.0)
            sm.lookOffset.y += (0 - sm.lookOffset.y) * min(1, dt * 4.0)
        }

        if dist < 74 * sm.scale && cursorSpeed < 460 {
            sm.hoverExcitement = min(1.0, sm.hoverExcitement + dt * 4.5)
            sm.hoverTeaseTimer += dt
        } else {
            sm.hoverExcitement = max(0, sm.hoverExcitement - dt * 3.0)
            sm.hoverTeaseTimer = 0
        }
        _ = layout
    }

    private func syncSurfaceAnchor(
        _ sm: Snowman,
        layout: DisplayLayout,
        windowDrifts: [UInt32: SurfaceDrift]
    ) -> Bool {
        switch sm.surfaceID {
        case .window(let wid):
            guard let win = layout.windows.first(where: { $0.id == wid }) else {
                return false
            }
            let winDX = win.frame.minX - sm.anchorLastWinX
            sm.anchorLastWinX = win.frame.minX
            sm.x += winDX
            sm.rollingBallX += winDX
            sm.hopStartX += winDX
            sm.groundY = win.frame.minY
            if let wd = windowDrifts[wid], wd.lastShakeIntensity > 0.14 {
                return false
            }
            return true

        case .dock:
            if let dock = layout.dockRect {
                sm.groundY = dock.minY
            } else {
                sm.groundY = layout.screenSize.y - 2.0
            }
            return true

        case .screenBottom, .menuBar:
            sm.groundY = layout.screenSize.y - 2.0
            return true
        }
    }

    private func scoopDriftUnderBall(
        surfaceID: SurfaceID,
        ballX: Float,
        radius: Float,
        windowDrifts: [UInt32: SurfaceDrift],
        dockDrift: SurfaceDrift?,
        bottomDrift: SurfaceDrift?
    ) {
        let drift: SurfaceDrift?
        switch surfaceID {
        case .window(let wid): drift = windowDrifts[wid]
        case .dock: drift = dockDrift
        case .screenBottom: drift = bottomDrift
        case .menuBar: drift = nil
        }
        _ = drift?.clearRange(minWorldX: ballX - radius * 0.6, maxWorldX: ballX + radius * 0.6)
    }

    private func shelfBounds(for surfaceID: SurfaceID, layout: DisplayLayout) -> (startX: Float, endX: Float, y: Float) {
        switch surfaceID {
        case .window(let wid):
            if let win = layout.windows.first(where: { $0.id == wid }) {
                return (win.frame.minX + 18, win.frame.maxX - 18, win.frame.minY)
            }
        case .dock:
            if let dock = layout.dockRect, dock.width >= 70 {
                return (dock.minX + 18, dock.maxX - 18, dock.minY)
            }
        case .screenBottom, .menuBar:
            break
        }
        return (24, layout.screenSize.x - 24, layout.screenSize.y - 2.0)
    }

    private func topple(_ sm: Snowman, impulseX: Float) -> [SnowShedBurst] {
        sm.phase = .toppled
        sm.phaseTime = 0
        let dir: Float = impulseX == 0 ? (rng.nextFloat() < 0.5 ? -1 : 1) : (impulseX > 0 ? 1 : -1)
        sm.toppledBalls = [
            ToppledBall(x: sm.x, y: sm.groundY - sm.baseRadius, vx: dir * rng.range(40, 85), vy: -rng.range(90, 140), radius: sm.baseRadius, rotation: 0, angularVelocity: dir * 5),
            ToppledBall(x: sm.x, y: sm.groundY - sm.baseRadius * 2 - sm.torsoRadius * 0.7, vx: dir * rng.range(70, 130), vy: -rng.range(150, 220), radius: sm.torsoRadius, rotation: 0, angularVelocity: -dir * 7),
            ToppledBall(x: sm.x, y: sm.groundY - sm.baseRadius * 2 - sm.torsoRadius * 1.6 - sm.headRadius, vx: dir * rng.range(90, 165), vy: -rng.range(190, 270), radius: sm.headRadius, rotation: 0, angularVelocity: dir * 9)
        ]

        return [
            SnowShedBurst(x: sm.x, y: sm.groundY - 22 * sm.scale, vx: dir * 45, vy: -95, amount: 12),
            SnowShedBurst(x: sm.x, y: sm.groundY - 42 * sm.scale, vx: -dir * 30, vy: -120, amount: 12)
        ]
    }

    private func pickThrowTarget(fromX: Float, fromY: Float, layout: DisplayLayout, cursorPos: SimPoint?) -> (point: SimPoint, windowID: UInt32?)? {
        // 50% chance to playfully aim near cursor if cursor is above the snowman
        if let cur = cursorPos, cur.y < fromY - 40 && hypotf(cur.x - fromX, cur.y - fromY) < 420 && rng.nextFloat() < 0.55 {
            return (SimPoint(x: cur.x + rng.range(-12, 12), y: cur.y + rng.range(-12, 12)), nil)
        }

        let candidates = layout.windows.filter { $0.frame.width >= 100 && $0.frame.maxY < fromY - 20 }
        if !candidates.isEmpty {
            let win = candidates[Int(rng.nextUInt64() % UInt64(candidates.count))]
            let tx = rng.range(win.frame.minX + 20, win.frame.maxX - 20)
            let ty = rng.range(win.frame.minY + 12, min(win.frame.maxY - 10, win.frame.minY + 90))
            return (SimPoint(x: tx, y: ty), win.id)
        }
        let tx = max(60, min(layout.screenSize.x - 60, fromX + rng.range(-240, 240)))
        let ty = max(80, fromY - rng.range(220, 380))
        return (SimPoint(x: tx, y: ty), nil)
    }

    private func launchSnowball(from sm: Snowman, layout: DisplayLayout, cursorPos: SimPoint?) {
        let handOffsetX: Float = (sm.facingRight ? 16 : -16) * sm.scale
        let startX = sm.x + handOffsetX
        let startY = sm.groundY - 36.0 * sm.scale
        guard let target = pickThrowTarget(fromX: startX, fromY: startY, layout: layout, cursorPos: cursorPos) else { return }

        let gravity: Float = 440.0
        let flightTime = max(0.55, min(1.25, hypotf(target.point.x - startX, target.point.y - startY) / 480.0))
        let vx = (target.point.x - startX) / flightTime
        let vy = (target.point.y - startY - 0.5 * gravity * flightTime * flightTime) / flightTime

        projectiles.append(
            SnowballProjectile(
                x: startX,
                y: startY,
                vx: vx,
                vy: vy,
                radius: 5.5 * sm.scale,
                age: 0,
                targetWindowID: target.windowID
            )
        )
    }

    private func resolveShelf(layout: DisplayLayout) -> (startX: Float, endX: Float, y: Float) {
        if let dock = layout.dockRect, dock.width >= 90 {
            return (dock.minX + 6, dock.maxX - 6, dock.minY)
        }
        return (30, layout.screenSize.x - 30, layout.screenSize.y - 2)
    }

    // MARK: - Shape Instance Emission

    /// Converts active snowmen and flying snowballs into Metal/CG shape primitives.
    public func appendShapeInstances(into shapes: inout [SnowShapeInstance], time: Float) {
        let snowWhite = SIMD4<Float>(0.97, 0.99, 1.0, 1.0)
        let carrotOrange = SIMD4<Float>(0.96, 0.48, 0.14, 1.0)
        let coalDark = SIMD4<Float>(0.15, 0.18, 0.22, 1.0)
        let twigBrown = SIMD4<Float>(0.42, 0.27, 0.18, 1.0)

        for sm in snowmen {
            let bounceScaleY = 1.0 - sinf(sm.landingBounce * .pi) * 0.14
            let bounceScaleX = 1.0 + sinf(sm.landingBounce * .pi) * 0.12

            switch sm.phase {
            case .rollingBase:
                let minR = 4.0 * sm.scale
                let r = minR + (sm.baseRadius - minR) * min(1, sm.ballProgress)
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.rollingBallX, sm.groundY - r),
                    halfSize: SIMD2<Float>(r, r),
                    rotation: sm.rollingAngle,
                    shapeType: 0,
                    rollAngle: sm.rollingAngle,
                    alpha: 1,
                    color: snowWhite
                ))

            case .rollingTorso:
                // Planted base + rolling torso ball beside it
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.x, sm.groundY - sm.baseRadius * bounceScaleY),
                    halfSize: SIMD2<Float>(sm.baseRadius * bounceScaleX, sm.baseRadius * bounceScaleY),
                    shapeType: 0,
                    alpha: 1,
                    color: snowWhite
                ))
                let minR = 4.0 * sm.scale
                let r = minR + (sm.torsoRadius - minR) * min(1, sm.ballProgress)
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.rollingBallX, sm.groundY - r),
                    halfSize: SIMD2<Float>(r, r),
                    rotation: sm.rollingAngle,
                    shapeType: 0,
                    rollAngle: sm.rollingAngle,
                    alpha: 1,
                    color: snowWhite
                ))

            case .hoppingTorso:
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.x, sm.groundY - sm.baseRadius),
                    halfSize: SIMD2<Float>(sm.baseRadius, sm.baseRadius),
                    shapeType: 0,
                    alpha: 1,
                    color: snowWhite
                ))
                let t = min(1, sm.phaseTime / 0.38)
                let startY = sm.groundY - sm.torsoRadius
                let endY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 0.72
                let arcLift = -32.0 * sm.scale * sinf(t * .pi)
                let bx = sm.hopStartX + (sm.x - sm.hopStartX) * t
                let by = startY + (endY - startY) * t + arcLift
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(bx, by),
                    halfSize: SIMD2<Float>(sm.torsoRadius, sm.torsoRadius),
                    rotation: sm.rollingAngle + t * 3.0,
                    shapeType: 0,
                    rollAngle: sm.rollingAngle + t * 3.0,
                    alpha: 1,
                    color: snowWhite
                ))

            case .rollingHead:
                let torsoY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 0.72
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.x, sm.groundY - sm.baseRadius),
                    halfSize: SIMD2<Float>(sm.baseRadius, sm.baseRadius),
                    shapeType: 0,
                    alpha: 1,
                    color: snowWhite
                ))
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.x, torsoY),
                    halfSize: SIMD2<Float>(sm.torsoRadius * bounceScaleX, sm.torsoRadius * bounceScaleY),
                    shapeType: 0,
                    alpha: 1,
                    color: snowWhite
                ))
                let minR = 3.2 * sm.scale
                let r = minR + (sm.headRadius - minR) * min(1, sm.ballProgress)
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.rollingBallX, sm.groundY - r),
                    halfSize: SIMD2<Float>(r, r),
                    rotation: sm.rollingAngle,
                    shapeType: 0,
                    rollAngle: sm.rollingAngle,
                    alpha: 1,
                    color: snowWhite
                ))

            case .hoppingHead:
                let torsoY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 0.72
                let headY = torsoY - sm.torsoRadius * 0.88 - sm.headRadius * 0.72
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.x, sm.groundY - sm.baseRadius),
                    halfSize: SIMD2<Float>(sm.baseRadius, sm.baseRadius),
                    shapeType: 0,
                    alpha: 1,
                    color: snowWhite
                ))
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(sm.x, torsoY),
                    halfSize: SIMD2<Float>(sm.torsoRadius, sm.torsoRadius),
                    shapeType: 0,
                    alpha: 1,
                    color: snowWhite
                ))
                let t = min(1, sm.phaseTime / 0.36)
                let startY = sm.groundY - sm.headRadius
                let arcLift = -38.0 * sm.scale * sinf(t * .pi)
                let bx = sm.hopStartX + (sm.x - sm.hopStartX) * t
                let by = startY + (headY - startY) * t + arcLift
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(bx, by),
                    halfSize: SIMD2<Float>(sm.headRadius, sm.headRadius),
                    rotation: sm.rollingAngle + t * 4.0,
                    shapeType: 0,
                    rollAngle: sm.rollingAngle + t * 4.0,
                    alpha: 1,
                    color: snowWhite
                ))

            case .dressing:
                let p = min(1.0, sm.phaseTime / 0.85)
                let elastic = easeOutBack(p)
                drawAssembledSnowman(
                    sm: sm,
                    time: time,
                    baseScale: 1,
                    torsoScale: 1,
                    headScale: 1,
                    propsScale: max(0.05, elastic),
                    propsAlpha: min(1.0, p * 1.4),
                    leftArmSwing: -0.3 * (1 - p),
                    rightArmSwing: 0.3 * (1 - p),
                    into: &shapes,
                    snowWhite: snowWhite,
                    carrotOrange: carrotOrange,
                    coalDark: coalDark,
                    twigBrown: twigBrown
                )

            case .standing:
                let wave = sm.hoverExcitement > 0.05
                    ? sinf(time * 10.5 + sm.swayPhase) * 0.65 * sm.hoverExcitement
                    : sinf(time * 2.1 + sm.swayPhase) * 0.12
                drawAssembledSnowman(
                    sm: sm,
                    time: time,
                    baseScale: 1,
                    torsoScale: 1,
                    headScale: 1,
                    propsScale: 1,
                    propsAlpha: 1,
                    leftArmSwing: -wave,
                    rightArmSwing: wave,
                    into: &shapes,
                    snowWhite: snowWhite,
                    carrotOrange: carrotOrange,
                    coalDark: coalDark,
                    twigBrown: twigBrown
                )

            case .throwing:
                let swing: Float = sm.phaseTime < 0.34
                    ? -1.1 * (sm.phaseTime / 0.34)
                    : -1.1 + 2.2 * min(1, (sm.phaseTime - 0.34) / 0.25)
                drawAssembledSnowman(
                    sm: sm,
                    time: time,
                    baseScale: 1,
                    torsoScale: 1,
                    headScale: 1,
                    propsScale: 1,
                    propsAlpha: 1,
                    leftArmSwing: sm.facingRight ? 0 : swing,
                    rightArmSwing: sm.facingRight ? swing : 0,
                    into: &shapes,
                    snowWhite: snowWhite,
                    carrotOrange: carrotOrange,
                    coalDark: coalDark,
                    twigBrown: twigBrown
                )

            case .toppled:
                let fade = max(0, 1.0 - max(0, sm.phaseTime - 0.9) / 0.85)
                for b in sm.toppledBalls {
                    shapes.append(SnowShapeInstance(
                        center: SIMD2<Float>(b.x, b.y),
                        halfSize: SIMD2<Float>(b.radius, b.radius),
                        rotation: b.rotation,
                        shapeType: 0,
                        rollAngle: b.rotation,
                        alpha: fade,
                        color: snowWhite
                    ))
                }
            }
        }

        // Flying snowballs
        for proj in projectiles {
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(proj.x, proj.y),
                halfSize: SIMD2<Float>(proj.radius, proj.radius),
                rotation: proj.age * 8.0,
                shapeType: 0,
                rollAngle: proj.age * 8.0,
                alpha: 1,
                color: snowWhite
            ))
        }
    }

    private func easeOutBack(_ x: Float) -> Float {
        let c1: Float = 1.70158
        let c3 = c1 + 1.0
        let t = x - 1.0
        return 1.0 + c3 * t * t * t + c1 * t * t
    }

    private func drawAssembledSnowman(
        sm: Snowman,
        time: Float,
        baseScale: Float,
        torsoScale: Float,
        headScale: Float,
        propsScale: Float,
        propsAlpha: Float,
        leftArmSwing: Float,
        rightArmSwing: Float,
        into shapes: inout [SnowShapeInstance],
        snowWhite: SIMD4<Float>,
        carrotOrange: SIMD4<Float>,
        coalDark: SIMD4<Float>,
        twigBrown: SIMD4<Float>
    ) {
        let s = sm.scale
        let hopBob = sm.hoverExcitement > 0.05
            ? abs(sinf(time * 7.5 + sm.swayPhase)) * 3.2 * sm.hoverExcitement * s
            : 0
        let sway = sinf(time * 1.6 + sm.swayPhase) * 1.4 * s + sm.lookOffset.x * 1.6 * s
        let dir: Float = sm.facingRight ? 1 : -1

        if baseScale > 0.02 {
            let r = sm.baseRadius * baseScale
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(sm.x, sm.groundY - r - hopBob * 0.25),
                halfSize: SIMD2<Float>(r, r),
                shapeType: 0,
                alpha: 1,
                color: snowWhite
            ))
        }

        let torsoY = sm.groundY - sm.baseRadius * 1.75 - sm.torsoRadius * 0.72 - hopBob * 0.65
        if torsoScale > 0.02 {
            let r = sm.torsoRadius * torsoScale
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(sm.x + sway * 0.45, torsoY),
                halfSize: SIMD2<Float>(r, r),
                shapeType: 0,
                alpha: 1,
                color: snowWhite
            ))
        }

        let headY = torsoY - sm.torsoRadius * 0.88 - sm.headRadius * 0.72 + sm.lookOffset.y * 0.9 * s - hopBob * 0.35
        if headScale > 0.02 {
            let r = sm.headRadius * headScale
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(sm.x + sway * 0.85, headY),
                halfSize: SIMD2<Float>(r, r),
                shapeType: 0,
                alpha: 1,
                color: snowWhite
            ))
        }

        guard propsAlpha > 0.02 else { return }

        // Twig arms
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(sm.x + sway * 0.45 - 12.5 * s, torsoY - 2 * s),
            halfSize: SIMD2<Float>(9.0 * s * propsScale, 1.4 * s),
            rotation: -0.45 + leftArmSwing,
            shapeType: 4,
            alpha: propsAlpha,
            color: twigBrown
        ))
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(sm.x + sway * 0.45 + 12.5 * s, torsoY - 2 * s),
            halfSize: SIMD2<Float>(9.0 * s * propsScale, 1.4 * s),
            rotation: 0.45 + rightArmSwing,
            shapeType: 4,
            alpha: propsAlpha,
            color: twigBrown
        ))

        // Cozy scarf around neck + hanging tail
        let neckY = torsoY - sm.torsoRadius * 0.78
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(sm.x + sway * 0.65, neckY),
            halfSize: SIMD2<Float>(8.6 * s * propsScale, 2.5 * s),
            rotation: 0,
            shapeType: 3,
            alpha: propsAlpha,
            color: sm.scarfColor
        ))
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(sm.x + sway * 0.65 - dir * 4.2 * s, neckY + 5.2 * s),
            halfSize: SIMD2<Float>(2.4 * s, 5.0 * s * propsScale),
            rotation: -dir * 0.15,
            shapeType: 3,
            alpha: propsAlpha,
            color: sm.scarfColor
        ))

        // Coal buttons on torso
        for offset in [-2.8 * s, 2.8 * s] {
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(sm.x + sway * 0.45 + dir * 2.2 * s, torsoY + offset),
                halfSize: SIMD2<Float>(1.3 * s * propsScale, 1.3 * s * propsScale),
                shapeType: 2,
                alpha: propsAlpha,
                color: coalDark
            ))
        }

        // Coal eyes following cursor lookOffset
        let headX = sm.x + sway * 0.85
        let lookEyeX = sm.lookOffset.x * 1.1 * s
        let lookEyeY = sm.lookOffset.y * 1.1 * s
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(headX + dir * 1.4 * s + lookEyeX, headY - 2.0 * s + lookEyeY),
            halfSize: SIMD2<Float>(1.15 * s * propsScale, 1.15 * s * propsScale),
            shapeType: 2,
            alpha: propsAlpha,
            color: coalDark
        ))
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(headX + dir * 4.3 * s + lookEyeX, headY - 2.0 * s + lookEyeY),
            halfSize: SIMD2<Float>(1.15 * s * propsScale, 1.15 * s * propsScale),
            shapeType: 2,
            alpha: propsAlpha,
            color: coalDark
        ))

        // Carrot nose cone pointing toward cursor / facing direction
        let noseAngle = (dir > 0 ? 0 : Float.pi) + sm.lookOffset.y * 0.22 * dir
        shapes.append(SnowShapeInstance(
            center: SIMD2<Float>(headX + dir * 6.5 * s + lookEyeX * 0.7, headY + 0.5 * s + lookEyeY * 0.7),
            halfSize: SIMD2<Float>(4.5 * s * propsScale, 1.8 * s * propsScale),
            rotation: noseAngle,
            shapeType: 1,
            alpha: propsAlpha,
            color: carrotOrange
        ))
    }
}
