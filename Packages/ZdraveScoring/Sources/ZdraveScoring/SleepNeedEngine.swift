import Foundation

/// The main sleep that ended on a wake day, plus that day's naps.
public struct SleepNight: Codable, Sendable, Equatable {
    public var asleepMin: Double
    public var inBedMin: Double
    public var deepMin: Double?
    public var remMin: Double?
    public var hasStages: Bool
    /// Local wake time, minutes after midnight (from the session's own UTC offset).
    public var wakeMinuteOfDay: Int?
    /// Minutes asleep in the other (nap) sessions of the same wake day.
    public var napMin: Double

    public init(asleepMin: Double, inBedMin: Double, deepMin: Double? = nil, remMin: Double? = nil,
                hasStages: Bool = false, wakeMinuteOfDay: Int? = nil, napMin: Double = 0) {
        self.asleepMin = asleepMin
        self.inBedMin = inBedMin
        self.deepMin = deepMin
        self.remMin = remMin
        self.hasStages = hasStages
        self.wakeMinuteOfDay = wakeMinuteOfDay
        self.napMin = napMin
    }

    public var efficiency: Double? { inBedMin > 0 ? asleepMin / inBedMin : nil }
}

/// Minutes in Fitbit's moderate / vigorous / peak heart-rate zones for one day (the widget's strain input).
public struct ZoneMinutes: Codable, Sendable, Equatable {
    public var moderate: Double
    public var vigorous: Double
    public var peak: Double

    public init(moderate: Double = 0, vigorous: Double = 0, peak: Double = 0) {
        self.moderate = moderate
        self.vigorous = vigorous
        self.peak = peak
    }
}

public struct SleepNeedInputs: Sendable {
    public var today: CivilDay
    public var nights: [CivilDay: SleepNight]
    /// Nightly skin temperature minus its baseline (°C), per wake day. Only raises a hint; it does not change the need.
    public var skinTempDelta: [CivilDay: Double]
    public var ageYears: Double?
    public var sleepGoalHours: Double?
    public var wakeTimeMinutes: Int?
    /// Most sleep debt to add to one night (user setting). nil = `config.sleepNeed.catchUpDefaultMin`.
    public var catchUpMaxHours: Double?

    public init(today: CivilDay, nights: [CivilDay: SleepNight], skinTempDelta: [CivilDay: Double] = [:],
                ageYears: Double? = nil, sleepGoalHours: Double? = nil, wakeTimeMinutes: Int? = nil,
                catchUpMaxHours: Double? = nil) {
        self.today = today
        self.nights = nights
        self.skinTempDelta = skinTempDelta
        self.ageYears = ageYears
        self.sleepGoalHours = sleepGoalHours
        self.wakeTimeMinutes = wakeTimeMinutes
        self.catchUpMaxHours = catchUpMaxHours
    }
}

public struct SleepNeedResult: Codable, Sendable, Equatable {
    public struct Baseline: Codable, Sendable, Equatable {
        public var hours: Double
        /// The National Sleep Foundation's recommended midpoint for the user's age (used when no goal is set).
        public var ageHours: Double
        /// Median sleep on free weekend nights. Shown for information only; it does not set the baseline,
        /// because weekend sleep includes catch-up from the week.
        public var observedHours: Double?
        public var freeNights: Int
        public var fromGoal: Bool
    }

    public struct Fulfillment: Codable, Sendable, Equatable {
        public var percent: Int
        public var asleepHours: Double
        public var needHours: Double
        public var nightDay: CivilDay
    }

    public struct Bedtime: Codable, Sendable, Equatable {
        public var bedMinuteOfDay: Double
        public var wakeMinuteOfDay: Double
        public var sleepEfficiency: Double
        public var wakeFromSettings: Bool
    }

    public var needTonightHours: Double
    /// Sleep debt, in hours PER NIGHT: how much less than the base need you slept on average over the last
    /// `debtWindowNights` nights that have data (naps count). Never below zero.
    public var debtPerNightHours: Double
    /// Nights with sleep data in the debt window.
    public var debtNights: Int
    public var baseline: Baseline
    /// Part of the debt added to tonight's need (capped by the catch-up setting).
    public var debtTermHours: Double
    /// Naps already taken today, subtracted from tonight's need.
    public var napCreditHours: Double
    public var fulfillment: Fulfillment?
    public var bedtime: Bedtime
    public var calibrating: Bool
    public var nightsInHistory: Int
    /// Need for the night starting on the evening of each day (debt reconstruction), for history charts.
    public var needByDay: [String: Double]
    /// Need without the catch-up term (what debt and the sleep bank are measured against).
    public var baseNeedByDay: [String: Double]
    public var breakdown: ScoreResult
    /// Skin temperature above baseline by at least `sickTempDeltaC` (a hint only). Optional so older stored results decode.
    public var skinTempDeltaC: Double?
    public var illnessHint: Bool?
    public var catchUpMaxHours: Double?
}

/// Sleep Need, Sleep Debt, fulfillment and bedtime. Deliberately simple: every number is either sourced or a user setting.
///
///     base    = sleep goal from Settings, else the middle of the National Sleep Foundation's recommended range
///               for the age (Hirshkowitz et al. 2015, Sleep Health, doi:10.1016/j.sleh.2014.12.010: adults 7-9 h → 8 h,
///               older adults 7-8 h → 7.5 h, teenagers 8-10 h → 9 h). The NSF gives ranges only; taking the middle is
///               Zdrave's choice, and the sleep goal setting replaces it.
///     debt    = average of (base − sleep incl. naps) over the last 14 nights that have data, never below zero,
///               in hours per night. This is the "potential sleep debt" of Kitamura et al. 2016 (Scientific Reports
///               6:35812): optimal minus habitual nightly sleep, with habitual sleep measured over about two weeks.
///               In that study 1 h of it took about four days of extended sleep to recover.
///     need    = base + min(debt per night, catch-up setting) − today's naps
///     bedtime = wake − need ÷ median sleep efficiency − 15 min to fall asleep
///
/// Changed on 2026-12-28: debt used to be a running SUM of nightly shortfalls over 14 nights. With the 8 h base,
/// someone sleeping 7 h 25 min a night always showed 7-8 h of debt (14 × 35 min), and two long nights barely moved
/// it. Kitamura's potential sleep debt is a per-night difference, not a sum.
///
/// Removed on 2026-11-15 from the older widget model, because nothing published supports them and they inflated the need
/// for everyone (someone sleeping exactly 8 h a night was told to sleep 8.7-9.7 h):
/// - a logistic "strain" bonus of up to 77 min (acute exercise changes the next night's sleep only slightly:
///   Kredlow et al. 2015, J Behav Med, doi:10.1007/s10865-015-9617-6);
/// - an HRV / resting-HR "stress" term of −18 to +36 min;
/// - the 0.92 nightly debt decay with half-rate repayment (it multiplied every small shortfall by ~12);
/// - a ±15 % deep + REM adjustment of fulfillment (consumer stage detection is too noisy for that);
/// - +30 min for a skin-temperature rise (now a hint only).
public enum SleepNeedEngine {
    public static let metric = "sleepNeed"

    /// Middle of the National Sleep Foundation's recommended range (Hirshkowitz et al. 2015). The middle is our choice.
    public static func recommendedHours(age: Double?) -> Double {
        guard let age else { return 8.0 }
        if age < 18 { return 9.0 }   // teenagers 14-17: 8-10 h
        if age >= 65 { return 7.5 }  // older adults: 7-8 h (the 65 cut-off is from the NSF chart; not re-verified 2026-11-15)
        return 8.0                   // young adults and adults: 7-9 h
    }

    public static func compute(_ input: SleepNeedInputs, config: ScoringConfig) -> SleepNeedResult {
        let c = config.sleepNeed
        let today = input.today
        func daysAgo(_ n: Int) -> CivilDay { today.adding(days: -n) }

        // Baseline
        let recommended = recommendedHours(age: input.ageYears)
        let B = input.sleepGoalHours ?? recommended
        let historyFrom = daysAgo(c.historyDays)
        // Every window ends today: a past day (browsable in the Sleep tab) must not see later nights.
        let free = input.nights.filter { day, n in
            day >= historyFrom && day <= today && day.isWeekend && n.asleepMin >= 180
        }.map { $0.value.asleepMin / 60 }
        let observed = free.count >= 4 ? BaselineEngine.median(free) : nil
        let catchUpMax = max(input.catchUpMaxHours ?? c.catchUpDefaultMin / 60, 0)
        func naps(_ k: CivilDay) -> Double { (input.nights[k]?.napMin ?? 0) / 60 }

        // Debt: the average nightly shortfall against the base need. The night that ends on the morning of wake day w
        // is measured against the base minus the naps of day w − 1 (they come before it). Nights without data are
        // skipped, not counted as zero sleep.
        func shortfall(_ w: CivilDay) -> Double? {
            guard let night = input.nights[w], night.asleepMin > 0 else { return nil }
            return max(B - naps(w.adding(days: -1)), 0) - night.asleepMin / 60
        }
        /// Debt known on the evening of day `d`: the window ends with the night that ended that morning.
        func debt(asOf d: CivilDay) -> (perNight: Double, nights: Int) {
            let s = (0..<c.debtWindowNights).compactMap { shortfall(d.adding(days: -$0)) }
            guard !s.isEmpty else { return (0, 0) }
            return (max(s.reduce(0, +) / Double(s.count), 0), s.count)
        }
        var needByDay: [String: Double] = [:]
        var baseNeedByDay: [String: Double] = [:]
        for i in stride(from: c.debtWindowNights, through: 1, by: -1) {
            let k = daysAgo(i)
            let base = max(B - naps(k), 0)
            baseNeedByDay[k.description] = base
            needByDay[k.description] = base + min(debt(asOf: k).perNight, catchUpMax)
        }

        // Tonight
        let (debtNow, debtNights) = debt(asOf: today)
        let debtTerm = min(debtNow, catchUpMax)
        let napH = naps(today)
        let needTonight = max(B + debtTerm - napH, 0)
        let tempDelta = input.skinTempDelta[today] ?? input.skinTempDelta[daysAgo(1)]
        let illness = (tempDelta ?? 0) >= c.sickTempDeltaC

        // Fulfillment of last night vs. the need set the evening before
        let nightKey = input.nights[today] != nil ? today : daysAgo(1)
        var fulfillment: SleepNeedResult.Fulfillment?
        if let night = input.nights[nightKey], let needPrev = needByDay[nightKey.adding(days: -1).description], needPrev > 0 {
            let tst = night.asleepMin / 60
            fulfillment = .init(percent: Int(jsRound(100 * tst / needPrev)), asleepHours: tst, needHours: needPrev,
                                nightDay: nightKey)
        }

        // Bedtime: time in bed needed for tonight's sleep at the usual efficiency, plus time to fall asleep.
        let last30 = daysAgo(30)
        let effs = input.nights.filter { $0.key >= last30 && $0.key <= today && $0.value.efficiency != nil && $0.value.asleepMin >= 180 }
            .compactMap { $0.value.efficiency }
        let se = effs.count >= 5 ? BaselineEngine.median(effs)! : 0.90
        let weekdayWakes = input.nights.filter { day, n in
            day >= last30 && day <= today && (2...6).contains(day.weekday) && n.wakeMinuteOfDay != nil && n.asleepMin >= 180
        }.map { Double($0.value.wakeMinuteOfDay!) }
        let wake = input.wakeTimeMinutes.map(Double.init)
            ?? (weekdayWakes.count >= 5 ? BaselineEngine.median(weekdayWakes)! : 390)
        let bedExact = wake - (needTonight / se) * 60 - c.sleepLatencyMin
        let bedRounded = (bedExact / 5).rounded() * 5
        let bed = (bedRounded.truncatingRemainder(dividingBy: 1440) + 1440).truncatingRemainder(dividingBy: 1440)

        let nightsInWindow = debtNights
        let nightsInHistory = input.nights.keys.filter { $0 >= historyFrom && $0 <= today }.count
        let calibrating = nightsInWindow < c.debtWindowNights / 2

        let breakdown = ScoreResult(
            metric: metric, value: needTonight * 60, state: calibrating ? .calibrating : .ok, band: .neutral,
            formula: "Need = base + min(sleep debt per night, \(Int((catchUpMax * 60).rounded())) min) − naps today",
            terms: [
                Term(key: "baseline", name: input.sleepGoalHours != nil ? "Your sleep goal" : "Recommended for your age",
                     value: B * 60, unit: "min", weight: 1, points: B * 60),
                Term(key: "debt", name: "Sleep debt catch-up", value: debtTerm * 60, unit: "min", weight: 1, points: debtTerm * 60),
                Term(key: "naps", name: "Naps today", value: -napH * 60, unit: "min", weight: 1, points: -napH * 60, inverted: true),
            ],
            calibrationProgress: min(Double(nightsInWindow) / Double(c.debtWindowNights), 1),
            notes: calibrating ? ["Calibrating: sleep debt needs at least \(c.debtWindowNights / 2) of the last \(c.debtWindowNights) nights."] : []
        )

        return SleepNeedResult(
            needTonightHours: needTonight, debtPerNightHours: debtNow, debtNights: debtNights,
            baseline: .init(hours: B, ageHours: recommended, observedHours: observed, freeNights: free.count,
                            fromGoal: input.sleepGoalHours != nil),
            debtTermHours: debtTerm, napCreditHours: napH,
            fulfillment: fulfillment,
            bedtime: .init(bedMinuteOfDay: bed, wakeMinuteOfDay: wake, sleepEfficiency: se,
                           wakeFromSettings: input.wakeTimeMinutes != nil),
            calibrating: calibrating, nightsInHistory: nightsInHistory, needByDay: needByDay,
            baseNeedByDay: baseNeedByDay, breakdown: breakdown,
            skinTempDeltaC: tempDelta, illnessHint: illness, catchUpMaxHours: catchUpMax
        )
    }
}

/// JavaScript `Math.round`: .5 rounds toward +infinity (-2.5 -> -2), unlike Swift's `.rounded()`.
public func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
