import Foundation

public struct StressConfig: Codable, Sendable, Equatable {
    public var stepsMaskThreshold: Double      // steps in the ±2 min window that mark "moving"
    public var workoutTailMinutes: Double      // minutes after a workout still masked (HR recovering)
    public var calmPercentile: Double          // calm-HR baseline = this percentile of still, awake minutes
    public var reserveFraction: Double         // HR this far into (max − calm) = stress 100
    public var sleepZScale: Double             // stress points per −1 z of 5-min HRV during sleep
    public var bands: [Double]                 // calm / balanced / elevated thresholds
    public var fullPersonalisationDays: Int
}

public struct EnergyConfig: Codable, Sendable, Equatable {
    public var startDefault: Double
    public var wakeRecoveryWeight: Double
    public var drainBasePerMin: Double
    public var drainStressPerMin: Double       // at stress 100
    public var drainLoadPerMin: Double         // per zone weight unit
    public var rechargeRestPerMin: Double      // awake, calm & still
    public var rechargeSleepPerMin: Double
    public var restStressThreshold: Double
    public var exponent: Double
    public var minLevel: Double
}

/// One minute of the day as the Stress / Energy engines see it.
public struct DayMinute: Sendable, Equatable {
    public enum State: Sendable, Equatable { case asleep, awake, noData }
    public var time: Date
    public var hr: Double?
    public var state: State
    /// Steps within ±2 minutes.
    public var stepsAround: Double
    public var inWorkout: Bool
    public var minutesSinceWorkout: Double?
    /// Zone weight of this minute (for the Energy drain).
    public var loadWeight: Double
    /// 5-min RMSSD z-score vs the night (sleep only).
    public var sleepHRVZ: Double?

    public init(time: Date, hr: Double?, state: State, stepsAround: Double = 0, inWorkout: Bool = false,
                minutesSinceWorkout: Double? = nil, loadWeight: Double = 0, sleepHRVZ: Double? = nil) {
        self.time = time
        self.hr = hr
        self.state = state
        self.stepsAround = stepsAround
        self.inWorkout = inWorkout
        self.minutesSinceWorkout = minutesSinceWorkout
        self.loadWeight = loadWeight
        self.sleepHRVZ = sleepHRVZ
    }
}

public struct StressResult: Codable, Sendable, Equatable {
    /// 288 five-minute buckets: 0...100 stress, -1 = movement/workout (masked), nil = no data.
    public var curve: [Double?]
    public var average: Double?
    public var awakeAverage: Double?
    public var sleepAverage: Double?
    public var calmHR: Double?
    public var minutesHigh: Int
    public var minutesCalm: Int
    public var minutesMasked: Int
    public var breakdown: ScoreResult
}

public struct EnergyResult: Codable, Sendable, Equatable {
    /// 288 five-minute buckets of the Energy Bank level 0...100 (nil before data).
    public var curve: [Double?]
    public var start: Double?
    public var wake: Double?
    public var end: Double?
    public var lowest: Double?
    public var breakdown: ScoreResult
}

/// Intraday Stress 0-100 from heart rate relative to your calm baseline, with movement masked out.
///
///     awake & still:  stress = 100 · clamp((HR − calm HR) / (f · (max HR − calm HR)), 0, 1)
///     asleep:         stress = clamp(−z(5-min HRV vs. the night) · scale, 0, 100)
///     moving / workout (+ recovery tail): masked, not scored
public enum StressEngine {
    public static let metric = "stress"

    /// Calm-HR baseline from earlier days: a low percentile of awake, still minutes.
    public static func calmHR(from stillAwakeHR: [Double], percentile: Double) -> Double? {
        guard stillAwakeHR.count >= 120 else { return nil }
        let s = stillAwakeHR.sorted()
        return s[Swift.min(Int(Double(s.count - 1) * percentile), s.count - 1)]
    }

    public static func isMasked(_ m: DayMinute, c: StressConfig) -> Bool {
        m.inWorkout || m.stepsAround > c.stepsMaskThreshold || (m.minutesSinceWorkout.map { $0 < c.workoutTailMinutes } ?? false)
    }

    /// Per-minute stress for one day: 0...100, -1 = masked (movement / workout), nil = no data.
    public static func minuteValues(day: [DayMinute], calmHR: Double?, maxHR: Double, config: ScoringConfig) -> [Double?] {
        let c = config.stress
        return day.map { m -> Double? in
            switch m.state {
            case .noData: return nil
            case .asleep: return m.sleepHRVZ.map { Swift.min(Swift.max(-$0 * c.sleepZScale, 0), 100) }
            case .awake:
                if isMasked(m, c: c) { return -1 }
                guard let hr = m.hr, let calmHR else { return nil }
                let span = Swift.max(c.reserveFraction * (maxHR - calmHR), 10)
                return 100 * Swift.min(Swift.max((hr - calmHR) / span, 0), 1)
            }
        }
    }

    public static func compute(day: [DayMinute], calmHR: Double?, maxHR: Double, historyDays: Int, config: ScoringConfig) -> StressResult {
        let c = config.stress
        var perMinute: [Double?] = []
        var masked = 0, high = 0, calm = 0
        var awake: [Double] = [], asleep: [Double] = []
        for m in day {
            switch m.state {
            case .noData:
                perMinute.append(nil)
            case .asleep:
                if let z = m.sleepHRVZ {
                    let v = Swift.min(Swift.max(-z * c.sleepZScale, 0), 100)
                    perMinute.append(v); asleep.append(v)
                } else { perMinute.append(nil) }
            case .awake:
                if isMasked(m, c: c) { perMinute.append(-1); masked += 1; continue }
                guard let hr = m.hr, let calmHR else { perMinute.append(nil); continue }
                let span = Swift.max(c.reserveFraction * (maxHR - calmHR), 10)
                let v = 100 * Swift.min(Swift.max((hr - calmHR) / span, 0), 1)
                perMinute.append(v); awake.append(v)
            }
            if let v = perMinute.last ?? nil, v >= 0 {
                if v >= c.bands[2] { high += 1 } else if v < c.bands[0] { calm += 1 }
            }
        }
        let curve = bucket(perMinute)
        let all = awake + asleep
        let avg = all.isEmpty ? nil : all.reduce(0, +) / Double(all.count)
        let progress = Swift.min(Double(historyDays) / Double(c.fullPersonalisationDays), 1)
        let state: ScoreResult.State = calmHR == nil ? .calibrating : (avg == nil ? .insufficientData : .ok)
        let band: ScoreResult.Band = (avg ?? 0) >= c.bands[2] ? .low : (avg ?? 0) >= c.bands[1] ? .medium : .high
        let breakdown = ScoreResult(
            metric: metric, value: avg, state: state, band: band,
            formula: "Stress = 100 · clamp((HR − calm HR) / (\(c.reserveFraction) · (max HR − calm HR)), 0, 1)  ·  asleep: −z(HRV)·\(Int(c.sleepZScale))",
            terms: [
                Term(key: "calmHR", name: "Your calm heart rate", value: calmHR, unit: "bpm", weight: 1, points: 0),
                Term(key: "maxHR", name: "Max heart rate", value: maxHR, unit: "bpm", weight: 1, points: 0),
                Term(key: "awake", name: "Awake average", value: awake.isEmpty ? nil : awake.reduce(0, +) / Double(awake.count),
                     unit: "", weight: Double(awake.count), points: 0),
                Term(key: "asleep", name: "Asleep average", value: asleep.isEmpty ? nil : asleep.reduce(0, +) / Double(asleep.count),
                     unit: "", weight: Double(asleep.count), points: 0),
                Term(key: "masked", name: "Minutes masked (movement / workouts)", value: Double(masked), unit: "min", weight: 0, points: 0),
            ],
            calibrationProgress: progress,
            notes: ["Physical effort and mental stress can't be fully separated from heart rate alone; minutes with steps or workouts are left out.",
                    "Your calm heart rate is the \(Int(c.calmPercentile * 100))th percentile of still, awake minutes over the last 14 days."]
        )
        return StressResult(curve: curve, average: avg, awakeAverage: awake.isEmpty ? nil : awake.reduce(0, +) / Double(awake.count),
                            sleepAverage: asleep.isEmpty ? nil : asleep.reduce(0, +) / Double(asleep.count), calmHR: calmHR,
                            minutesHigh: high, minutesCalm: calm, minutesMasked: masked, breakdown: breakdown)
    }

    /// 1440 minutes -> 288 five-minute buckets. Masked buckets (mostly movement) are -1.
    static func bucket(_ minutes: [Double?]) -> [Double?] {
        stride(from: 0, to: 1440, by: 5).map { i in
            let slice = minutes[Swift.min(i, minutes.count)..<Swift.min(i + 5, minutes.count)]
            let values = slice.compactMap { $0 }.filter { $0 >= 0 }
            if !values.isEmpty { return values.reduce(0, +) / Double(values.count) }
            return slice.contains { $0 == -1 } ? -1 : nil
        }
    }
}

/// Energy Bank 0-100, simulated minute by minute across the civil day.
///
///     asleep:  E += sleepRate · (1 − E/100)^p · (1 − stress/100)
///     awake:   E −= (base + stressRate·stress/100 + loadRate·zone weight) · (E/100)^p
///              E += restRate · (1 − E/100)^p  when calm (stress < threshold) and still
///     at wake: E = w · Recovery + (1 − w) · E   (anchors the morning to Recovery)
public enum EnergyEngine {
    public static let metric = "energy"
    /// Gaps in heart-rate data at least this long are left empty in the curve (Zdrave's choice).
    public static let blankGapMinutes = 30

    public static func compute(day: [DayMinute], stressPerMinute: [Double?], startLevel: Double?, recovery: Double?,
                               wakeMinuteIndex: Int?, config: ScoringConfig) -> EnergyResult {
        let c = config.energy
        var e = startLevel ?? c.startDefault
        let start = e
        var wake: Double?
        var preWake: Double?
        var levels: [Double?] = []
        var drained = 0.0, recharged = 0.0
        for (i, m) in day.enumerated() {
            if i == wakeMinuteIndex, let recovery {
                preWake = e
                e = c.wakeRecoveryWeight * recovery + (1 - c.wakeRecoveryWeight) * e
                wake = e
            }
            let stress = (i < stressPerMinute.count ? stressPerMinute[i] : nil).flatMap { $0 >= 0 ? $0 : nil }
            switch m.state {
            case .asleep:
                let gain = c.rechargeSleepPerMin * pow(1 - e / 100, c.exponent) * (1 - (stress ?? 0) / 100)
                e += gain; recharged += gain
            case .awake, .noData:
                let drain = (c.drainBasePerMin + c.drainStressPerMin * (stress ?? 0) / 100 + c.drainLoadPerMin * m.loadWeight)
                    * pow(Swift.max(e, 0) / 100, c.exponent)
                e -= drain; drained += drain
                let still = !m.inWorkout && m.stepsAround <= 20
                if still, let s = stress, s < c.restStressThreshold {
                    let gain = c.rechargeRestPerMin * pow(1 - e / 100, c.exponent)
                    e += gain; recharged += gain
                }
            }
            e = Swift.min(Swift.max(e, c.minLevel), 100)
            levels.append(m.state == .noData && m.hr == nil && i > (wakeMinuteIndex ?? 0) && day[i...].allSatisfy { $0.state == .noData } ? nil : e)
        }
        // Long stretches without heart rate (tracker off the wrist or not recording) are blanked in the curve, so the
        // chart shows a gap instead of a drain nobody measured. 30 min is Zdrave's choice. The level after the gap still
        // carries the modelled drain through it.
        var runStart: Int?
        for i in 0...day.count {
            let missing = i < day.count && day[i].state == .noData && day[i].hr == nil
            if missing, runStart == nil { runStart = i }
            if !missing, let s = runStart {
                if i - s >= Self.blankGapMinutes { for k in s..<i where k < levels.count { levels[k] = nil } }
                runStart = nil
            }
        }
        let curve: [Double?] = stride(from: 0, to: 1440, by: 5).map { i in i < levels.count ? levels[i] : nil }
        let end = levels.last { $0 != nil } ?? nil
        let breakdown = ScoreResult(
            metric: metric, value: end, state: recovery == nil ? .insufficientData : .ok,
            band: (end ?? 0) >= 60 ? .high : (end ?? 0) >= 30 ? .medium : .low,
            formula: "awake: E −= (base + stress + strain)·(E/100)^\(c.exponent) · asleep / calm rest: E += rate·(1 − E/100)^\(c.exponent) · wake: E = \(c.wakeRecoveryWeight)·Recovery + \(1 - c.wakeRecoveryWeight)·E",
            terms: [
                Term(key: "start", name: "Carried over from yesterday", value: start, unit: "", weight: 1, points: start),
                Term(key: "recovery", name: "Recovery anchor at wake", value: recovery, unit: "%", weight: c.wakeRecoveryWeight, points: (wake ?? 0) - (preWake ?? wake ?? 0)),
                Term(key: "recharged", name: "Recharged (sleep, naps, calm rest)", value: recharged, unit: "", weight: 1, points: recharged),
                Term(key: "drained", name: "Drained (time awake, stress, strain)", value: drained, unit: "", weight: 1, points: -drained),
            ],
            notes: ["Charging and draining both slow down near the extremes, so it's hard to sit at 100 or hit 0."]
        )
        return EnergyResult(curve: curve, start: start, wake: wake, end: end, lowest: levels.compactMap { $0 }.min(), breakdown: breakdown)
    }
}
