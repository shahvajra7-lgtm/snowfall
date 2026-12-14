import Foundation

/// 24-byte Metal-compatible vertex for translucent tapered icicles.
public struct IcicleVertex: Sendable {
    public var position: SIMD2<Float>
    public var uv: SIMD2<Float>   // x: -1..1 across width, y: 0 (base)..1 (tip)
    public var seed: Float
    public var alpha: Float

    public init(position: SIMD2<Float>, uv: SIMD2<Float>, seed: Float, alpha: Float) {
        self.position = position
        self.uv = uv
        self.seed = seed
        self.alpha = alpha
    }
}

public struct Icicle: Sendable {
    public var offsetX: Float
    public var baseWidth: Float
    public var length: Float
    public var maxLength: Float
    public var growthRate: Float
    public var seed: Float

    public init(
        offsetX: Float,
        baseWidth: Float,
        length: Float,
        maxLength: Float,
        growthRate: Float,
        seed: Float
    ) {
        self.offsetX = offsetX
        self.baseWidth = baseWidth
        self.length = length
        self.maxLength = maxLength
        self.growthRate = growthRate
        self.seed = seed
    }
}

public final class WindowIcicleGroup {
    public let windowID: UInt32
    public var windowFrame: SimRect
    public var visibleBottomSpans: [Span1D]
    public var idleSeconds: Float = 0
    public private(set) var icicles: [Icicle] = []
    private var spawnAccumulator: Float = 0
    private var rng: FastRNG

    public init(windowID: UInt32, windowFrame: SimRect, visibleBottomSpans: [Span1D]) {
        self.windowID = windowID
        self.windowFrame = windowFrame
        self.visibleBottomSpans = visibleBottomSpans
        self.rng = FastRNG(seed: UInt64(windowID) &* 0x9E37_79B9_7F4A_7C15 ^ 0x1C1C_1E00)
    }

    public func step(
        dt: Float,
        idleSeconds: Float,
        hasSnowOrCold: Bool,
        nucleationDelay: Float = 3.2,
        maxIciclesPerWindow: Int = 22
    ) {
        guard idleSeconds >= nucleationDelay, hasSnowOrCold else { return }

        // Grow existing icicles smoothly
        for i in 0..<icicles.count {
            if icicles[i].length < icicles[i].maxLength {
                icicles[i].length = min(icicles[i].maxLength, icicles[i].length + icicles[i].growthRate * dt)
            }
        }

        // Nucleate new icicles gradually along visible bottom edge
        if icicles.count < maxIciclesPerWindow && !visibleBottomSpans.isEmpty {
            spawnAccumulator += dt
            if spawnAccumulator >= 0.65 {
                spawnAccumulator = 0
                let spanIndex = Int(rng.nextUInt64() % UInt64(visibleBottomSpans.count))
                let span = visibleBottomSpans[spanIndex]
                if span.length >= 24 {
                    let candidateWorldX = rng.range(span.start + 8, span.end - 8)
                    let offsetX = candidateWorldX - windowFrame.minX
                    let tooClose = icicles.contains { abs($0.offsetX - offsetX) < 16.0 }
                    if !tooClose {
                        let maxLen = rng.range(16.0, 44.0)
                        let width = rng.range(4.8, 9.2)
                        icicles.append(Icicle(
                            offsetX: offsetX,
                            baseWidth: width,
                            length: 1.5,
                            maxLength: maxLen,
                            growthRate: rng.range(2.6, 5.2),
                            seed: rng.range(0, 100)
                        ))
                    }
                }
            }
        }
    }

    public func snapAll(inheritVX: Float = 0, inheritVY: Float = 0) -> [SnowShedBurst] {
        guard !icicles.isEmpty else { return [] }
        var shards: [SnowShedBurst] = []
        for ic in icicles where ic.length > 3.0 {
            let wx = windowFrame.minX + ic.offsetX
            let wy = windowFrame.maxY + ic.length * 0.45
            let count = ic.length > 22 ? 3 : 2
            for k in 0..<count {
                shards.append(SnowShedBurst(
                    x: wx,
                    y: wy + Float(k) * 4.0,
                    vx: inheritVX * 0.3 + rng.range(-24, 24),
                    vy: max(20, inheritVY * 0.35) + rng.range(15, 65),
                    amount: max(2.2, ic.length * 0.14)
                ))
            }
        }
        icicles.removeAll(keepingCapacity: true)
        spawnAccumulator = 0
        return shards
    }

    /// Snaps icicles whose world X falls inside `[minWorldX, maxWorldX]` as a snowplow drives past.
    public func snapRange(minWorldX: Float, maxWorldX: Float, inheritVX: Float = 0) -> [SnowShedBurst] {
        guard !icicles.isEmpty else { return [] }
        let lo = min(minWorldX, maxWorldX)
        let hi = max(minWorldX, maxWorldX)
        var shards: [SnowShedBurst] = []
        var kept: [Icicle] = []
        kept.reserveCapacity(icicles.count)

        for ic in icicles {
            let wx = windowFrame.minX + ic.offsetX
            if wx >= lo && wx <= hi {
                if ic.length > 2.5 {
                    let count = ic.length > 22 ? 3 : 2
                    for k in 0..<count {
                        shards.append(SnowShedBurst(
                            x: wx,
                            y: windowFrame.maxY + ic.length * 0.45 + Float(k) * 4.0,
                            vx: inheritVX * 0.35 + rng.range(-28, 28),
                            vy: rng.range(18, 70),
                            amount: max(2.2, ic.length * 0.14)
                        ))
                    }
                }
            } else {
                kept.append(ic)
            }
        }

        icicles = kept
        spawnAccumulator = 0
        return shards
    }

    public func appendVertices(into vertices: inout [IcicleVertex]) {
        let baseY = windowFrame.maxY - 1.0
        for ic in icicles where ic.length > 1.2 {
            let cx = windowFrame.minX + ic.offsetX
            guard isVisible(at: cx) else { continue }
            let halfW = ic.baseWidth * 0.5
            let tipY = baseY + ic.length
            let midY = baseY + ic.length * 0.45
            let midHalfW = halfW * 0.52
            let alpha = min(0.95, ic.length / 6.0)

            // Upper trapezoid (2 triangles) + lower tapered cone (1 triangle) for organic curve
            let bL = IcicleVertex(position: SIMD2<Float>(cx - halfW, baseY), uv: SIMD2<Float>(-1, 0), seed: ic.seed, alpha: alpha)
            let bR = IcicleVertex(position: SIMD2<Float>(cx + halfW, baseY), uv: SIMD2<Float>(1, 0), seed: ic.seed, alpha: alpha)
            let mL = IcicleVertex(position: SIMD2<Float>(cx - midHalfW, midY), uv: SIMD2<Float>(-0.85, 0.45), seed: ic.seed, alpha: alpha)
            let mR = IcicleVertex(position: SIMD2<Float>(cx + midHalfW, midY), uv: SIMD2<Float>(0.85, 0.45), seed: ic.seed, alpha: alpha)
            let tip = IcicleVertex(position: SIMD2<Float>(cx, tipY), uv: SIMD2<Float>(0, 1), seed: ic.seed, alpha: alpha)

            vertices.append(bL); vertices.append(bR); vertices.append(mR)
            vertices.append(bL); vertices.append(mR); vertices.append(mL)
            vertices.append(mL); vertices.append(mR); vertices.append(tip)
        }
    }

    private func isVisible(at worldX: Float) -> Bool {
        for span in visibleBottomSpans where span.contains(worldX) {
            return true
        }
        return false
    }
}
