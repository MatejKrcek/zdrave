import Foundation

/// One personalised recommendation for today: what to do, why (with the person's own numbers), and the source.
public struct Recommendation: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case health, wake, bedtime, caffeine, training, alcohol, debt }
    public var kind: Kind
    public var title: String
    public var detail: String
    public var source: String
    public var id: String { kind.rawValue }
}

public struct RecommendationInputs: Sendable {
    public var today: CivilDay
    /// Local wake time (minutes after midnight) of the main sleep, per wake day.
    public var wakeMinutes: [CivilDay: Double]
    /// Tonight's suggested bedtime and the wake time it was planned for (minutes after midnight), from Sleep Need.
    public var bedtimeMinute: Double?
    public var plannedWakeMinute: Double?
    public var wakeFromSettings: Bool
    public var sleepNeedHours: Double?
    public var sleepEfficiency: Double?
    public var debtPerNightHours: Double?
    public var catchUpHours: Double?
    /// Recovery 0-100 and the z-scores of last night's HRV and resting heart rate against the personal baseline.
    public var recovery: Double?
    public var hrvZ: Double?
    public var rhrZ: Double?
    public var targetStrainLow: Double?
    public var targetStrainHigh: Double?
    /// Skin temperature above baseline (°C).
    public var skinTempDelta: Double?

    public init(today: CivilDay, wakeMinutes: [CivilDay: Double] = [:], bedtimeMinute: Double? = nil,
                plannedWakeMinute: Double? = nil, wakeFromSettings: Bool = false, sleepNeedHours: Double? = nil,
                sleepEfficiency: Double? = nil, debtPerNightHours: Double? = nil, catchUpHours: Double? = nil,
                recovery: Double? = nil, hrvZ: Double? = nil, rhrZ: Double? = nil,
                targetStrainLow: Double? = nil, targetStrainHigh: Double? = nil, skinTempDelta: Double? = nil) {
        self.today = today
        self.wakeMinutes = wakeMinutes
        self.bedtimeMinute = bedtimeMinute
        self.plannedWakeMinute = plannedWakeMinute
        self.wakeFromSettings = wakeFromSettings
        self.sleepNeedHours = sleepNeedHours
        self.sleepEfficiency = sleepEfficiency
        self.debtPerNightHours = debtPerNightHours
        self.catchUpHours = catchUpHours
        self.recovery = recovery
        self.hrvZ = hrvZ
        self.rhrZ = rhrZ
        self.targetStrainLow = targetStrainLow
        self.targetStrainHigh = targetStrainHigh
        self.skinTempDelta = skinTempDelta
    }
}

/// Today's recommendations. Every rule is a published finding applied to the person's own numbers; where Zdrave
/// chooses a number itself (a window width, a rounding), the code says so.
public enum RecommendationEngine {
    /// Sources, as shown in the app.
    public enum Source {
        public static let regularity = "Phillips et al. 2017, Scientific Reports: irregular sleepers' body clock ran about 2.5 h later than regular sleepers'"
        public static let sleepNeed = "Hirshkowitz et al. 2015, Sleep Health: adults need 7-9 h; Kitamura et al. 2016, Scientific Reports: 1 h a night of sleep debt took about four days of longer sleep to repay"
        public static let caffeine = "Gardiner et al. 2023, Sleep Medicine Reviews: meta-analysis of 24 studies; coffee at least 8.8 h before bed"
        public static let eveningExercise = "Stutz et al. 2019, Sports Medicine: evening exercise doesn't harm sleep, except vigorous exercise ending under 1 h before bed"
        public static let timeOfDay = "Mirizio et al. 2020, Scientific Reports: short maximal efforts peak between 16:00 and 20:00"
        public static let hrvTraining = "Plews et al. 2013, Sports Medicine: adjusting training to HRV trends"
        public static let alcohol = "Pietilä et al. 2018, JMIR Mental Health: alcohol lowers HRV in the first hours of sleep, dose by dose"
        public static let illness = "Smarr et al. 2020, Scientific Reports (skin temperature and fever); Mishra et al. 2020, Nature Biomedical Engineering (resting heart rate before symptoms)"
    }

    public static func compute(_ input: RecommendationInputs) -> [Recommendation] {
        var out: [Recommendation] = []

        // 1) Possible illness: skin temperature up together with a raised resting heart rate or lower HRV.
        if let t = input.skinTempDelta, t >= 0.5, (input.rhrZ ?? 0) >= 1 || (input.hrvZ ?? 0) <= -1 {
            var signs = [String(format: "skin temperature %+.1f °C", t)]
            if let z = input.rhrZ, z >= 1 { signs.append("resting heart rate above your normal") }
            if let z = input.hrvZ, z <= -1 { signs.append("HRV below your normal") }
            out.append(.init(kind: .health, title: "Take it easy: your body may be fighting something",
                             detail: "Last night: \(signs.joined(separator: ", ")). These often rise before you feel ill. Skip hard training, drink enough and go to bed early. If you feel unwell, check your temperature with a thermometer.",
                             source: Source.illness))
        }

        // 2) Wake window: the planned wake time ± 15 min (Zdrave's window width), every day including weekends.
        let recentWakes = input.wakeMinutes.filter { $0.key > input.today.adding(days: -14) && $0.key <= input.today }.map(\.value)
        if let center = input.plannedWakeMinute ?? median(recentWakes) {
            let from = round5(center - 15), to = round5(center + 15)
            let spread = sd(recentWakes)
            let base = input.wakeFromSettings ? "your wake time in Settings" : "your usual weekday wake-up"
            let detail: String
            if let spread, spread > 30 {
                detail = "That is \(base). Over the last 14 days your wake time varied by about ±\(Int(spread.rounded())) min. Waking within the same half hour every day, weekends included, keeps your body clock steady; in one study the most irregular sleepers' body clock ran about 2.5 hours later than the most regular ones'."
            } else if let spread {
                detail = "That is \(base). You're already regular (±\(Int(spread.rounded())) min over 14 days); keeping the same half hour on weekends too keeps your body clock steady."
            } else {
                detail = "That is \(base). Waking within the same half hour every day, weekends included, keeps your body clock steady."
            }
            out.append(.init(kind: .wake, title: "Wake up between \(clock(from)) and \(clock(to))", detail: detail, source: Source.regularity))
        }

        // 3) Bedtime from Sleep Need.
        if let bed = input.bedtimeMinute, let need = input.sleepNeedHours {
            let eff = input.sleepEfficiency ?? 0.9
            var detail = "To sleep \(hm(need * 60)) before \(input.plannedWakeMinute.map(clock) ?? "your wake-up"): at your usual \(Int((eff * 100).rounded()))% sleep efficiency that's \(hm(need / eff * 60)) in bed, plus about 15 minutes to fall asleep."
            if let debt = input.debtPerNightHours, debt >= 0.25, let catchUp = input.catchUpHours, catchUp > 0 {
                detail += " It includes \(hm(min(debt, catchUp) * 60)) of catch-up: over the last 14 nights you slept \(hm(debt * 60)) a night less than your baseline."
            }
            out.append(.init(kind: .bedtime, title: "Be in bed around \(clock(bed))", detail: detail, source: Source.sleepNeed))
        }

        // 4) Caffeine cut-off: 9 h before bedtime (the meta-analysis says 8.8 h for a cup of coffee), rounded down to 15 min.
        if let bed = input.bedtimeMinute {
            let cutoff = caffeineCutoff(bedtimeMinute: bed)
            out.append(.init(kind: .caffeine, title: "Last coffee by \(clock(cutoff))",
                             detail: "Caffeine shortened sleep by about 45 minutes on average across 24 studies and made it lighter. For a regular cup of coffee the authors recommend at least 8.8 hours before bed; a strong pre-workout drink needs about 13. Tea and cola count too, at lower doses.",
                             source: Source.caffeine))
        }

        // 5) Training: intensity from Recovery, timing from time-of-day performance and sleep.
        if let r = input.recovery {
            let finishBy = input.bedtimeMinute.map { normalized($0) - 60 }
            let windowEnd = min(20 * 60, finishBy ?? 20 * 60)
            let timing: String = windowEnd > 16 * 60
                ? "If you can choose, \(clock(16 * 60))-\(clock(windowEnd)) is when strength, speed and power tend to peak."
                : "Choose a time that ends at least an hour before bed."
            let finish = finishBy.map { " Finish vigorous training by \(clock($0)), an hour before your bedtime, so it doesn't delay sleep." } ?? ""
            var target = ""
            if let lo = input.targetStrainLow, let hi = input.targetStrainHigh {
                target = " Target strain today: \(Int(lo.rounded()))-\(Int(hi.rounded()))%."
            }
            let rec: Recommendation
            if r >= 67 {
                rec = .init(kind: .training, title: "Good day for a hard workout",
                            detail: "Recovery \(Int(r.rounded())): your overnight signals are better than usual. \(timing)\(finish)\(target)",
                            source: "\(Source.hrvTraining); \(Source.timeOfDay); \(Source.eveningExercise)")
            } else if r > 33 {
                rec = .init(kind: .training, title: "Moderate training fits today",
                            detail: "Recovery \(Int(r.rounded())): about your normal. Keep hard intervals short, or train easy and long. \(timing)\(finish)\(target)",
                            source: "\(Source.hrvTraining); \(Source.timeOfDay); \(Source.eveningExercise)")
            } else {
                rec = .init(kind: .training, title: "Keep it easy or rest today",
                            detail: "Recovery \(Int(r.rounded())): your body is still under strain. A walk or an easy session (zone 1-2) is fine; save hard training for a greener day.\(finish)\(target)",
                            source: "\(Source.hrvTraining); \(Source.eveningExercise)")
            }
            out.append(rec)
        }

        // 6) Alcohol: when recovery or HRV is already down.
        if skipAlcohol(recovery: input.recovery, hrvZ: input.hrvZ) {
            out.append(.init(kind: .alcohol, title: "Skip alcohol tonight",
                             detail: "Your recovery is already below your normal. Even a small amount of alcohol lowers HRV and recovery during the first hours of sleep, and more lowers it more.",
                             source: Source.alcohol))
        }

        // 7) Larger sleep debt: at least 1 h a night (Zdrave's choice, see `largeDebtPerNightHours`).
        if let debt = input.debtPerNightHours, debt >= RecommendationEngine.largeDebtPerNightHours {
            out.append(.init(kind: .debt, title: "You're \(hm(debt * 60)) a night short on sleep",
                             detail: "That's your average over the last 14 nights, against your baseline. Go to bed 30-60 minutes earlier for the next few nights rather than one long lie-in: in the study behind this, 1 h of such debt took about four days of longer sleep to recover, and a late lie-in shifts your wake time.",
                             source: Source.sleepNeed))
        }
        return out
    }

    // MARK: Shared rules (the Today card and the notifications use the same ones)

    /// Sleep debt per night from which Zdrave suggests earlier bedtimes. 1 h is Zdrave's choice: it is the amount
    /// Kitamura et al. 2016 report recovery for (1 h of potential sleep debt took about four days to recover).
    public static let largeDebtPerNightHours = 1.0

    /// Last coffee: 9 h before bedtime (the meta-analysis says 8.8 h for a cup of coffee), rounded down to 15 min.
    /// Minutes after midnight of the evening's day; can be negative only for very early bedtimes.
    public static func caffeineCutoff(bedtimeMinute: Double) -> Double {
        floor((normalized(bedtimeMinute) - 9 * 60) / 15) * 15
    }

    /// Advise against alcohol when Recovery (≤ 50) or HRV (z ≤ −1) is already below the person's normal.
    public static func skipAlcohol(recovery: Double?, hrvZ: Double?) -> Bool {
        (recovery ?? 100) <= 50 || (hrvZ ?? 0) <= -1
    }

    // MARK: Helpers

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    static func sd(_ xs: [Double]) -> Double? {
        guard xs.count >= 5 else { return nil }
        let m = xs.reduce(0, +) / Double(xs.count)
        return (xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(xs.count - 1)).squareRoot()
    }

    static func round5(_ m: Double) -> Double { (m / 5).rounded() * 5 }

    /// Bedtimes after midnight (e.g. 0:30 = 30) are treated as the same evening: 24:30 = 1470.
    static func normalized(_ minuteOfDay: Double) -> Double { minuteOfDay < 12 * 60 ? minuteOfDay + 1440 : minuteOfDay }

    public static func clock(_ minuteOfDay: Double) -> String {
        let m = (Int(minuteOfDay.rounded()) % 1440 + 1440) % 1440
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    static func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? "\(m) min" : String(format: "%d h %02d min", m / 60, m % 60)
    }
}
