import Foundation
import Testing
@testable import ZdraveScoring

@Suite struct NotificationPlannerTests {
    private let tonight = NotificationPlanner.Tonight(bedtimeMinute: 23 * 60 + 10, wakeMinute: 7 * 60 + 15, needHours: 8 + 5.0 / 60,
                                                      debtPerNightHours: 1.25, recovery: 42, hrvZ: -0.4)

    private func all() -> NotificationSettings {
        var s = NotificationSettings()
        s.caffeine = true
        s.eveningPlan = true
        return s
    }

    @Test func defaultsAreMorningAndBedtimeOnly() {
        let s = NotificationSettings()
        #expect(s.morningReport && s.bedtimeReminder && !s.caffeine && !s.eveningPlan)
        #expect(NotificationPlanner.plan(tonight, settings: s).map(\.kind) == [.bedtime])
    }

    @Test func timesFollowTonightsBedtime() {
        let plan = Dictionary(uniqueKeysWithValues: NotificationPlanner.plan(tonight, settings: all()).map { ($0.kind, $0) })
        // 23:10 − 9 h = 14:10, rounded down to the quarter hour → 14:00 (the Today card's rule).
        #expect(plan[.caffeine]?.minute == Double(14 * 60))
        #expect(plan[.eveningPlan]?.minute == Double(19 * 60))
        #expect(plan[.bedtime]?.minute == Double(22 * 60 + 40))
    }

    @Test func bedtimeAfterMidnightStaysTheSameEvening() {
        var late = tonight
        late.bedtimeMinute = 30 // 0:30
        let plan = Dictionary(uniqueKeysWithValues: NotificationPlanner.plan(late, settings: all()).map { ($0.kind, $0) })
        #expect(plan[.bedtime]?.minute == Double(1440))              // 0:00, after midnight
        #expect(plan[.caffeine]?.minute == Double(15 * 60 + 30))     // 0:30 − 9 h = 15:30
        #expect(plan[.bedtime]?.body.hasPrefix("Be in bed by 0:30") == true)
    }

    @Test func eveningPlanTextUsesTheCardsRules() {
        let evening = NotificationPlanner.plan(tonight, settings: all()).first { $0.kind == .eveningPlan }
        #expect(evening?.title == "Tonight: in bed around 23:10")
        #expect(evening?.body == "That gives 8 h 05 min of sleep before 7:15. Skip alcohol tonight: Recovery 42 is below your normal. You've slept 1 h 15 min a night less than you need over the last 2 weeks: go to bed 30-60 min earlier for a few nights.")
    }

    @Test func eveningPlanLeavesOutAdviceThatDoesNotApply() {
        var good = tonight
        good.recovery = 80
        good.debtPerNightHours = 0.5
        let evening = NotificationPlanner.plan(good, settings: all()).first { $0.kind == .eveningPlan }
        #expect(evening?.body == "That gives 8 h 05 min of sleep before 7:15.")
        // A day planned ahead has no Recovery yet: no alcohol advice either way.
        var ahead = tonight
        ahead.recovery = nil
        ahead.hrvZ = nil
        #expect(NotificationPlanner.plan(ahead, settings: all()).first { $0.kind == .eveningPlan }?.body.contains("alcohol") == false)
    }

    @Test func eveningPlanAfterTheBedtimeReminderIsDropped() {
        var s = all()
        s.eveningPlanAt = 22 * 60 + 45 // after 22:40, when the bedtime reminder goes off
        #expect(!NotificationPlanner.plan(tonight, settings: s).contains { $0.kind == .eveningPlan })
    }

    @Test func bedtimeReminderText() {
        var s = NotificationSettings()
        let bed = NotificationPlanner.plan(tonight, settings: s).first!
        #expect(bed.title == "Bed in 30 min")
        #expect(bed.body == "Be in bed by 23:10. That gives 8 h 05 min of sleep before 7:15.")
        s.bedtimeLeadMinutes = 0
        #expect(NotificationPlanner.plan(tonight, settings: s).first?.title == "Time for bed")
    }

    @Test func olderSavedSettingsDecodeWithDefaults() throws {
        let decoded = try JSONDecoder().decode(NotificationSettings.self, from: Data(#"{"caffeine":true}"#.utf8))
        var expected = NotificationSettings()
        expected.caffeine = true
        #expect(decoded == expected)
    }
}
