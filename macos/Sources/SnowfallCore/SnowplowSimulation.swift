import Foundation

public final class Snowplow {
    public let id: UUID
    public let surfaceID: SurfaceID
    public var x: Float
    public var y: Float
    public let startX: Float
    public let endX: Float
    public let direction: Float   // +1 left-to-right, -1 right-to-left
    public let speed: Float
    public let scale: Float
    public var wheelAngle: Float = 0
    public var plowWave: Float = 0
    public var age: Float = 0

    public init(
        id: UUID = UUID(),
        surfaceID: SurfaceID,
        startX: Float,
        endX: Float,
        y: Float,
        speed: Float,
        scale: Float
    ) {
        self.id = id
        self.surfaceID = surfaceID
        self.startX = startX
        self.endX = endX
        self.x = startX
        self.y = y
        self.direction = endX >= startX ? 1.0 : -1.0
        self.speed = abs(speed)
        self.scale = scale
    }

    public var bladeX: Float {
        x + direction * 27.0 * scale
    }

    public var isFinished: Bool {
        direction > 0 ? (x >= endX) : (x <= endX)
    }
}

public struct SnowplowClearOutput: Sendable {
    public var bursts: [SnowShedBurst]
    public var icicleShards: [SnowShedBurst]
    public var activeCount: Int
}

public final class SnowplowSystem {
    public private(set) var plows: [Snowplow] = []
    private var rng = FastRNG(seed: 0x5A0F_910B_CAFE_4321)

    public init() {}

    public var isPlowing: Bool { !plows.isEmpty }

    public func clear() {
        plows.removeAll(keepingCapacity: true)
    }

    /// Launches snowplows across all surfaces that have snow/icicles/snowmen,
    /// plus a hero plow across the Dock / screen bottom so the animation always plays.
    public func launchClearSweep(
        screenSize: SimPoint,
        layout: DisplayLayout,
        windowDrifts: [UInt32: SurfaceDrift],
        icicleGroups: [UInt32: WindowIcicleGroup],
        dockDrift: SurfaceDrift?,
        bottomDrift: SurfaceDrift?,
        menuBarDrift: SurfaceDrift?
    ) {
        plows.removeAll(keepingCapacity: true)
        let pad: Float = 58.0

        // 1. Dock snowplow (tracks tightly along the Dock shelf if Dock is visible)
        if let dock = layout.dockRect, dock.width >= 60 {
            let dockPad: Float = 32.0
            let dockLeft = dock.minX - dockPad
            let dockRight = dock.maxX + dockPad
            let dockSpeed = max(145, min(215, (dockRight - dockLeft) / 4.2))
            plows.append(Snowplow(
                surfaceID: .dock,
                startX: dockLeft,
                endX: dockRight,
                y: dock.minY,
                speed: dockSpeed,
                scale: 0.92
            ))
        }

        // 2. Hero full-width ground snowplow along the bottom edge of the screen
        if layout.dockRect == nil || (bottomDrift?.totalSnowVolume ?? 0) > 0.35 {
            let startX = -pad
            let endX = screenSize.x + pad
            let speed = max(175, min(245, (endX - startX) / 6.2))
            plows.append(Snowplow(
                surfaceID: .screenBottom,
                startX: startX,
                endX: endX,
                y: screenSize.y - 1.0,
                speed: speed,
                scale: 1.0
            ))
        } else {
            bottomDrift?.clear()
        }

        // 3. Mini snowplow on every visible window with accumulated snow or hanging icicles
        var winIndex = 0
        for (winID, drift) in windowDrifts {
            let hasVisibleEdge = !drift.visibleSpans.isEmpty
            let hasIcicles = !(icicleGroups[winID]?.icicles.isEmpty ?? true)
            guard drift.totalSnowVolume > 0.35 || hasIcicles else { continue }
            if !hasVisibleEdge {
                drift.clear()
                _ = icicleGroups[winID]?.snapAll()
                continue
            }
            let leftToRight = (winIndex % 2 == 0)
            winIndex += 1

            let winPad: Float = 28.0
            let startX = leftToRight ? (drift.x - winPad) : (drift.x + drift.width + winPad)
            let endX = leftToRight ? (drift.x + drift.width + winPad) : (drift.x - winPad)
            let speed = max(120, min(195, (drift.width + winPad * 2) / 3.2))

            plows.append(Snowplow(
                surfaceID: .window(winID),
                startX: startX,
                endX: endX,
                y: drift.y,
                speed: speed,
                scale: 0.72
            ))
        }

        // Handle any window that has icicles even if window accumulation was off
        for (winID, group) in icicleGroups where !group.icicles.isEmpty && windowDrifts[winID] == nil {
            let winPad: Float = 28.0
            let startX = group.windowFrame.minX - winPad
            let endX = group.windowFrame.maxX + winPad
            let speed = max(120, min(195, (group.windowFrame.width + winPad * 2) / 3.2))
            plows.append(Snowplow(
                surfaceID: .window(winID),
                startX: startX,
                endX: endX,
                y: group.windowFrame.minY,
                speed: speed,
                scale: 0.72
            ))
        }

        // 4. Optional subtle menu bar plow if menu bar has frost
        if let menu = menuBarDrift, menu.totalSnowVolume > 0.4 {
            let startX = screenSize.x + 36
            let endX: Float = -36
            plows.append(Snowplow(
                surfaceID: .menuBar,
                startX: startX,
                endX: endX,
                y: menu.y,
                speed: max(175, min(250, screenSize.x / 6.0)),
                scale: 0.62
            ))
        } else {
            menuBarDrift?.clear()
        }
    }

    public func step(
        dt: Float,
        layout: DisplayLayout,
        windowDrifts: [UInt32: SurfaceDrift],
        icicleGroups: [UInt32: WindowIcicleGroup],
        dockDrift: SurfaceDrift?,
        bottomDrift: SurfaceDrift?,
        menuBarDrift: SurfaceDrift?,
        snowmanSystem: SnowmanSystem
    ) -> SnowplowClearOutput {
        guard !plows.isEmpty else {
            return SnowplowClearOutput(bursts: [], icicleShards: [], activeCount: 0)
        }

        let clampedDt = min(dt, 0.05)
        var bursts: [SnowShedBurst] = []
        var icicleShards: [SnowShedBurst] = []

        var i = 0
        while i < plows.count {
            let plow = plows[i]
            plow.age += clampedDt

            // Track target surface Y if window/dock moves while being plowed
            switch plow.surfaceID {
            case .window(let wid):
                if let wd = windowDrifts[wid] {
                    plow.y = wd.y
                } else if let ig = icicleGroups[wid] {
                    plow.y = ig.windowFrame.minY
                } else {
                    // Window closed mid-plow; finish gracefully
                    plows.remove(at: i)
                    continue
                }
            case .dock:
                if let dock = layout.dockRect {
                    plow.y = dock.minY
                }
            case .screenBottom:
                plow.y = layout.screenSize.y - 1.0
            case .menuBar:
                if let menu = menuBarDrift {
                    plow.y = menu.y
                }
            }

            let prevBladeX = plow.bladeX
            plow.x += plow.direction * plow.speed * clampedDt
            plow.wheelAngle += (plow.speed * clampedDt) / max(1, 5.5 * plow.scale)
            let newBladeX = plow.bladeX

            let sweepMin = min(prevBladeX, newBladeX) - 8.0 * plow.scale
            let sweepMax = max(prevBladeX, newBladeX) + 8.0 * plow.scale

            var clearedAmount: Float = 0
            switch plow.surfaceID {
            case .window(let wid):
                if let wd = windowDrifts[wid] {
                    clearedAmount += wd.clearRange(minWorldX: sweepMin, maxWorldX: sweepMax)
                    wd.resetIdleTimer()
                }
                if let ig = icicleGroups[wid] {
                    ig.idleSeconds = 0
                    icicleShards.append(contentsOf: ig.snapRange(minWorldX: sweepMin, maxWorldX: sweepMax, inheritVX: plow.direction * plow.speed * 0.25))
                }
                let winSmBursts = snowmanSystem.toppleInsideRange(
                    minX: sweepMin - 10,
                    maxX: sweepMax + 10,
                    impulseDir: plow.direction,
                    matchingSurface: .window(wid)
                )
                bursts.append(contentsOf: winSmBursts)
            case .dock:
                if let dockD = dockDrift {
                    clearedAmount += dockD.clearRange(minWorldX: sweepMin, maxWorldX: sweepMax)
                }
                // Also clear any snowmen standing in front of the Dock plow
                let smBursts = snowmanSystem.toppleInsideRange(
                    minX: sweepMin - 12,
                    maxX: sweepMax + 12,
                    impulseDir: plow.direction,
                    matchingSurface: .dock
                )
                bursts.append(contentsOf: smBursts)
            case .screenBottom:
                if let botD = bottomDrift {
                    clearedAmount += botD.clearRange(minWorldX: sweepMin, maxWorldX: sweepMax)
                }
                let smBursts = snowmanSystem.toppleInsideRange(
                    minX: sweepMin - 12,
                    maxX: sweepMax + 12,
                    impulseDir: plow.direction,
                    matchingSurface: .screenBottom
                )
                bursts.append(contentsOf: smBursts)
            case .menuBar:
                if let menuD = menuBarDrift {
                    clearedAmount += menuD.clearRange(minWorldX: sweepMin, maxWorldX: sweepMax)
                }
            }

            if clearedAmount > 0.05 {
                plow.plowWave = min(1.0, plow.plowWave + min(0.85, clearedAmount * 0.16))
                let sprayCount = max(1, min(3, Int((clearedAmount * 0.45).rounded())))
                for _ in 0..<sprayCount {
                    bursts.append(SnowShedBurst(
                        x: newBladeX + plow.direction * 4.0 * plow.scale,
                        y: plow.y - rng.range(3, 14) * plow.scale,
                        vx: plow.direction * rng.range(55, 135) + rng.range(-18, 18),
                        vy: -rng.range(45, 115),
                        amount: min(5.5, 2.0 + clearedAmount * 0.14)
                    ))
                }
            } else {
                plow.plowWave = max(0, plow.plowWave - clampedDt * 1.45)
            }

            if plow.isFinished {
                plows.remove(at: i)
            } else {
                i += 1
            }
        }

        return SnowplowClearOutput(bursts: bursts, icicleShards: icicleShards, activeCount: plows.count)
    }

    public func appendShapeInstances(into shapes: inout [SnowShapeInstance], time: Float) {
        let truckYellow = SIMD4<Float>(0.97, 0.71, 0.08, 1.0)
        let truckAmber = SIMD4<Float>(0.95, 0.56, 0.05, 1.0)
        let bladeOrange = SIMD4<Float>(0.91, 0.34, 0.06, 1.0)
        let darkChassis = SIMD4<Float>(0.18, 0.21, 0.26, 1.0)
        let steelGray = SIMD4<Float>(0.54, 0.60, 0.68, 1.0)
        let glassBlue = SIMD4<Float>(0.58, 0.84, 0.98, 0.92)
        let tireBlack = SIMD4<Float>(0.12, 0.14, 0.17, 1.0)
        let hubSilver = SIMD4<Float>(0.78, 0.83, 0.89, 1.0)
        let snowWhite = SIMD4<Float>(0.97, 0.99, 1.0, 1.0)

        for plow in plows {
            let s = plow.scale
            let d = plow.direction
            let bounce = sinf(time * 32.0 + plow.age * 4.0) * 0.45 * s
            let groundY = plow.y
            let wheelR: Float = 5.6 * s
            let wheelY = groundY - wheelR
            let chassisY = wheelY - 3.5 * s + bounce

            // 1. Soft headlight cone ahead of cab (pointed tip at headlight, wide beam forward)
            let beamColor = SIMD4<Float>(1.0, 0.95, 0.72, 1.0)
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 34.0 * s, chassisY - 4.0 * s),
                halfSize: SIMD2<Float>(16.0 * s, 6.2 * s),
                rotation: d > 0 ? .pi : 0,
                shapeType: 1,
                alpha: 0.28,
                color: beamColor
            ))

            // 2. Dark steel undercarriage / frame rail
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x - d * 1.0 * s, chassisY),
                halfSize: SIMD2<Float>(21.0 * s, 2.8 * s),
                shapeType: 5,
                rollAngle: 0,
                alpha: 1,
                color: darkChassis
            ))

            // 3. Rear spreader / salt hopper bed
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x - d * 11.5 * s, chassisY - 7.5 * s),
                halfSize: SIMD2<Float>(11.2 * s, 5.6 * s),
                shapeType: 5,
                rollAngle: 0.15,
                alpha: 1,
                color: truckAmber
            ))
            // Snow dusting / salt cover mound inside rear hopper
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x - d * 11.5 * s, chassisY - 12.5 * s),
                halfSize: SIMD2<Float>(8.5 * s, 2.2 * s),
                shapeType: 3,
                alpha: 0.9,
                color: SIMD4<Float>(0.90, 0.95, 1.0, 1.0)
            ))

            // 4. Exhaust stack behind cab
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x - d * 0.8 * s, chassisY - 17.5 * s),
                halfSize: SIMD2<Float>(1.3 * s, 5.0 * s),
                shapeType: 5,
                rollAngle: 0.2,
                alpha: 1,
                color: steelGray
            ))

            // 5. Truck cab + nose hood
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 7.2 * s, chassisY - 9.8 * s),
                halfSize: SIMD2<Float>(8.8 * s, 7.8 * s),
                shapeType: 5,
                rollAngle: 0.1,
                alpha: 1,
                color: truckYellow
            ))
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 15.8 * s, chassisY - 6.0 * s),
                halfSize: SIMD2<Float>(5.2 * s, 4.4 * s),
                shapeType: 5,
                rollAngle: 0.1,
                alpha: 1,
                color: truckYellow
            ))

            // 6. Cab window glass
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 9.5 * s, chassisY - 11.8 * s),
                halfSize: SIMD2<Float>(4.8 * s, 3.3 * s),
                shapeType: 5,
                rollAngle: 1.0, // Glass reflection shader mode
                alpha: 1,
                color: glassBlue
            ))

            // 7. Flashing amber roof beacon + glow halo
            let flash = 0.5 + 0.5 * sinf(time * 18.0 + plow.age * 3.0)
            let beaconCenter = SIMD2<Float>(plow.x + d * 6.5 * s, chassisY - 19.2 * s)
            shapes.append(SnowShapeInstance(
                center: beaconCenter,
                halfSize: SIMD2<Float>(6.5 * s, 6.5 * s),
                shapeType: 0,
                alpha: 0.22 + 0.36 * flash,
                color: SIMD4<Float>(1.0, 0.82, 0.28, 1.0)
            ))
            shapes.append(SnowShapeInstance(
                center: beaconCenter,
                halfSize: SIMD2<Float>(2.4 * s, 2.4 * s),
                shapeType: 2,
                alpha: 1,
                color: SIMD4<Float>(1.0, 0.55 + 0.35 * flash, 0.08, 1.0)
            ))

            // 8. Front headlight bulb
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 20.6 * s, chassisY - 5.2 * s),
                halfSize: SIMD2<Float>(1.7 * s, 1.7 * s),
                shapeType: 2,
                alpha: 1,
                color: SIMD4<Float>(1.0, 0.96, 0.72, 1.0)
            ))

            // 9. Plow hydraulic push-arm + curved plow blade
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 21.5 * s, groundY - 6.0 * s),
                halfSize: SIMD2<Float>(5.5 * s, 1.8 * s),
                rotation: d * 0.15,
                shapeType: 3,
                alpha: 1,
                color: steelGray
            ))
            shapes.append(SnowShapeInstance(
                center: SIMD2<Float>(plow.x + d * 27.0 * s, groundY - 8.5 * s),
                halfSize: SIMD2<Float>(6.4 * s, 9.2 * s),
                shapeType: 6,
                rollAngle: d, // Facing direction for curved plow blade
                alpha: 1,
                color: bladeOrange
            ))

            // 10. Churning snow wave ahead of blade
            if plow.plowWave > 0.06 {
                let waveScale = 0.5 + 0.65 * plow.plowWave
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(plow.x + d * 32.5 * s, groundY - 4.2 * s * waveScale),
                    halfSize: SIMD2<Float>(5.2 * s * waveScale, 4.6 * s * waveScale),
                    rotation: plow.wheelAngle,
                    shapeType: 0,
                    rollAngle: plow.wheelAngle,
                    alpha: min(1.0, plow.plowWave * 1.3),
                    color: snowWhite
                ))
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(plow.x + d * 29.5 * s, groundY - 8.5 * s * waveScale),
                    halfSize: SIMD2<Float>(3.8 * s * waveScale, 3.6 * s * waveScale),
                    rotation: -plow.wheelAngle,
                    shapeType: 0,
                    rollAngle: -plow.wheelAngle,
                    alpha: min(0.95, plow.plowWave * 1.15),
                    color: snowWhite
                ))
            }

            // 11. Front & rear rotating wheels
            for wx in [plow.x - d * 12.8 * s, plow.x + d * 11.5 * s] {
                let wc = SIMD2<Float>(wx, wheelY)
                shapes.append(SnowShapeInstance(
                    center: wc,
                    halfSize: SIMD2<Float>(wheelR, wheelR),
                    shapeType: 2,
                    alpha: 1,
                    color: tireBlack
                ))
                shapes.append(SnowShapeInstance(
                    center: wc,
                    halfSize: SIMD2<Float>(wheelR * 0.52, wheelR * 0.52),
                    shapeType: 2,
                    alpha: 1,
                    color: hubSilver
                ))
                // Rotating hub bolt indicator to show tire spin
                let spokeX = wx + cosf(plow.wheelAngle) * wheelR * 0.28
                let spokeY = wheelY + sinf(plow.wheelAngle) * wheelR * 0.28
                shapes.append(SnowShapeInstance(
                    center: SIMD2<Float>(spokeX, spokeY),
                    halfSize: SIMD2<Float>(1.15 * s, 1.15 * s),
                    shapeType: 2,
                    alpha: 0.9,
                    color: darkChassis
                ))
            }
        }
    }
}
