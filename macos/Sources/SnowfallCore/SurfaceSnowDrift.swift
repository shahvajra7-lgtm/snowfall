import Foundation

/// 32-byte Metal-compatible vertex for volumetric 3D-shaded snow drifts.
public struct DriftVertex: Sendable {
    public var position: SIMD2<Float>
    public var normal: SIMD2<Float>
    public var heightNorm: Float
    public var worldX: Float
    public var alpha: Float
    public var pad: Float

    public init(
        position: SIMD2<Float>,
        normal: SIMD2<Float>,
        heightNorm: Float,
        worldX: Float,
        alpha: Float
    ) {
        self.position = position
        self.normal = normal
        self.heightNorm = heightNorm
        self.worldX = worldX
        self.alpha = alpha
        self.pad = 0
    }
}

public struct SnowShedBurst: Sendable {
    public var x: Float
    public var y: Float
    public var vx: Float
    public var vy: Float
    public var amount: Float
}

public final class SurfaceDrift {
    public let id: SurfaceID
    public private(set) var x: Float
    public private(set) var y: Float
    public private(set) var width: Float
    public let binWidth: Float
    public private(set) var heights: [Float]
    public var visibleSpans: [Span1D]
    public var catchProbability: Float

    public private(set) var prevX: Float
    public private(set) var prevY: Float
    public private(set) var vx: Float = 0
    public private(set) var vy: Float = 0
    public private(set) var idleSeconds: Float = 0
    public private(set) var lastShakeIntensity: Float = 0

    private var rng = FastRNG(seed: 0xD41F_7500_1234_5678)

    public init(
        id: SurfaceID,
        x: Float,
        y: Float,
        width: Float,
        binWidth: Float = 4.0,
        catchProbability: Float = 1.0,
        visibleSpans: [Span1D]? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.width = max(4, width)
        self.binWidth = binWidth
        self.catchProbability = catchProbability
        let count = max(2, Int(ceil(self.width / binWidth)) + 1)
        self.heights = Array(repeating: 0, count: count)
        self.visibleSpans = visibleSpans ?? [Span1D(start: x, end: x + self.width)]
        self.prevX = x
        self.prevY = y
    }

    public var totalSnowVolume: Float {
        heights.reduce(0, +)
    }

    public var maxCurrentHeight: Float {
        heights.max() ?? 0
    }

    public func isPointInsideVisibleSpan(_ px: Float) -> Bool {
        for span in visibleSpans where span.contains(px) {
            return true
        }
        return false
    }

    /// Deposits snow at world X if it falls within an unoccluded span. Returns true if caught.
    @discardableResult
    public func deposit(atWorldX worldX: Float, amount: Float, maxHeight: Float) -> Bool {
        guard worldX >= x && worldX <= x + width else { return false }
        guard isPointInsideVisibleSpan(worldX) else { return false }

        if catchProbability < 0.999 && rng.nextFloat() > catchProbability {
            return false
        }

        let localX = worldX - x
        let centerBin = Int((localX / binWidth).rounded())
        let weights: [(Int, Float)] = [(-1, 0.25), (0, 0.50), (1, 0.25)]
        var deposited = false
        for (offset, w) in weights {
            let b = centerBin + offset
            guard b >= 0 && b < heights.count else { continue }
            let binWorldX = x + Float(b) * binWidth
            guard isPointInsideVisibleSpan(binWorldX) else { continue }
            // Taper max height gently near surface edges for pillowy ends
            let edgeDist = min(Float(b), Float(heights.count - 1 - b))
            let edgeCap = min(1.0, (edgeDist + 1.0) / 3.0)
            let cap = maxHeight * edgeCap
            if heights[b] < cap {
                heights[b] = min(cap, heights[b] + amount * w)
                deposited = true
            }
        }
        return deposited
    }

    /// Updates window geometry, computes velocity/shake, sloshes snow, and returns burst clumps shed from the surface.
    public func updateGeometry(newX: Float, newY: Float, newWidth: Float, dt: Float, visibleSpans: [Span1D]) -> [SnowShedBurst] {
        self.visibleSpans = visibleSpans
        let clampedDt = max(0.004, min(dt, 0.05))
        let dx = newX - x
        let dy = newY - y
        let movedDist = hypotf(dx, dy)

        let newVX = dx / clampedDt
        let newVY = dy / clampedDt
        let dvx = newVX - vx
        let dvy = newVY - vy

        prevX = x
        prevY = y
        x = newX
        y = newY

        // Handle resize cleanly
        let clampedWidth = max(4, newWidth)
        if abs(clampedWidth - width) > 2.0 {
            let newCount = max(2, Int(ceil(clampedWidth / binWidth)) + 1)
            var resized = Array(repeating: Float(0), count: newCount)
            let copyCount = min(heights.count, newCount)
            for i in 0..<copyCount {
                resized[i] = heights[i]
            }
            var bursts: [SnowShedBurst] = []
            if newCount < heights.count {
                // Shed snow from trimmed right edge
                for i in newCount..<heights.count where heights[i] > 0.6 {
                    bursts.append(SnowShedBurst(
                        x: newX + Float(i) * binWidth,
                        y: newY - heights[i] * 0.5,
                        vx: newVX * 0.25 + rng.range(-18, 18),
                        vy: rng.range(10, 45),
                        amount: heights[i]
                    ))
                }
            }
            heights = resized
            width = clampedWidth
            idleSeconds = 0
            vx = newVX
            vy = newVY
            return bursts
        }

        if movedDist > 1.2 {
            idleSeconds = 0
        } else {
            idleSeconds += clampedDt
        }

        let speed = hypotf(newVX, newVY)
        let accel = hypotf(dvx, dvy) / clampedDt

        vx = newVX
        vy = newVY

        // Trigger snow sliding/shedding on fast movement, downward drag, or shaking (high accel/reversal)
        var shakeFactor: Float = 0
        if speed > 220 {
            shakeFactor += min(1.0, (speed - 220) / 700.0) * 0.55
        }
        if newVY > 140 {
            shakeFactor += min(1.0, (newVY - 140) / 450.0) * 0.75
        }
        if accel > 4200 && movedDist > 2.0 {
            shakeFactor += min(1.0, (accel - 4200) / 14000.0) * 0.85
        }
        shakeFactor = min(0.85, shakeFactor)
        lastShakeIntensity = shakeFactor

        guard shakeFactor > 0.04 else {
            return []
        }

        var bursts: [SnowShedBurst] = []
        // Slosh remaining snow slightly opposite to horizontal velocity
        if abs(newVX) > 120 && heights.count > 3 {
            let shiftDir = newVX > 0 ? -1 : 1
            let sloshRate = min(0.28, abs(newVX) / 1800.0)
            var next = heights
            for i in 0..<heights.count {
                let target = i + shiftDir
                if target >= 0 && target < heights.count {
                    let moved = heights[i] * sloshRate
                    next[i] -= moved
                    next[target] += moved
                }
            }
            heights = next
        }

        // Shed snow chunks proportional to shake intensity
        let shedRatio = min(0.65, shakeFactor * 0.35)
        for i in stride(from: 0, to: heights.count, by: 2) {
            let h = heights[i]
            guard h > 0.7 else { continue }
            let shed = h * shedRatio
            if shed > 0.25 {
                heights[i] = max(0, h - shed)
                if i + 1 < heights.count {
                    heights[i + 1] = max(0, heights[i + 1] * (1.0 - shedRatio * 0.7))
                }
                bursts.append(SnowShedBurst(
                    x: x + Float(i) * binWidth,
                    y: y - h * 0.45,
                    vx: newVX * 0.35 + rng.range(-35, 35),
                    vy: max(15, newVY * 0.35) + rng.range(5, 40),
                    amount: shed
                ))
            }
        }
        return bursts
    }

    public func relaxAndSmooth(maxHeight: Float) {
        guard heights.count >= 3 else { return }
        // Gentle angle-of-repose relaxation (snow slides from steep peaks to neighbors)
        let maxSlope: Float = 1.45
        let transferRate: Float = 0.28
        var next = heights
        for i in 0..<(heights.count - 1) {
            let diff = heights[i] - heights[i + 1]
            if abs(diff) > maxSlope {
                let excess = (abs(diff) - maxSlope) * transferRate
                if diff > 0 {
                    next[i] -= excess
                    next[i + 1] += excess
                } else {
                    next[i + 1] -= excess
                    next[i] += excess
                }
            }
        }
        // Keep edge bins rounded & clamp to maxHeight
        next[0] = min(next[0], maxHeight * 0.32)
        next[next.count - 1] = min(next[next.count - 1], maxHeight * 0.32)
        for i in 0..<next.count {
            if next[i] < 0.02 { next[i] = 0 }
            else if next[i] > maxHeight { next[i] = maxHeight }
        }
        heights = next
    }

    /// Scoops/scatters snow when the mouse cursor sweeps through the drift.
    public func scoopWithCursor(cursorX: Float, cursorY: Float, cursorVX: Float, cursorVY: Float, radius: Float = 26.0) -> [SnowShedBurst] {
        guard cursorX >= x - radius && cursorX <= x + width + radius else { return [] }
        let maxH = maxCurrentHeight
        guard maxH > 0.4 else { return [] }
        guard cursorY >= y - maxH - radius * 0.6 && cursorY <= y + radius * 0.45 else { return [] }

        let speed = hypotf(cursorVX, cursorVY)
        guard speed > 25 else { return [] }

        var bursts: [SnowShedBurst] = []
        let startBin = max(0, Int(((cursorX - radius - x) / binWidth).rounded(.down)))
        let endBin = min(heights.count - 1, Int(((cursorX + radius - x) / binWidth).rounded(.up)))
        guard startBin <= endBin else { return [] }

        for i in startBin...endBin {
            let bx = x + Float(i) * binWidth
            let dist = abs(bx - cursorX)
            if dist <= radius && heights[i] > 0.35 {
                let factor = (1.0 - dist / radius) * min(0.65, speed / 550.0)
                let scooped = heights[i] * factor
                if scooped > 0.2 {
                    heights[i] = max(0, heights[i] - scooped)
                    if i % 2 == 0 {
                        bursts.append(SnowShedBurst(
                            x: bx,
                            y: y - heights[i] * 0.7,
                            vx: cursorVX * 0.42 + rng.range(-40, 40),
                            vy: min(-20, cursorVY * 0.28 - rng.range(30, 95)),
                            amount: scooped
                        ))
                    }
                }
            }
        }
        return bursts
    }

    /// Drops all snow when a window disappears or closes.
    public func releaseAllSnow() -> [SnowShedBurst] {
        var bursts: [SnowShedBurst] = []
        for i in stride(from: 0, to: heights.count, by: 2) {
            let h = heights[i]
            guard h > 0.35 else { continue }
            bursts.append(SnowShedBurst(
                x: x + Float(i) * binWidth,
                y: y - h * 0.5,
                vx: vx * 0.2 + rng.range(-22, 22),
                vy: rng.range(12, 55),
                amount: h
            ))
        }
        for i in 0..<heights.count { heights[i] = 0 }
        return bursts
    }

    public func clear() {
        for i in 0..<heights.count { heights[i] = 0 }
    }

    public func resetIdleTimer() {
        idleSeconds = 0
    }

    /// Clears snow bins inside `[minWorldX, maxWorldX]` and returns total snow height cleared.
    @discardableResult
    public func clearRange(minWorldX: Float, maxWorldX: Float) -> Float {
        let lo = min(minWorldX, maxWorldX)
        let hi = max(minWorldX, maxWorldX)
        guard hi >= x && lo <= x + width, !heights.isEmpty else { return 0 }

        let startBin = max(0, Int(((lo - x) / binWidth).rounded(.down)))
        let endBin = min(heights.count - 1, Int(((hi - x) / binWidth).rounded(.up)))
        guard startBin <= endBin else { return 0 }

        var cleared: Float = 0
        for i in startBin...endBin {
            if heights[i] > 0 {
                cleared += heights[i]
                heights[i] = 0
            }
        }
        return cleared
    }

    /// Appends triangle-list vertices for Metal rendering, clipped cleanly to unoccluded spans.
    public func appendMeshVertices(into vertices: inout [DriftVertex], maxHeight: Float) {
        guard heights.count >= 2 else { return }
        let safeMax = max(4.0, maxHeight)

        for span in visibleSpans {
            let startBin = max(0, Int(((span.start - x) / binWidth).rounded(.down)))
            let endBin = min(heights.count - 1, Int(((span.end - x) / binWidth).rounded(.up)))
            guard endBin > startBin else { continue }

            // Check if this span actually has any visible snow before emitting triangles
            var hasSnow = false
            for i in startBin...endBin where heights[i] > 0.15 {
                hasSnow = true
                break
            }
            guard hasSnow else { continue }

            // Build smooth contiguous strip triangles across [startBin ... endBin]
            for i in startBin..<endBin {
                let h0 = effectiveSpanHeight(bin: i, span: span)
                let h1 = effectiveSpanHeight(bin: i + 1, span: span)
                if h0 < 0.08 && h1 < 0.08 { continue }

                let x0 = max(span.start, min(span.end, x + Float(i) * binWidth))
                let x1 = max(span.start, min(span.end, x + Float(i + 1) * binWidth))
                guard x1 > x0 else { continue }

                let n0 = surfaceNormal(at: i)
                let n1 = surfaceNormal(at: i + 1)
                let hn0 = min(1.0, h0 / safeMax)
                let hn1 = min(1.0, h1 / safeMax)
                let a0 = min(1.0, h0 / 1.4)
                let a1 = min(1.0, h1 / 1.4)

                // Extend base slightly below y (+1.5pt) for soft contact seam
                let base0 = DriftVertex(position: SIMD2<Float>(x0, y + 1.5), normal: SIMD2<Float>(0, 0.2), heightNorm: 0, worldX: x0, alpha: a0 * 0.95)
                let top0  = DriftVertex(position: SIMD2<Float>(x0, y - h0), normal: n0, heightNorm: hn0, worldX: x0, alpha: a0)
                let base1 = DriftVertex(position: SIMD2<Float>(x1, y + 1.5), normal: SIMD2<Float>(0, 0.2), heightNorm: 0, worldX: x1, alpha: a1 * 0.95)
                let top1  = DriftVertex(position: SIMD2<Float>(x1, y - h1), normal: n1, heightNorm: hn1, worldX: x1, alpha: a1)

                // Two triangles per quad
                vertices.append(base0)
                vertices.append(top0)
                vertices.append(top1)

                vertices.append(base0)
                vertices.append(top1)
                vertices.append(base1)
            }
        }
    }

    private func effectiveSpanHeight(bin: Int, span: Span1D) -> Float {
        let h = heights[bin]
        guard h > 0.01 else { return 0 }
        let bx = x + Float(bin) * binWidth
        let distEdge = min(bx - span.start, span.end - bx)
        if distEdge < 6.0 {
            let taper = max(0, distEdge / 6.0)
            return h * (0.35 + 0.65 * taper)
        }
        return h
    }

    private func surfaceNormal(at bin: Int) -> SIMD2<Float> {
        let prev = bin > 0 ? heights[bin - 1] : 0
        let next = bin + 1 < heights.count ? heights[bin + 1] : 0
        let slope = (next - prev) / (2.0 * binWidth)
        // Normal pointing upward (-Y) and perpendicular to top profile
        let nx = slope
        let ny: Float = -1.0
        let len = max(0.001, hypotf(nx, ny))
        return SIMD2<Float>(nx / len, ny / len)
    }
}
