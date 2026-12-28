import Foundation

public struct SleepScoreInputs: Sendable {
    public var asleepMin: Double
    public var inBedMin: Double
    public var remMin: Double?
    public var deepMin: Double?
    public var awakenings: Int
    /// Need for this night (from SleepNeedEngine, set the evening before), minutes.
    public var needMin: Double?
    /// Mean heart rate while asleep and during the preceding awake day.
    public var sleepingHR: Double?
    public var daytimeHR: Double?

    public init(asleepMin: Double, inBedMin: Double, remMin: Double?, deepMin: Double?, awakenings: Int,
                needMin: Double?, sleepingHR: Double?, daytimeHR: Double?) {
        self.asleepMin = asleepMin
        self.inBedMin = inBedMin
        self.remMin = remMin
        self.deepMin = deepMin
        self.awakenings = awakenings
        self.needMin = needMin
        self.sleepingHR = sleepingHR
        self.daytimeHR = daytimeHR
    }
}

/// Sleep Score 0-100: a weighted sum of six 0-100 components (weights renormalised over what's available).
///
///     Sleep = Σ wᵢ · componentᵢ / Σ wᵢ
///     sufficiency = asleep / need · efficiency = asleep / in bed · continuity = awakenings per hour
///     REM % · deep % · heart-rate dip = 1 − sleeping HR / daytime HR
public enum SleepScoreEngine {
    public static let metric = "sleep"

    public static func score(_ input: SleepScoreInputs?, config: ScoringConfig) -> ScoreResult {
        let c = config.sleepScore
        let formula = "Sleep = Σ wᵢ·componentᵢ / Σ wᵢ   (each component scored 0-100)"
        guard let input, input.asleepMin > 0 else {
            return ScoreResult(metric: metric, value: nil, state: .insufficientData, band: .neutral, formula: formula,
                               terms: [], notes: ["No main sleep recorded for this night."])
        }

        struct Part { let key, name, unit: String; let raw: Double?; let score: Double?; let missing: String? }
        let hours = input.asleepMin / 60
        let efficiency = input.inBedMin > 0 ? input.asleepMin / input.inBedMin : nil
        let perHour = hours > 0 ? Double(input.awakenings) / hours : nil
        let remPct = input.remMin.map { $0 / input.asleepMin }
        let deepPct = input.deepMin.map { $0 / input.asleepMin }
        let dip: Double? = {
            guard let s = input.sleepingHR, let d = input.daytimeHR, d > 0 else { return nil }
            return 1 - s / d
        }()

        let parts: [Part] = [
            Part(key: "sufficiency", name: "Hours vs. need", unit: "%",
                 raw: input.needMin.map { 100 * input.asleepMin / $0 },
                 score: input.needMin.map { min(input.asleepMin / $0, 1) * 100 },
                 missing: input.needMin == nil ? "Sleep need not available yet" : nil),
            Part(key: "efficiency", name: "Sleep efficiency", unit: "%", raw: efficiency.map { $0 * 100 },
                 score: efficiency.map { BaselineEngine.scale($0, c.efficiencyRange[0], c.efficiencyRange[1]) },
                 missing: efficiency == nil ? "No time-in-bed" : nil),
            Part(key: "continuity", name: "Awakenings per hour", unit: "/h", raw: perHour,
                 score: perHour.map { BaselineEngine.scale($0, c.awakeningsPerHourRange[0], c.awakeningsPerHourRange[1]) },
                 missing: nil),
            Part(key: "rem", name: "REM sleep", unit: "%", raw: remPct.map { $0 * 100 },
                 score: remPct.map { BaselineEngine.scale($0, c.remPctRange[0], c.remPctRange[1]) },
                 missing: remPct == nil ? "No sleep stages for this night" : nil),
            Part(key: "deep", name: "Deep sleep", unit: "%", raw: deepPct.map { $0 * 100 },
                 score: deepPct.map { BaselineEngine.scale($0, c.deepPctRange[0], c.deepPctRange[1]) },
                 missing: deepPct == nil ? "No sleep stages for this night" : nil),
            Part(key: "hrDip", name: "Heart-rate dip", unit: "%", raw: dip.map { $0 * 100 },
                 score: dip.map { BaselineEngine.scale($0, c.hrDipRange[0], c.hrDipRange[1]) },
                 missing: dip == nil ? "Not enough heart-rate data" : nil),
        ]

        let available = parts.filter { $0.score != nil }.reduce(0) { $0 + (c.weights[$1.key] ?? 0) }
        guard available > 0 else {
            return ScoreResult(metric: metric, value: nil, state: .insufficientData, band: .neutral, formula: formula,
                               terms: [], notes: ["Not enough sleep data to score."])
        }
        var total = 0.0
        let terms = parts.map { p -> Term in
            let w = (c.weights[p.key] ?? 0) / available
            let points = (p.score ?? 0) * w
            if p.score != nil { total += points }
            return Term(key: p.key, name: p.name, value: p.raw, unit: p.unit, baseline: nil, sd: nil, z: p.score,
                        weight: p.score != nil ? w : 0, points: points, missingReason: p.missing)
        }
        let band: ScoreResult.Band = total >= c.bands.high ? .high : total >= c.bands.medium ? .medium : .low
        return ScoreResult(metric: metric, value: total, state: .ok, band: band, formula: formula, terms: terms,
                           notes: ["Component scores (0-100) are shown in the z column; points = weight × component."])
    }
}
