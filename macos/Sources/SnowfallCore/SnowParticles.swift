import Foundation

public enum SnowflakeKind: UInt8, Sendable {
    case softBokeh = 0
    case crystal = 1
    case clump = 2
    case iceShard = 3
}

public struct SnowParticle: Sendable {
    public var x: Float
    public var y: Float
    public var prevY: Float
    public var vx: Float
    public var vy: Float
    public var size: Float
    public var depth: Float
    public var rotation: Float
    public var angularVelocity: Float
    public var flutterPhase: Float
    public var flutterFreq: Float
    public var alpha: Float
    public var kind: SnowflakeKind
    public var isAmbient: Bool
    public var canAccumulate: Bool
    public var age: Float
    public var maxLife: Float

    public init(
        x: Float,
        y: Float,
        vx: Float,
        vy: Float,
        size: Float,
        depth: Float,
        rotation: Float,
        angularVelocity: Float,
        flutterPhase: Float,
        flutterFreq: Float,
        alpha: Float,
        kind: SnowflakeKind,
        isAmbient: Bool,
        canAccumulate: Bool,
        age: Float = 0,
        maxLife: Float = 999
    ) {
        self.x = x
        self.y = y
        self.prevY = y
        self.vx = vx
        self.vy = vy
        self.size = size
        self.depth = depth
        self.rotation = rotation
        self.angularVelocity = angularVelocity
        self.flutterPhase = flutterPhase
        self.flutterFreq = flutterFreq
        self.alpha = alpha
        self.kind = kind
        self.isAmbient = isAmbient
        self.canAccumulate = canAccumulate
        self.age = age
        self.maxLife = maxLife
    }
}

/// Deterministic fast PRNG (xorshift64*) for smooth zero-lock particle simulation.
public struct FastRNG: Sendable {
    private var state: UInt64

    public init(seed: UInt64 = 0x5EED_F00D_CAFE_BEEF) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 0x2545_F491_4F6C_DD1D
    }

    public mutating func nextFloat() -> Float {
        let v = nextUInt64() >> 40
        return Float(v) / Float(1 << 24)
    }

    public mutating func range(_ low: Float, _ high: Float) -> Float {
        low + (high - low) * nextFloat()
    }
}

public final class ParticleSystem {
    public private(set) var particles: [SnowParticle] = []
    private var rng = FastRNG(seed: 0x2026_1225_A1B2_C3D4)
    private let maxBurstParticles = 1800

    public init() {
        particles.reserveCapacity(3200)
    }

    public var ambientCount: Int {
        particles.reduce(0) { $0 + ($1.isAmbient ? 1 : 0) }
    }

    public func clear() {
        particles.removeAll(keepingCapacity: true)
    }

    public func clearAmbient() {
        particles.removeAll { $0.isAmbient }
    }

    public func prewarm(screenSize: SimPoint, config: SnowfallConfig, powerScale: Float = 1.0) {
        let target = config.targetFlakeCount(screenArea: screenSize.x * screenSize.y, effectivePowerScale: powerScale)
        particles.removeAll(keepingCapacity: true)
        for _ in 0..<target {
            let y = rng.range(-12, screenSize.y)
            particles.append(makeAmbientFlake(screenWidth: screenSize.x, y: y, config: config))
        }
    }

    public func maintainAmbientPopulation(screenSize: SimPoint, config: SnowfallConfig, dt: Float, powerScale: Float = 1.0) {
        let target = config.targetFlakeCount(screenArea: screenSize.x * screenSize.y, effectivePowerScale: powerScale)
        let currentAmbient = ambientCount
        if currentAmbient < target {
            // Spawn smoothly at top (and slightly along windward edge if strong wind)
            let deficit = target - currentAmbient
            let maxPerFrame = max(2, Int(Float(target) * dt * 1.4))
            let toSpawn = min(deficit, maxPerFrame)
            for _ in 0..<toSpawn {
                let spawnY = rng.range(-18, -2)
                particles.append(makeAmbientFlake(screenWidth: screenSize.x, y: spawnY, config: config))
            }
        } else if currentAmbient > target + 40 {
            // Gently trim excess ambient flakes
            var removed = 0
            let limit = min(30, currentAmbient - target)
            particles.removeAll { p in
                if p.isAmbient && removed < limit && p.y < 10 {
                    removed += 1
                    return true
                }
                return false
            }
        }
    }

    public func makeAmbientFlake(screenWidth: Float, y: Float, config: SnowfallConfig) -> SnowParticle {
        let depth = rng.range(0.22, 1.0)
        let isCrystal = depth > 0.62 && rng.nextFloat() < 0.28
        let baseRadius: Float = isCrystal ? rng.range(2.6, 5.2) : rng.range(1.4, 3.6)
        let size = baseRadius * (0.45 + 0.72 * depth) * config.flakeSize
        let fallVel = (26.0 + 48.0 * depth) * config.fallSpeed * rng.range(0.85, 1.15)
        let alpha = (0.32 + 0.63 * depth) * rng.range(0.85, 1.0)
        return SnowParticle(
            x: rng.range(-20, screenWidth + 20),
            y: y,
            vx: rng.range(-8, 8),
            vy: fallVel,
            size: size,
            depth: depth,
            rotation: rng.range(0, .pi * 2),
            angularVelocity: rng.range(-1.4, 1.4),
            flutterPhase: rng.range(0, .pi * 2),
            flutterFreq: rng.range(1.1, 2.8),
            alpha: alpha,
            kind: isCrystal ? .crystal : .softBokeh,
            isAmbient: true,
            canAccumulate: depth > 0.34
        )
    }

    public func spawnSnowBurst(
        x: Float,
        y: Float,
        vx: Float,
        vy: Float,
        count: Int,
        spreadX: Float = 26,
        spreadY: Float = 18,
        sizeRange: ClosedRange<Float> = 2.0...4.8,
        kind: SnowflakeKind = .clump,
        canAccumulate: Bool = false
    ) {
        let currentBurst = particles.count - ambientCount
        let available = max(0, maxBurstParticles - currentBurst)
        let actualCount = min(count, available)
        guard actualCount > 0 else { return }

        for _ in 0..<actualCount {
            let pvx = vx + rng.range(-spreadX, spreadX)
            let pvy = vy + rng.range(-spreadY, spreadY * 0.5)
            let size = rng.range(sizeRange.lowerBound, sizeRange.upperBound)
            let life = kind == .iceShard ? rng.range(1.2, 2.4) : rng.range(1.8, 4.2)
            particles.append(
                SnowParticle(
                    x: x + rng.range(-4, 4),
                    y: y + rng.range(-3, 2),
                    vx: pvx,
                    vy: pvy,
                    size: size,
                    depth: rng.range(0.65, 1.0),
                    rotation: rng.range(0, .pi * 2),
                    angularVelocity: rng.range(-5.0, 5.0),
                    flutterPhase: rng.range(0, .pi * 2),
                    flutterFreq: rng.range(2.0, 4.0),
                    alpha: kind == .iceShard ? 0.92 : rng.range(0.75, 0.98),
                    kind: kind,
                    isAmbient: false,
                    canAccumulate: canAccumulate,
                    age: 0,
                    maxLife: life
                )
            )
        }
    }

    public func step(
        dt: Float,
        time: Float,
        screenSize: SimPoint,
        config: SnowfallConfig,
        cursorPos: SimPoint?,
        cursorVel: SimPoint
    ) {
        let clampedDt = min(dt, 0.05)
        let gust: Float = config.windGustsEnabled
            ? (sinf(time * 0.42) * 0.45 + sinf(time * 1.13 + 1.7) * 0.22) * 38.0
            : 0.0
        let baseWind = config.windStrength * 125.0 + gust

        let cursorSpeed = hypotf(cursorVel.x, cursorVel.y)
        let cursorRadius: Float = 54.0

        var idx = 0
        while idx < particles.count {
            var p = particles[idx]
            p.prevY = p.y
            p.age += clampedDt

            if p.isAmbient {
                let flutter = sinf(time * p.flutterFreq + p.flutterPhase) * (16.0 + 18.0 * (1.0 - p.depth))
                let targetVX = baseWind * (0.45 + 0.65 * p.depth) + flutter
                let targetVY = (28.0 + 48.0 * p.depth) * config.fallSpeed

                // Gently steer toward terminal velocity
                p.vx += (targetVX - p.vx) * min(1.0, clampedDt * 2.8)
                p.vy += (targetVY - p.vy) * min(1.0, clampedDt * 2.4)
            } else {
                // Burst clumps & ice shards experience gravity + air drag
                let gravity: Float = p.kind == .iceShard ? 390.0 : 210.0
                p.vy += gravity * clampedDt
                p.vx += (baseWind * 0.35 - p.vx) * min(1.0, clampedDt * 1.1)
                p.vy = min(p.vy, p.kind == .iceShard ? 540.0 : 310.0)
            }

            // Cursor push / swirl interaction
            if config.cursorInteractionEnabled, let c = cursorPos {
                let dx = p.x - c.x
                let dy = p.y - c.y
                let distSq = dx * dx + dy * dy
                if distSq < cursorRadius * cursorRadius && distSq > 0.01 {
                    let dist = sqrtf(distSq)
                    let falloff = (1.0 - dist / cursorRadius)
                    let nx = dx / dist
                    let ny = dy / dist
                    let impulse = (95.0 + min(cursorSpeed * 0.38, 260.0)) * falloff * clampedDt * 4.5
                    p.vx += nx * impulse + cursorVel.x * 0.14 * falloff
                    p.vy += ny * impulse + cursorVel.y * 0.09 * falloff - 18.0 * falloff
                }
            }

            p.x += p.vx * clampedDt
            p.y += p.vy * clampedDt
            p.rotation += p.angularVelocity * clampedDt

            // Horizontal wrap for ambient flakes so strong wind never leaves an empty edge
            if p.isAmbient {
                if p.x < -30 {
                    p.x = screenSize.x + 25
                } else if p.x > screenSize.x + 30 {
                    p.x = -25
                }
            }

            // Remove or recycle offscreen / expired particles
            let expired = !p.isAmbient && (p.age >= p.maxLife || p.y > screenSize.y + 30)
            if expired {
                particles.swapAt(idx, particles.count - 1)
                particles.removeLast()
                continue
            }

            if p.isAmbient && p.y > screenSize.y + 18 {
                // Respawn cleanly at top
                p = makeAmbientFlake(screenWidth: screenSize.x, y: rng.range(-18, -2), config: config)
            }

            if !p.isAmbient && p.age > p.maxLife * 0.72 {
                let fade = 1.0 - (p.age - p.maxLife * 0.72) / (p.maxLife * 0.28)
                p.alpha = max(0, p.alpha * max(0.85, fade))
            }

            particles[idx] = p
            idx += 1
        }
    }

    public func removeParticle(at index: Int) {
        guard index >= 0 && index < particles.count else { return }
        if particles[index].isAmbient {
            // Immediately recycle ambient flake at top so steady-state density never dips
            let width = max(400, particles[index].x + 200) // fallback, replaced by recycle method below
            _ = width
        }
        particles.swapAt(index, particles.count - 1)
        particles.removeLast()
    }

    public func recycleOrRemove(at index: Int, screenWidth: Float, config: SnowfallConfig) {
        guard index >= 0 && index < particles.count else { return }
        if particles[index].isAmbient {
            particles[index] = makeAmbientFlake(screenWidth: screenWidth, y: rng.range(-18, -2), config: config)
        } else {
            particles.swapAt(index, particles.count - 1)
            particles.removeLast()
        }
    }
}
