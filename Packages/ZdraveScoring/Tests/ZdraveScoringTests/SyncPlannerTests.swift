import Foundation
import Testing
@testable import ZdraveScoring

@Suite struct SyncPlannerTests {
    private let now = ISO8601DateFormatter().date(from: "2026-11-17T09:00:00Z")!
    private func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    @Test func neverSyncedOrForcedAlwaysFetches() {
        #expect(SyncPlanner.shouldFetch(lastSuccess: nil, hasToday: true, now: now))
        #expect(SyncPlanner.shouldFetch(lastSuccess: ago(1), hasToday: true, now: now, force: true))
    }

    @Test func secondOpenWithinFifteenMinutesFetchesNothing() {
        #expect(!SyncPlanner.shouldFetch(lastSuccess: ago(10), hasToday: nil, now: now))
        #expect(!SyncPlanner.shouldFetch(lastSuccess: ago(10), hasToday: false, now: now))
        #expect(SyncPlanner.shouldFetch(lastSuccess: ago(15), hasToday: nil, now: now))
    }

    @Test func storedDailyValuesAreRefreshedEveryThreeHours() {
        #expect(!SyncPlanner.shouldFetch(lastSuccess: ago(60), hasToday: true, now: now))
        #expect(!SyncPlanner.shouldFetch(lastSuccess: ago(179), hasToday: true, now: now))
        #expect(SyncPlanner.shouldFetch(lastSuccess: ago(180), hasToday: true, now: now))
    }

    @Test func missingTodayOrIntradayTypesAreFetchedAfterTheFloor() {
        #expect(SyncPlanner.shouldFetch(lastSuccess: ago(60), hasToday: false, now: now))
        #expect(SyncPlanner.shouldFetch(lastSuccess: ago(60), hasToday: nil, now: now))
    }

    @Test func morningCheckBypassesTheFloorForSleep() {
        #expect(SyncPlanner.shouldFetch(lastSuccess: ago(5), hasToday: nil, now: now, bypassFloor: true))
    }
}
