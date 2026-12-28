import Foundation

/// Which notifications the user wants, and when. Stored in `UserSettings.notifications`.
public struct NotificationSettings: Codable, Sendable, Equatable {
    /// Morning: last night's sleep, sent after waking (`MorningReportEngine`).
    public var morningReport = true
    /// The morning report never arrives before this time (minutes after midnight); nil = as soon as the night is in.
    public var morningNotBefore: Int?
    /// Afternoon: "last coffee now", at the cut-off for tonight's bedtime.
    public var caffeine = false
    /// Evening: tonight's bedtime, plus alcohol and sleep-debt advice when they apply, at a set time.
    public var eveningPlan = false
    public var eveningPlanAt = 19 * 60
    /// Evening: a reminder a set number of minutes before the recommended bedtime.
    public var bedtimeReminder = true
    public var bedtimeLeadMinutes = 30

    public init() {}

    /// Every key is optional, so settings saved by an older version still decode (missing keys keep the defaults).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationSettings()
        morningReport = try c.decodeIfPresent(Bool.self, forKey: .morningReport) ?? d.morningReport
        morningNotBefore = try c.decodeIfPresent(Int.self, forKey: .morningNotBefore)
        caffeine = try c.decodeIfPresent(Bool.self, forKey: .caffeine) ?? d.caffeine
        eveningPlan = try c.decodeIfPresent(Bool.self, forKey: .eveningPlan) ?? d.eveningPlan
        eveningPlanAt = try c.decodeIfPresent(Int.self, forKey: .eveningPlanAt) ?? d.eveningPlanAt
        bedtimeReminder = try c.decodeIfPresent(Bool.self, forKey: .bedtimeReminder) ?? d.bedtimeReminder
        bedtimeLeadMinutes = try c.decodeIfPresent(Int.self, forKey: .bedtimeLeadMinutes) ?? d.bedtimeLeadMinutes
    }

    public var anyScheduled: Bool { caffeine || eveningPlan || bedtimeReminder }
}

/// The afternoon and evening notifications for one day: when each one goes off and what it says.
///
/// They can be scheduled ahead, because everything they need is known in the morning: tonight's recommended bedtime
/// (Sleep Need), Recovery and HRV. The rules are the Today card's (`RecommendationEngine`), so a notification never
/// says something the app doesn't. Pure, so it is unit-tested.
public enum NotificationPlanner {
    /// What is known about tonight.
    public struct Tonight: Sendable, Equatable {
        /// Recommended bedtime, minutes after midnight (0:30 = 30 means after midnight).
        public var bedtimeMinute: Double
        public var wakeMinute: Double?
        public var needHours: Double?
        /// Sleep debt in hours per night (average over the last 14 nights).
        public var debtPerNightHours: Double?
        /// Today's Recovery and HRV z-score; nil for a day planned ahead, before its own night is in.
        public var recovery: Double?
        public var hrvZ: Double?

        public init(bedtimeMinute: Double, wakeMinute: Double? = nil, needHours: Double? = nil, debtPerNightHours: Double? = nil,
                    recovery: Double? = nil, hrvZ: Double? = nil) {
            self.bedtimeMinute = bedtimeMinute
            self.wakeMinute = wakeMinute
            self.needHours = needHours
            self.debtPerNightHours = debtPerNightHours
            self.recovery = recovery
            self.hrvZ = hrvZ
        }
    }

    public struct Planned: Sendable, Equatable {
        public enum Kind: String, Sendable, CaseIterable { case caffeine, eveningPlan, bedtime }
        public var kind: Kind
        /// Minutes after the start of the day; 1440 and more means after midnight.
        public var minute: Double
        public var title: String
        public var body: String
    }

    public static func plan(_ t: Tonight, settings s: NotificationSettings) -> [Planned] {
        let bed = RecommendationEngine.normalized(t.bedtimeMinute)
        let bedClock = RecommendationEngine.clock(t.bedtimeMinute)
        var out: [Planned] = []

        if s.caffeine {
            out.append(.init(kind: .caffeine, minute: RecommendationEngine.caffeineCutoff(bedtimeMinute: t.bedtimeMinute),
                             title: "Last coffee now",
                             body: "Tonight's bedtime is around \(bedClock). Caffeine closer than about 9 hours to bed shortens and lightens sleep."))
        }
        // The evening plan only makes sense before the bedtime reminder would go off.
        if s.eveningPlan, Double(s.eveningPlanAt) < bed - Double(max(s.bedtimeLeadMinutes, 0)) {
            var sentences: [String] = []
            if let sleep = sleepSentence(t) { sentences.append(sleep) }
            if (t.recovery != nil || t.hrvZ != nil), RecommendationEngine.skipAlcohol(recovery: t.recovery, hrvZ: t.hrvZ) {
                let why = t.recovery.map { "Recovery \(Int($0.rounded())) is below your normal" } ?? "your HRV is below your normal"
                sentences.append("Skip alcohol tonight: \(why)")
            }
            if let debt = t.debtPerNightHours, debt >= RecommendationEngine.largeDebtPerNightHours {
                sentences.append("You've slept \(RecommendationEngine.hm(debt * 60)) a night less than you need over the last 2 weeks: go to bed 30-60 min earlier for a few nights")
            }
            out.append(.init(kind: .eveningPlan, minute: Double(s.eveningPlanAt), title: "Tonight: in bed around \(bedClock)",
                             body: sentences.isEmpty ? "That's your recommended bedtime." : sentences.joined(separator: ". ") + "."))
        }
        if s.bedtimeReminder {
            let lead = max(s.bedtimeLeadMinutes, 0)
            out.append(.init(kind: .bedtime, minute: bed - Double(lead),
                             title: lead > 0 ? "Bed in \(lead) min" : "Time for bed",
                             body: "Be in bed by \(bedClock)" + (sleepSentence(t).map { ". " + $0 } ?? "") + "."))
        }
        return out
    }

    /// "That gives 8 h 05 min of sleep before 7:15"
    static func sleepSentence(_ t: Tonight) -> String? {
        guard let need = t.needHours else { return nil }
        let before = t.wakeMinute.map { " before \(RecommendationEngine.clock($0))" } ?? ""
        return "That gives \(RecommendationEngine.hm(need * 60)) of sleep\(before)"
    }
}
