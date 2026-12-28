import Foundation
import Testing
@testable import ZdraveScoring

@Suite struct MorningReportTests {
    private let woke = ISO8601DateFormatter().date(from: "2026-11-17T07:05:00Z")!
    private var night: MorningReportEngine.Night {
        .init(wakeDay: "2026-11-17", end: woke, bedMinuteOfDay: 23 * 60 + 41, wakeMinuteOfDay: 7 * 60 + 5,
              minutesAsleep: 444, sleepScore: 81.6, needPercent: 92, debtPerNightHours: 35.0 / 60, recovery: 64.2)
    }

    private func decide(_ night: MorningReportEngine.Night?, minutesAfterWake: Double = 30, minuteOfDay: Double = 7 * 60 + 35,
                        handled: String? = nil, enabled: Bool = true, appIsOpen: Bool = false) -> MorningReportEngine.Decision {
        MorningReportEngine.decide(night: night, today: "2026-11-17", now: woke.addingTimeInterval(minutesAfterWake * 60),
                                   localMinuteOfDay: minuteOfDay, handledWakeDay: handled, enabled: enabled, appIsOpen: appIsOpen)
    }

    @Test func sendsOnceForTodaysFinishedNight() {
        #expect(decide(night) == .send)
        #expect(decide(night, handled: "2026-11-17") == .done)
        #expect(decide(night, handled: "2026-11-16") == .send)
    }

    @Test func waitsUntilTodaysNightIsThere() {
        #expect(decide(nil) == .wait)
        var yesterday = night
        yesterday.wakeDay = "2026-11-16"
        #expect(decide(yesterday) == .wait)
        // A night that hasn't ended yet (the tracker synced while still asleep).
        #expect(decide(night, minutesAfterWake: -10) == .wait)
        // Before 04:00: a half night synced at 3 a.m. must not be reported as the whole night.
        #expect(decide(night, minuteOfDay: 3 * 60 + 10) == .wait)
    }

    @Test func skipsWhenAppIsOpenOrReportIsStale() {
        #expect(decide(night, appIsOpen: true) == .skip)
        #expect(decide(night, minutesAfterWake: 6 * 60 + 1) == .skip)
        #expect(decide(night, minutesAfterWake: 6 * 60) == .send)
    }

    @Test func notBeforeTimeSchedulesInsteadOfSending() {
        func decide(minuteOfDay: Double, notBefore: Double?) -> MorningReportEngine.Decision {
            MorningReportEngine.decide(night: night, today: "2026-11-17", now: woke.addingTimeInterval(30 * 60),
                                       localMinuteOfDay: minuteOfDay, handledWakeDay: nil, enabled: true, appIsOpen: false,
                                       notBefore: notBefore)
        }
        #expect(decide(minuteOfDay: 7 * 60 + 35, notBefore: 8 * 60) == .schedule(atMinuteOfDay: 8 * 60))
        #expect(decide(minuteOfDay: 8 * 60 + 5, notBefore: 8 * 60) == .send)
        #expect(decide(minuteOfDay: 7 * 60 + 35, notBefore: nil) == .send)
        // Still nothing before 04:00, whatever the setting.
        #expect(decide(minuteOfDay: 3 * 60, notBefore: 2 * 60) == .wait)
    }

    @Test func turnedOffMeansNothing() {
        #expect(decide(night, enabled: false) == .done)
        #expect(!MorningReportEngine.shouldTry(today: "2026-11-17", now: woke, localMinuteOfDay: 8 * 60,
                                               handledWakeDay: nil, enabled: false, lastTry: nil))
    }

    @Test func backgroundTriesAreThrottledAndOnlyInTheMorningWindow() {
        func shouldTry(_ minuteOfDay: Double, handled: String? = nil, lastTryMinutesAgo: Double? = nil) -> Bool {
            MorningReportEngine.shouldTry(today: "2026-11-17", now: woke, localMinuteOfDay: minuteOfDay, handledWakeDay: handled,
                                          enabled: true, lastTry: lastTryMinutesAgo.map { woke.addingTimeInterval(-$0 * 60) })
        }
        #expect(shouldTry(8 * 60))
        #expect(!shouldTry(3 * 60 + 59))
        #expect(!shouldTry(16 * 60))
        #expect(!shouldTry(8 * 60, handled: "2026-11-17"))
        #expect(!shouldTry(8 * 60, lastTryMinutesAgo: 10))
        #expect(shouldTry(8 * 60, lastTryMinutesAgo: 20))
    }

    @Test func textUsesStoredNumbers() {
        let text = MorningReportEngine.content(night)
        #expect(text.title == "Sleep 82 · 7h 24m asleep")
        #expect(text.body == "23:41 → 7:05 · 92% of your sleep need. Sleep debt 0h 35m a night. Recovery 64.")
    }

    @Test func textLeavesOutWhatIsMissing() {
        let bare = MorningReportEngine.Night(wakeDay: "2026-11-17", end: woke, bedMinuteOfDay: 0, wakeMinuteOfDay: 6 * 60 + 30,
                                             minutesAsleep: 375, debtPerNightHours: 0)
        let text = MorningReportEngine.content(bare)
        #expect(text.title == "You slept 6h 15m")
        #expect(text.body == "0:00 → 6:30. No sleep debt.")
    }
}
