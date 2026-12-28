import Foundation

public struct VirtualAgeConfig: Codable, Sendable, Equatable {
    public struct Simple: Codable, Sendable, Equatable { public var ref: Double; public var cap: Double }
    public var windowDays: Int
    public var paceWindowDays: Int
    public var minDaysForScore: Int
    public var paceStableYears: Double
    public var rhrYearsPer10Bpm: Double
    public var rhr: Simple
    public var sleepRefMin: Double
    public var sleepLowMin: Double
    public var sleepHighMin: Double
    public var sleepYearsPerHourBelow: Double
    public var sleepYearsPerHourAbove: Double
    public var sleepBonusAtRef: Double
    public var sleepCap: Double
    public var consistencyRefStdMin: Double
    public var consistencyYearsPer30Min: Double
    public var consistencyCap: Double
    public var stepsRef: Double
    public var stepsYearsPer2000Below: Double
    public var stepsYearsPer2000Above: Double
    public var stepsSaturateAt: Double
    public var stepsCap: Double
    public var zones13: Simple
    public var zones45: Simple
    public var strength: Simple
    public var vo2YearsPerDecile: Double
    public var vo2Cap: Double
    public var leanMassRefFFMIMale: Double
    public var leanMassRefFFMIFemale: Double
    public var leanMassUnitsPerCap: Double
    public var leanMassCap: Double
    public var overlapRhrWhenVo2: Double
    public var overlapZonesWhenVo2: Double
    public var maxSessionMin: Double
}

public struct VirtualAgeInputs: Sendable {
    public var today: CivilDay
    public var ageYears: Double
    public var isFemale: Bool
    public var heightCm: Double?
    /// Main-sleep minutes asleep per wake day.
    public var sleepMinutes: [CivilDay: Double]
    /// Main-sleep midpoint, local minutes after midnight, per wake day.
    public var sleepMidpoint: [CivilDay: Double]
    /// Daily steps (Fitbit only - no HealthKit double count).
    public var steps: [CivilDay: Double]
    /// Minutes in Fitbit's MODERATE zone per day ("zones 1-3").
    public var zoneModerate: [CivilDay: Double]
    /// Minutes in VIGOROUS + PEAK per day ("zones 4-5").
    public var zoneVigorous: [CivilDay: Double]
    /// Strength minutes per day; every day with any exercise appears (0 if none was strength).
    public var strengthMinutes: [CivilDay: Double]
    public var restingHR: [CivilDay: Double]
    public var vo2max: Double?
    public var vo2FromAPI: Bool
    public var weightKg: Double?
    public var bodyFatPct: Double?
    public var leanMassManualKg: Double?

    public init(today: CivilDay, ageYears: Double, isFemale: Bool, heightCm: Double?,
                sleepMinutes: [CivilDay: Double], sleepMidpoint: [CivilDay: Double], steps: [CivilDay: Double],
                zoneModerate: [CivilDay: Double], zoneVigorous: [CivilDay: Double], strengthMinutes: [CivilDay: Double],
                restingHR: [CivilDay: Double], vo2max: Double? = nil, vo2FromAPI: Bool = false,
                weightKg: Double? = nil, bodyFatPct: Double? = nil, leanMassManualKg: Double? = nil) {
        self.today = today
        self.ageYears = ageYears
        self.isFemale = isFemale
        self.heightCm = heightCm
        self.sleepMinutes = sleepMinutes
        self.sleepMidpoint = sleepMidpoint
        self.steps = steps
        self.zoneModerate = zoneModerate
        self.zoneVigorous = zoneVigorous
        self.strengthMinutes = strengthMinutes
        self.restingHR = restingHR
        self.vo2max = vo2max
        self.vo2FromAPI = vo2FromAPI
        self.weightKg = weightKg
        self.bodyFatPct = bodyFatPct
        self.leanMassManualKg = leanMassManualKg
    }
}

public struct VirtualAgeResult: Codable, Sendable, Equatable {
    public struct Row: Codable, Sendable, Equatable {
        public var key: String
        public var label: String
        public var window: Int
        public var average: Double?
        public var reference: Double?
        /// Signed years this habit adds (+) or removes (−).
        public var years: Double
        /// "API", "manual" or "neutral" (missing data contributes 0).
        public var source: String
        public var overlap: Double?
        public var unit: String
    }

    public struct Recommendation: Codable, Sendable, Equatable {
        public var text: String
        public var years: Double?
    }

    public var chronologicalAge: Double
    public var virtualAge: Double
    public var delta: Double
    public var pace: Double
    /// "improving", "worsening" or "stable"
    public var paceDirection: String
    public var rows: [Row]
    public var shortRows: [Row]
    public var recommendations: [Recommendation]
    public var metricsUsed: Int
    public var daysAvailable: Int
    public var calibrating: Bool
    public var breakdown: ScoreResult
}

/// Virtual Age: a 1:1 port of the Scriptable `widget-age.js` model. Nine habits, each worth a capped number of
/// years against an evidence-based reference over 180 days; Pace of Aging compares the last 30 days.
///
///     Virtual age = chronological age + Σ yearsᵢ(180 d)        Pace = Σ yearsᵢ(30 d) − Σ yearsᵢ(180 d)
public enum VirtualAgeEngine {
    public static let metric = "virtualAge"

    public static func compute(_ input: VirtualAgeInputs, config: ScoringConfig) -> VirtualAgeResult {
        let c = config.virtualAge
        let long = contributions(input, days: c.windowDays, c: c)
        let short = contributions(input, days: c.paceWindowDays, c: c)
        let sumLong = long.reduce(0) { $0 + $1.years }
        let sumShort = short.reduce(0) { $0 + $1.years }
        let pace = sumShort - sumLong
        let direction = abs(pace) < c.paceStableYears ? "stable" : pace < 0 ? "improving" : "worsening"
        let daysAvailable = max(input.sleepMinutes.count, input.steps.count, input.restingHR.count)
        let calibrating = daysAvailable < c.minDaysForScore
        let virtualAge = input.ageYears + sumLong

        let terms = long.map {
            Term(key: $0.key, name: $0.label, value: $0.average, unit: $0.unit, baseline: $0.reference, weight: $0.overlap ?? 1,
                 points: $0.years, inverted: true,
                 missingReason: $0.source == "neutral" ? "No data (counts as 0 years)" : nil)
        }
        let breakdown = ScoreResult(
            metric: metric, value: virtualAge, state: calibrating ? .calibrating : .ok,
            band: sumLong <= -0.5 ? .high : sumLong >= 0.5 ? .low : .medium,
            formula: "Virtual age = age + Σ yearsᵢ  (each habit vs. its reference, capped; 180-day window)",
            terms: terms, calibrationProgress: min(Double(daysAvailable) / Double(c.minDaysForScore), 1),
            notes: ["Pace of aging = Σ years over 30 days − Σ years over 180 days = \(String(format: "%+.2f", pace)) (\(direction))."]
        )
        return VirtualAgeResult(
            chronologicalAge: input.ageYears, virtualAge: virtualAge, delta: sumLong, pace: pace, paceDirection: direction,
            rows: long, shortRows: short, recommendations: recommendations(long, c: c),
            metricsUsed: long.filter { $0.source != "neutral" }.count, daysAvailable: daysAvailable,
            calibrating: calibrating, breakdown: breakdown
        )
    }

    // MARK: Contributions

    static func contributions(_ input: VirtualAgeInputs, days: Int, c: VirtualAgeConfig) -> [VirtualAgeResult.Row] {
        let from = input.today.adding(days: -days)
        func window(_ series: [CivilDay: Double]) -> [Double] {
            series.filter { $0.key >= from }.sorted { $0.key < $1.key }.map(\.value)
        }
        func clamp(_ v: Double, _ cap: Double) -> Double { min(max(v, -cap), cap) }
        func mean(_ xs: [Double]) -> Double { xs.reduce(0, +) / Double(xs.count) }
        /// Weekly total over the span the data covers: a day without activity is 0, not missing.
        func weeklyRate(_ series: [CivilDay: Double]) -> (weekly: Double?, span: Int) {
            let keys = series.keys.filter { $0 >= from }.sorted()
            guard let first = keys.first else { return (nil, 0) }
            let span = min(max(first.days(to: input.today) + 1, 7), days)
            let sum = keys.reduce(0) { $0 + series[$1]! }
            return (sum / (Double(span) / 7), span)
        }
        func vsReference(_ avg: Double, _ ref: Double, _ cap: Double) -> Double {
            -cap * min(max((avg - ref) / ref, -1), 1)
        }
        typealias Row = VirtualAgeResult.Row
        var rows: [Row] = []

        // 1) Sleep duration (U-curve)
        let sleep = window(input.sleepMinutes)
        if sleep.count >= 3 {
            let avg = mean(sleep)
            let y: Double
            if avg < c.sleepLowMin { y = (c.sleepLowMin - avg) / 60 * c.sleepYearsPerHourBelow }
            else if avg > c.sleepHighMin { y = (avg - c.sleepHighMin) / 60 * c.sleepYearsPerHourAbove }
            else { y = -c.sleepBonusAtRef * (1 - abs(avg - c.sleepRefMin) / 90) }
            rows.append(Row(key: "sleepDuration", label: "Sleep duration", window: sleep.count, average: avg,
                            reference: c.sleepRefMin, years: clamp(y, c.sleepCap), source: "API", unit: "min"))
        } else {
            rows.append(Row(key: "sleepDuration", label: "Sleep duration", window: sleep.count, average: nil,
                            reference: c.sleepRefMin, years: 0, source: "neutral", unit: "min"))
        }

        // 2) Sleep consistency: SD of the sleep midpoint, centred on 03:00 so 23:50 and 00:10 are close
        let mids = window(input.sleepMidpoint).map { (($0 - 180 + 720).truncatingRemainder(dividingBy: 1440)) - 720 }
        if mids.count >= 2 {
            let sd = BaselineEngine.sampleSD(mids)
            let y = (sd - c.consistencyRefStdMin) / 30 * c.consistencyYearsPer30Min
            rows.append(Row(key: "sleepConsistency", label: "Sleep consistency", window: mids.count, average: sd,
                            reference: c.consistencyRefStdMin, years: clamp(y, c.consistencyCap), source: "API", unit: "min SD"))
        } else {
            rows.append(Row(key: "sleepConsistency", label: "Sleep consistency", window: mids.count, average: nil,
                            reference: c.consistencyRefStdMin, years: 0, source: "neutral", unit: "min SD"))
        }

        // 3) Steps (dose-response, saturating)
        let steps = window(input.steps)
        if steps.count >= 3 {
            let avg = mean(steps)
            let y = avg < c.stepsRef
                ? (c.stepsRef - avg) / 2000 * c.stepsYearsPer2000Below
                : -(min(avg, c.stepsSaturateAt) - c.stepsRef) / 2000 * c.stepsYearsPer2000Above
            rows.append(Row(key: "steps", label: "Daily steps", window: steps.count, average: avg, reference: c.stepsRef,
                            years: clamp(y, c.stepsCap), source: "API", unit: "steps"))
        } else {
            rows.append(Row(key: "steps", label: "Daily steps", window: steps.count, average: nil, reference: c.stepsRef,
                            years: 0, source: "neutral", unit: "steps"))
        }

        // 4+5) Zone minutes per week (WHO: 150 moderate / 75 vigorous)
        for (key, label, series, cfg) in [("zones13", "Moderate cardio (zones 1-3)", input.zoneModerate, c.zones13),
                                          ("zones45", "Hard cardio (zones 4-5)", input.zoneVigorous, c.zones45)] {
            let (weekly, span) = weeklyRate(series)
            if let weekly, span >= 7 {
                rows.append(Row(key: key, label: label, window: span, average: weekly, reference: cfg.ref,
                                years: vsReference(weekly, cfg.ref, cfg.cap), source: "API", unit: "min/wk"))
            } else {
                rows.append(Row(key: key, label: label, window: span, average: nil, reference: cfg.ref, years: 0,
                                source: "neutral", unit: "min/wk"))
            }
        }

        // 6) Strength training per week
        let (strengthWeekly, strengthSpan) = weeklyRate(input.strengthMinutes)
        if let strengthWeekly, strengthSpan >= 7 {
            rows.append(Row(key: "strength", label: "Strength training", window: strengthSpan, average: strengthWeekly,
                            reference: c.strength.ref, years: vsReference(strengthWeekly, c.strength.ref, c.strength.cap),
                            source: "API", unit: "min/wk"))
        } else {
            rows.append(Row(key: "strength", label: "Strength training", window: strengthSpan, average: nil,
                            reference: c.strength.ref, years: 0, source: "neutral", unit: "min/wk"))
        }

        // 7) Resting heart rate (+10 bpm ≈ +1 year)
        let rhr = window(input.restingHR)
        if rhr.count >= 3 {
            let avg = mean(rhr)
            rows.append(Row(key: "rhr", label: "Resting heart rate", window: rhr.count, average: avg, reference: c.rhr.ref,
                            years: clamp((avg - c.rhr.ref) / 10 * c.rhrYearsPer10Bpm, c.rhr.cap), source: "API", unit: "bpm"))
        } else {
            rows.append(Row(key: "rhr", label: "Resting heart rate", window: rhr.count, average: nil, reference: c.rhr.ref,
                            years: 0, source: "neutral", unit: "bpm"))
        }

        // 8) VO2max vs. age/sex 50th percentile
        let vo2Ref = vo2Reference(age: input.ageYears, female: input.isFemale)
        if let vo2 = input.vo2max {
            let step = input.isFemale ? 3.0 : 3.5
            let y = -((vo2 - vo2Ref) / step) * c.vo2YearsPerDecile
            rows.append(Row(key: "vo2max", label: "VO₂max", window: 1, average: vo2, reference: vo2Ref,
                            years: clamp(y, c.vo2Cap), source: input.vo2FromAPI ? "API" : "manual", unit: "ml/kg/min"))
        } else {
            rows.append(Row(key: "vo2max", label: "VO₂max", window: 0, average: nil, reference: vo2Ref, years: 0,
                            source: "neutral", unit: "ml/kg/min"))
        }

        // 9) Lean mass (FFMI)
        let refFFMI = input.isFemale ? c.leanMassRefFFMIFemale : c.leanMassRefFFMIMale
        var lbm = input.leanMassManualKg
        var lbmSource = lbm != nil ? "manual" : "neutral"
        if let w = input.weightKg, let bf = input.bodyFatPct { lbm = w * (1 - bf / 100); lbmSource = "API" }
        if let lbm, let h = input.heightCm, h > 0 {
            let ffmi = lbm / ((h / 100) * (h / 100))
            let y = -min(max((ffmi - refFFMI) / c.leanMassUnitsPerCap, -1), 1) * c.leanMassCap
            rows.append(Row(key: "leanMass", label: "Lean body mass", window: 1, average: ffmi, reference: refFFMI,
                            years: y, source: lbmSource, unit: "FFMI"))
        } else {
            rows.append(Row(key: "leanMass", label: "Lean body mass", window: 0, average: nil, reference: refFFMI,
                            years: 0, source: "neutral", unit: "FFMI"))
        }

        // Overlap: RHR and zones share the cardiovascular signal that VO2max carries.
        if rows.first(where: { $0.key == "vo2max" })?.source != "neutral" {
            for i in rows.indices {
                if rows[i].key == "rhr" { rows[i].years *= c.overlapRhrWhenVo2; rows[i].overlap = c.overlapRhrWhenVo2 }
                if rows[i].key == "zones13" || rows[i].key == "zones45" {
                    rows[i].years *= c.overlapZonesWhenVo2; rows[i].overlap = c.overlapZonesWhenVo2
                }
            }
        }
        return rows
    }

    static func vo2Reference(age: Double, female: Bool) -> Double {
        let table: [(Double, Double)] = female
            ? [(20, 38), (30, 36), (40, 33), (50, 30), (60, 27), (70, 24)]
            : [(20, 45), (30, 43), (40, 40), (50, 36), (60, 32), (70, 28)]
        let a = min(max(age, 20), 70)
        for i in 0..<(table.count - 1) where a >= table[i].0 && a <= table[i + 1].0 {
            let t = (a - table[i].0) / (table[i + 1].0 - table[i].0)
            return table[i].1 + t * (table[i + 1].1 - table[i].1)
        }
        return table.last!.1
    }

    // MARK: Recommendations (same templates as the widget)

    static func recommendations(_ rows: [VirtualAgeResult.Row], c: VirtualAgeConfig) -> [VirtualAgeResult.Recommendation] {
        var out: [VirtualAgeResult.Recommendation] = []
        func gap(_ r: VirtualAgeResult.Row) -> Double? {
            guard let a = r.average, let ref = r.reference else { return nil }
            return ref - a
        }
        func tip(_ r: VirtualAgeResult.Row) -> String? {
            switch r.key {
            case "zones45":
                let g = Int(jsRound(gap(r) ?? 0)); return g > 0 ? "Add \(g) min/wk of hard cardio (2× \(Int((Double(g) / 2).rounded(.up))) min intervals)" : nil
            case "zones13":
                let g = Int(jsRound(gap(r) ?? 0)); return g > 0 ? "Add \(g) min/wk brisk walking or easy zone-2 cardio" : nil
            case "steps":
                let g = Int(jsRound((gap(r) ?? 0) / 100)) * 100
                return g > 0 ? "Walk \(g.formatted()) more steps a day (~\(Int(jsRound(Double(g) / 110))) min)" : nil
            case "strength":
                let g = Int(jsRound(gap(r) ?? 0)); return g > 0 ? "Add \(g) min/wk of strength work" : nil
            case "sleepDuration":
                guard let a = r.average else { return nil }
                if a < c.sleepLowMin { return "Sleep \(Int(jsRound(c.sleepRefMin - a))) min longer per night" }
                if a > c.sleepHighMin { return "Trim sleep toward \(String(format: "%.1f", c.sleepRefMin / 60)) h - over 9 h scores worse" }
                return nil
            case "sleepConsistency":
                guard let a = r.average, a > c.consistencyRefStdMin else { return nil }
                return "Keep bedtime within ±1 h - your sleep midpoint varies ±\(Int(jsRound(a))) min"
            case "rhr":
                guard let a = r.average, a > c.rhr.ref else { return nil }
                return "Resting HR \(Int(jsRound(a))) vs \(Int(c.rhr.ref)) - zone-2 volume lowers it"
            default: return nil
            }
        }
        for r in rows.filter({ $0.years > 0.05 }).sorted(by: { $0.years > $1.years }) {
            if let t = tip(r) { out.append(.init(text: t, years: r.years)) }
            if out.count >= 3 { break }
        }
        if rows.first(where: { $0.key == "vo2max" })?.source == "neutral" {
            out.append(.init(text: "Add your VO₂max in Settings to unlock cardio fitness", years: nil))
        } else if rows.first(where: { $0.key == "leanMass" })?.source == "neutral" {
            out.append(.init(text: "Add your lean mass in Settings to unlock the 9th metric", years: nil))
        }
        return Array(out.prefix(4))
    }
}
