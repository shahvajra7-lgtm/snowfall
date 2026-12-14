import Foundation

public enum SnowPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case lightFlurry = "Light Flurry"
    case cozyWinter = "Cozy Winter"
    case blizzard = "Blizzard"
    case custom = "Custom"

    public var id: String { rawValue }
}

public struct SnowfallConfig: Codable, Equatable, Sendable {
    public var isRunning: Bool
    public var preset: SnowPreset

    /// Normalized density 0.1 ... 1.0 (maps to target particle count & spawn rate)
    public var intensity: Float
    /// Base flake scale 0.5 ... 2.0
    public var flakeSize: Float
    /// Fall speed multiplier 0.4 ... 2.2
    public var fallSpeed: Float
    /// Horizontal wind strength -1.0 (left) ... +1.0 (right)
    public var windStrength: Float
    /// Enable organic sinusoidal wind gusts
    public var windGustsEnabled: Bool
    /// Maximum drift height in points (8 ... 30)
    public var maxAccumulationHeight: Float
    /// Accumulation speed multiplier (0.2 ... 2.0)
    public var accumulationRate: Float

    /// Interactive features
    public var accumulateOnWindows: Bool
    public var accumulateOnDock: Bool
    public var accumulateOnMenuBar: Bool
    public var iciclesEnabled: Bool
    public var snowmenEnabled: Bool
    public var cursorInteractionEnabled: Bool

    /// System & power settings
    public var multiMonitorEnabled: Bool
    public var pauseOnFullscreen: Bool
    public var batterySaverEnabled: Bool

    public init(
        isRunning: Bool = true,
        preset: SnowPreset = .cozyWinter,
        intensity: Float = 0.55,
        flakeSize: Float = 1.0,
        fallSpeed: Float = 1.0,
        windStrength: Float = 0.12,
        windGustsEnabled: Bool = true,
        maxAccumulationHeight: Float = 18.0,
        accumulationRate: Float = 1.0,
        accumulateOnWindows: Bool = true,
        accumulateOnDock: Bool = true,
        accumulateOnMenuBar: Bool = true,
        iciclesEnabled: Bool = true,
        snowmenEnabled: Bool = true,
        cursorInteractionEnabled: Bool = true,
        multiMonitorEnabled: Bool = true,
        pauseOnFullscreen: Bool = true,
        batterySaverEnabled: Bool = false
    ) {
        self.isRunning = isRunning
        self.preset = preset
        self.intensity = intensity
        self.flakeSize = flakeSize
        self.fallSpeed = fallSpeed
        self.windStrength = windStrength
        self.windGustsEnabled = windGustsEnabled
        self.maxAccumulationHeight = maxAccumulationHeight
        self.accumulationRate = accumulationRate
        self.accumulateOnWindows = accumulateOnWindows
        self.accumulateOnDock = accumulateOnDock
        self.accumulateOnMenuBar = accumulateOnMenuBar
        self.iciclesEnabled = iciclesEnabled
        self.snowmenEnabled = snowmenEnabled
        self.cursorInteractionEnabled = cursorInteractionEnabled
        self.multiMonitorEnabled = multiMonitorEnabled
        self.pauseOnFullscreen = pauseOnFullscreen
        self.batterySaverEnabled = batterySaverEnabled
    }

    public mutating func applyPreset(_ newPreset: SnowPreset) {
        preset = newPreset
        switch newPreset {
        case .lightFlurry:
            intensity = 0.25
            flakeSize = 0.85
            fallSpeed = 0.78
            windStrength = 0.06
            windGustsEnabled = true
            maxAccumulationHeight = 12.0
            accumulationRate = 0.75
        case .cozyWinter:
            intensity = 0.55
            flakeSize = 1.0
            fallSpeed = 1.0
            windStrength = 0.12
            windGustsEnabled = true
            maxAccumulationHeight = 18.0
            accumulationRate = 1.0
        case .blizzard:
            intensity = 1.0
            flakeSize = 1.2
            fallSpeed = 1.55
            windStrength = 0.65
            windGustsEnabled = true
            maxAccumulationHeight = 26.0
            accumulationRate = 1.65
        case .custom:
            break
        }
    }

    /// Target ambient falling flake count scaled by screen area (1920x1080 baseline).
    public func targetFlakeCount(screenArea: Float, effectivePowerScale: Float = 1.0) -> Int {
        let areaFactor = max(0.5, min(2.2, screenArea / (1728.0 * 1117.0)))
        let baseMin: Float = 220
        let baseMax: Float = 2800
        let count = (baseMin + (baseMax - baseMin) * powf(max(0.05, min(1.0, intensity)), 1.25))
            * areaFactor
            * effectivePowerScale
        return max(80, Int(count.rounded()))
    }
}

public enum SnowfallConfigStore {
    private static let defaultsKey = "com.snowfallmac.config.v1"

    public static func load() -> SnowfallConfig {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(SnowfallConfig.self, from: data) else {
            return SnowfallConfig()
        }
        return decoded
    }

    public static func save(_ config: SnowfallConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}
