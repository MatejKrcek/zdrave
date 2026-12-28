import Foundation

/// The morning "how did you sleep" notification: when to send it and what it says.
///
/// iOS has no "the user woke up" event. The app asks this engine every time it gets to run: a HealthKit background
/// wake (the iPhone records the first steps of the day), the background app refresh, or a sync while the app is open.
/// The engine is pure, so it is unit-tested; the app only gathers the inputs and posts the result.
///
/// Every number in the text is one Zdrave already shows (sleep score, time asleep, % of sleep need, sleep debt,
/// Recovery). The only rules here are about timing, and they are Zdrave's own choices:
/// - one notification per wake day;
/// - only for today's main night, and only after it has ended;
/// - not before 04:00 local time (a tracker can sync half a night when you get up at 3 a.m.);
/// - not more than `maxAgeHours` after waking: a "how you slept" report in the afternoon is noise;
/// - while the app is open the night is only marked as seen: the user is already looking at it.
public enum MorningReportEngine {
    /// Last night, as stored and scored by the app.
    public struct Night: Sendable, Equatable {
        /// Civil day the night ended on ("2026-11-17").
        public var wakeDay: String
        public var end: Date
        /// Local clock time of falling asleep and of waking, in minutes after midnight.
        public var bedMinuteOfDay: Double
        public var wakeMinuteOfDay: Double
        public var minutesAsleep: Int
        /// Sleep score 0-100; nil while it is calibrating or lacks data.
        public var sleepScore: Double?
        /// Sleep slept as a share of the sleep needed, in percent.
        public var needPercent: Int?
        /// Sleep debt in hours per night (average over the last 14 nights).
        public var debtPerNightHours: Double?
        /// Recovery 1-99; nil while it is calibrating or lacks data.
        public var recovery: Double?

        public init(wakeDay: String, end: Date, bedMinuteOfDay: Double, wakeMinuteOfDay: Double, minutesAsleep: Int,
                    sleepScore: Double? = nil, needPercent: Int? = nil, debtPerNightHours: Double? = nil, recovery: Double? = nil) {
            self.wakeDay = wakeDay
            self.end = end
            self.bedMinuteOfDay = bedMinuteOfDay
            self.wakeMinuteOfDay = wakeMinuteOfDay
            self.minutesAsleep = minutesAsleep
            self.sleepScore = sleepScore
            self.needPercent = needPercent
            self.debtPerNightHours = debtPerNightHours
            self.recovery = recovery
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Post the notification, then remember the wake day.
        case send
        /// Last night is ready, but the user asked not to be told before a set time: schedule it for that time
        /// (minutes after midnight), then remember the wake day.
        case schedule(atMinuteOfDay: Double)
        /// Remember the wake day without a notification (the app is open, or the report would be stale).
        case skip
        /// No finished night for today yet: try again on the next wake.
        case wait
        /// Already handled today, or turned off.
        case done
    }

    /// No report before 04:00 local time.
    public static let earliestMinuteOfDay = 4.0 * 60
    /// Background wakes stop trying after 16:00 local time.
    public static let latestTryMinuteOfDay = 16.0 * 60
    /// The report is skipped when the night ended longer ago than this.
    public static let maxAgeHours = 6.0
    /// Least time between two background attempts (each one is a Google sync).
    public static let minMinutesBetweenTries = 20.0

    /// `notBefore`: the user's "not before" time (minutes after midnight); nil = as soon as the night is ready.
    public static func decide(night: Night?, today: String, now: Date, localMinuteOfDay: Double,
                              handledWakeDay: String?, enabled: Bool, appIsOpen: Bool, notBefore: Double? = nil) -> Decision {
        guard enabled, handledWakeDay != today else { return .done }
        guard localMinuteOfDay >= earliestMinuteOfDay,
              let night, night.wakeDay == today, night.end <= now else { return .wait }
        if appIsOpen || now.timeIntervalSince(night.end) > maxAgeHours * 3600 { return .skip }
        if let notBefore, localMinuteOfDay < notBefore { return .schedule(atMinuteOfDay: notBefore) }
        return .send
    }

    /// Cheap check before a background wake starts a full sync: is this morning's report still owed?
    public static func shouldTry(today: String, now: Date, localMinuteOfDay: Double, handledWakeDay: String?,
                                 enabled: Bool, lastTry: Date?) -> Bool {
        guard enabled, handledWakeDay != today,
              (earliestMinuteOfDay..<latestTryMinuteOfDay).contains(localMinuteOfDay) else { return false }
        guard let lastTry else { return true }
        return now.timeIntervalSince(lastTry) >= minMinutesBetweenTries * 60
    }

    /// Notification text, e.g. "Sleep 82 · 7h 24m asleep" / "23:51 → 7:15 · 92% of your sleep need. Sleep debt 0h 35m a night. Recovery 64."
    public static func content(_ n: Night) -> (title: String, body: String) {
        let asleep = hm(Double(n.minutesAsleep))
        let title = n.sleepScore.map { "Sleep \(Int($0.rounded())) · \(asleep) asleep" } ?? "You slept \(asleep)"

        var first = "\(clock(n.bedMinuteOfDay)) → \(clock(n.wakeMinuteOfDay))"
        if let p = n.needPercent { first += " · \(p)% of your sleep need" }
        var sentences = [first]
        if let debt = n.debtPerNightHours {
            let minutes = (debt * 60).rounded()
            sentences.append(minutes >= 1 ? "Sleep debt \(hm(minutes)) a night" : "No sleep debt")
        }
        if let r = n.recovery { sentences.append("Recovery \(Int(r.rounded()))") }
        return (title, sentences.joined(separator: ". ") + ".")
    }

    /// "7h 05m", the same format the app uses.
    static func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return "\(m / 60)h \(String(format: "%02d", abs(m % 60)))m"
    }

    /// "7:05" from minutes after midnight.
    static func clock(_ minuteOfDay: Double) -> String {
        let m = (Int(minuteOfDay.rounded()) % 1440 + 1440) % 1440
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}
