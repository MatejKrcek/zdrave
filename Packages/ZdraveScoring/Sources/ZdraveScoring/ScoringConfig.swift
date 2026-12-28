import Foundation

/// Every tunable weight and constant. Loaded from `Resources/ScoringConfig.json`; never hardcoded in engines.
public struct ScoringConfig: Codable, Sendable, Equatable {
    public struct BaselineConfig: Codable, Sendable, Equatable {
        public var ewmaSpanDays: Double
        public var sdWindowDays: Int
        public var winsorizeZ: Double
        public var minSamples: Int
        public var minNightsForRecovery: Int
        public var fullPersonalisationDays: Int
        /// Floors so a very stable metric can't produce huge z-scores from tiny SDs.
        public var sdFloor: [String: Double]
    }

    public struct RecoveryConfig: Codable, Sendable, Equatable {
        public var weights: [String: Double]
        public var minAvailableWeight: Double
        public var logisticK: Double
        public var logisticB: Double
        public var bands: Bands
    }

    public struct Bands: Codable, Sendable, Equatable {
        public var high: Double
        public var medium: Double
    }

    public struct SleepNeedConfig: Codable, Sendable, Equatable {
        /// Minutes to fall asleep, added before the sleep itself when suggesting a bedtime.
        public var sleepLatencyMin: Double
        /// Sleep debt is the running balance over this many nights.
        public var debtWindowNights: Int
        /// Window for the free-weekend median and the efficiency / wake-time medians.
        public var historyDays: Int
        /// Default for the "most catch-up per night" setting.
        public var catchUpDefaultMin: Double
        /// Skin temperature above baseline that shows the "you may be getting ill" hint.
        public var sickTempDeltaC: Double
    }

    public struct SleepScoreConfig: Codable, Sendable, Equatable {
        public var weights: [String: Double]
        public var efficiencyRange: [Double]
        public var awakeningsPerHourRange: [Double]
        public var remPctRange: [Double]
        public var deepPctRange: [Double]
        public var hrDipRange: [Double]
        public var bands: Bands
    }

    public var version: Int
    public var baseline: BaselineConfig
    public var recovery: RecoveryConfig
    public var sleepNeed: SleepNeedConfig
    public var sleepScore: SleepScoreConfig
    public var virtualAge: VirtualAgeConfig
    public var strain: StrainConfig
    public var stress: StressConfig
    public var energy: EnergyConfig

    public static let bundled: ScoringConfig = {
        guard let url = Bundle.module.url(forResource: "ScoringConfig", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(ScoringConfig.self, from: data) else {
            fatalError("ScoringConfig.json missing or invalid")
        }
        return config
    }()

    /// Bundled config, optionally overridden by a JSON file (App Group) for tuning without a rebuild.
    public static func load(override url: URL?) -> ScoringConfig {
        guard let url, let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(ScoringConfig.self, from: data) else { return bundled }
        return config
    }
}
