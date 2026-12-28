import Foundation

// MARK: - Heart-rate zones

public enum ZoneMethod: String, Codable, Sendable, CaseIterable {
    case percentMaxHR, heartRateReserve, lactateThreshold, custom

    public var title: String {
        switch self {
        case .percentMaxHR: "% of max HR"
        case .heartRateReserve: "Heart-rate reserve (Karvonen)"
        case .lactateThreshold: "Lactate threshold HR"
        case .custom: "Custom"
        }
    }
}

/// Five zones defined by their lower bounds (bpm). Below zone 1 is "zone 0" (rest), which carries no load.
public struct HRZones: Codable, Sendable, Equatable {
    public var method: ZoneMethod
    /// Lower bounds of zones 1...5, ascending.
    public var lowerBounds: [Double]
    public var maxHR: Double
    public var restingHR: Double?

    public func zone(for hr: Double) -> Int {
        var z = 0
        for (i, bound) in lowerBounds.enumerated() where hr >= bound { z = i + 1 }
        return z
    }

    /// Tanaka et al. 2001: 208 − 0.7 × age.
    public static func estimatedMaxHR(age: Double) -> Double { 208 - 0.7 * age }

    public static func make(method: ZoneMethod, maxHR: Double, restingHR: Double?, lactateThresholdHR: Double?,
                            customLowerBounds: [Double]?) -> HRZones {
        let pcts = [0.5, 0.6, 0.7, 0.8, 0.9]
        switch method {
        case .percentMaxHR:
            return HRZones(method: method, lowerBounds: pcts.map { $0 * maxHR }, maxHR: maxHR, restingHR: restingHR)
        case .heartRateReserve:
            let rest = restingHR ?? 60
            return HRZones(method: method, lowerBounds: pcts.map { rest + $0 * (maxHR - rest) }, maxHR: maxHR, restingHR: rest)
        case .lactateThreshold:
            // Friel: Z1 < 85 %, Z2 85-89, Z3 90-94, Z4 95-99, Z5 ≥ 100 % of LTHR (Z1 floor at 70 %).
            let lt = lactateThresholdHR ?? 0.88 * maxHR
            return HRZones(method: method, lowerBounds: [0.70, 0.85, 0.90, 0.95, 1.0].map { $0 * lt }, maxHR: maxHR,
                           restingHR: restingHR)
        case .custom:
            let bounds = customLowerBounds?.count == 5 ? customLowerBounds!.sorted() : pcts.map { $0 * maxHR }
            return HRZones(method: method, lowerBounds: bounds, maxHR: maxHR, restingHR: restingHR)
        }
    }
}

// MARK: - Strain

public struct MinuteHR: Sendable, Equatable {
    public var time: Date
    public var avg: Double
    public var max: Double
    public init(time: Date, avg: Double, max: Double) {
        self.time = time
        self.avg = avg
        self.max = max
    }
}

public struct WorkoutWindow: Sendable, Equatable {
    public var id: String
    public var name: String
    public var start: Date
    public var end: Date
    public init(id: String, name: String, start: Date, end: Date) {
        self.id = id
        self.name = name
        self.start = start
        self.end = end
    }
}

public struct StrainResult: Codable, Sendable, Equatable {
    public struct WorkoutStrain: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var strain: Double
        public var load: Double
        public var maxZone: Int
        public var minutes: Int
    }

    public var strain: Double
    public var load: Double
    public var activeLoad: Double
    public var passiveLoad: Double
    /// Day strain split proportionally to load (the curve is non-linear, so parts don't add on the strain scale).
    public var activeStrain: Double
    public var passiveStrain: Double
    public var zoneMinutes: [Int]
    /// Minutes of light activity (below zone 1, above the light threshold) - part of zoneMinutes[0].
    public var lightMinutes: Int
    public var lightThreshold: Double
    public var workouts: [WorkoutStrain]
    public var targetLow: Double?
    public var targetHigh: Double?
    public var zones: HRZones
    public var breakdown: ScoreResult
}

public struct StrainConfig: Codable, Sendable, Equatable {
    public var zoneWeights: [Double]          // zone 0...5
    /// Light activity below zone 1 (walking, chores): from this fraction of HR reserve, at `lightWeight`.
    public var lightReserveFraction: Double
    public var lightWeight: Double
    public var k: Double                      // curve knee (load units)
    public var referenceLoad: Double          // load that maps to 100 %
    public var minMinutesForDay: Int
    public var targetSpread: Double
    public var targetRecoveryLow: Double      // multiplier at Recovery 0
    public var targetRecoveryHigh: Double     // multiplier at Recovery 100
    public var targetRecentWeight: Double     // ± share from the last 3-7 days of recovery
    public var targetDefaultBase: Double
}

/// Strain 0-100 % (can exceed 100): zone-weighted TRIMP from per-minute heart rate, with diminishing returns.
///
///     load = Σ minutes × weight(zone)      weights: rest 0, light 0.5, Z1 1, Z2 2, Z3 3, Z4 4, Z5 5
///     Strain = 100 · ln(1 + load / k) / ln(1 + reference / k)
public enum StrainEngine {
    public static let metric = "strain"

    public static func strain(load: Double, c: StrainConfig) -> Double {
        100 * log(1 + max(load, 0) / c.k) / log(1 + c.referenceLoad / c.k)
    }

    public static func compute(minutes: [MinuteHR], workouts: [WorkoutWindow], zones: HRZones,
                               strainBaseline: Double?, recoveryToday: Double?, recentRecovery: [Double],
                               config: ScoringConfig) -> StrainResult {
        let c = config.strain
        var zoneMinutes = [Int](repeating: 0, count: 6)
        var lightMinutes = 0
        let rest = zones.restingHR ?? 60
        let lightThreshold = rest + c.lightReserveFraction * (zones.maxHR - rest)
        var active = 0.0, passive = 0.0
        var perWorkout: [String: (load: Double, maxZone: Int, minutes: Int)] = [:]
        for m in minutes {
            let z = zones.zone(for: m.avg)
            zoneMinutes[z] += 1
            var w = c.zoneWeights[z]
            if z == 0, m.avg >= lightThreshold { w = c.lightWeight; lightMinutes += 1 }
            if let workout = workouts.first(where: { $0.start <= m.time && m.time < $0.end }) {
                active += w
                var entry = perWorkout[workout.id] ?? (0, 0, 0)
                entry.load += w
                entry.maxZone = Swift.max(entry.maxZone, zones.zone(for: m.max))
                entry.minutes += 1
                perWorkout[workout.id] = entry
            } else {
                passive += w
            }
        }
        let load = active + passive
        let enough = minutes.count >= c.minMinutesForDay
        let dayStrain = strain(load: load, c: c)
        let activeStrain = load > 0 ? dayStrain * active / load : 0
        let workoutStrains = workouts.compactMap { w -> StrainResult.WorkoutStrain? in
            guard let e = perWorkout[w.id] else { return nil }
            return .init(id: w.id, name: w.name, strain: strain(load: e.load, c: c), load: e.load, maxZone: e.maxZone, minutes: e.minutes)
        }

        // Target: personal strain baseline, scaled by today's recovery and nudged by the last few days.
        var targetLow: Double?, targetHigh: Double?
        if let recoveryToday {
            let base = strainBaseline ?? c.targetDefaultBase
            let m = c.targetRecoveryLow + (c.targetRecoveryHigh - c.targetRecoveryLow) * recoveryToday / 100
            let recent = recentRecovery.isEmpty ? 62 : recentRecovery.reduce(0, +) / Double(recentRecovery.count)
            let a = 1 + c.targetRecentWeight * Swift.min(Swift.max((recent - 62) / 20, -1), 1)
            let center = base * m * a
            targetLow = Swift.max(center - c.targetSpread, 0)
            targetHigh = center + c.targetSpread
        }

        let zoneNames = ["Rest", "Zone 1", "Zone 2", "Zone 3", "Zone 4", "Zone 5"]
        let restMinutes = zoneMinutes[0] - lightMinutes
        let terms = [Term(key: "rest", name: "Rest (below \(Int(lightThreshold)) bpm)", value: Double(restMinutes), unit: "min",
                          z: 0, weight: 0, points: 0),
                     Term(key: "light", name: "Light activity (\(Int(lightThreshold))+ bpm)", value: Double(lightMinutes), unit: "min",
                          z: 0.5, weight: c.lightWeight, points: Double(lightMinutes) * c.lightWeight)]
            + (1...5).map { z in
                Term(key: "z\(z)", name: zoneNames[z], value: Double(zoneMinutes[z]), unit: "min", baseline: nil, sd: nil,
                     z: Double(z), weight: c.zoneWeights[z], points: Double(zoneMinutes[z]) * c.zoneWeights[z])
            }
        let breakdown = ScoreResult(
            metric: metric, value: enough ? dayStrain : nil, state: enough ? .ok : .insufficientData,
            band: dayStrain >= (targetHigh ?? 999) ? .high : dayStrain >= (targetLow ?? 0) ? .medium : .low,
            formula: "Strain = 100 · ln(1 + load/\(Int(c.k))) / ln(1 + \(Int(c.referenceLoad))/\(Int(c.k))),  load = Σ minutes × zone weight",
            terms: terms,
            notes: [
                "Load \(Int(load.rounded())) = active \(Int(active.rounded())) (workouts) + passive \(Int(passive.rounded())) (everything else).",
                "Zones: \(zones.method.title), lower bounds \(zones.lowerBounds.map { "\(Int($0.rounded()))" }.joined(separator: " / ")) bpm.",
            ] + (enough ? [] : ["Only \(minutes.count) minutes of heart rate today - too little to score."])
        )
        return StrainResult(strain: dayStrain, load: load, activeLoad: active, passiveLoad: passive,
                            activeStrain: activeStrain, passiveStrain: dayStrain - activeStrain, zoneMinutes: zoneMinutes,
                            lightMinutes: lightMinutes, lightThreshold: lightThreshold,
                            workouts: workoutStrains, targetLow: targetLow, targetHigh: targetHigh, zones: zones,
                            breakdown: breakdown)
    }
}

// MARK: - Heart rate recovery

public struct HRRResult: Codable, Sendable, Equatable {
    public var workoutID: String
    public var name: String
    public var peakHR: Double
    public var hrAfter2Min: Double
    public var drop: Double
}

public enum HeartRateRecoveryEngine {
    /// `tail`: (seconds relative to the workout end, bpm). Peak = max HR in the last 5 min before the end;
    /// HR at +2 min = mean of samples within ±10 s of end+120 s. Skipped unless the workout reached zone 4.
    public static func compute(workout: WorkoutWindow, tail: [(Int, Double)], maxZoneReached: Int) -> HRRResult? {
        guard maxZoneReached >= 4 else { return nil }
        let before = tail.filter { $0.0 <= 0 && $0.0 >= -300 }.map(\.1)
        let after = tail.filter { abs($0.0 - 120) <= 10 }.map(\.1)
        guard let peak = before.max(), !after.isEmpty else { return nil }
        let at2 = after.reduce(0, +) / Double(after.count)
        return HRRResult(workoutID: workout.id, name: workout.name, peakHR: peak, hrAfter2Min: at2, drop: peak - at2)
    }
}
