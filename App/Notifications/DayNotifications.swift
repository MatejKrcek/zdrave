import Foundation
import SwiftData
import UserNotifications
import ZdraveCore
import ZdraveScoring

/// The afternoon and evening notifications (last coffee, evening plan, bedtime reminder).
///
/// They are scheduled ahead from today's scores, because tonight's bedtime and Recovery are known once last night is
/// in. Every recompute (sync, background refresh, settings change) calls `refresh`, which replaces all of them.
/// Tomorrow's are scheduled too, from today's bedtime and without Recovery-based advice, so they still arrive if
/// Zdrave doesn't get to run tomorrow; the next refresh replaces them with the real ones.
enum DayNotifications {
    private static let prefix = "plan-"

    static func refresh(container: ModelContainer, now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        let settings = UserSettings.load().notify
        guard settings.anyScheduled else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional, let today = tonight(container: container, now: now) else { return }

        var ahead = today
        ahead.recovery = nil
        ahead.hrvZ = nil
        let startOfToday = Calendar.current.startOfDay(for: now)
        for (dayOffset, tonight) in [(0, today), (1, ahead)] {
            guard let dayStart = Calendar.current.date(byAdding: .day, value: dayOffset, to: startOfToday) else { continue }
            for item in NotificationPlanner.plan(tonight, settings: settings) {
                guard let at = Calendar.current.date(byAdding: .minute, value: Int(item.minute.rounded()), to: dayStart),
                      at > now.addingTimeInterval(60) else { continue }
                let id = "\(prefix)\(item.kind.rawValue)-\(dayKey(dayStart))"
                try? await center.add(request(id: id, item: item, at: at))
            }
        }
    }

    #if DEBUG
    /// `-ZDDayPlan YES`: print today's afternoon/evening plan (all kinds on) to the console.
    static func debugPrint(container: ModelContainer) {
        guard UserDefaults.standard.bool(forKey: "ZDDayPlan") else { return }
        guard let tonight = tonight(container: container, now: .now) else { print("ZDDayPlan: no scores yet"); return }
        var all = NotificationSettings()
        all.caffeine = true
        all.eveningPlan = true
        for item in NotificationPlanner.plan(tonight, settings: all) {
            print("ZDDayPlan \(RecommendationEngine.clock(item.minute)) [\(item.kind.rawValue)] \(item.title) | \(item.body)")
        }
    }
    #endif

    /// Settings → "Send a test": one notification of this kind now, with today's numbers. False when there is no
    /// bedtime yet (no night stored).
    @discardableResult
    static func sendTest(_ kind: NotificationPlanner.Planned.Kind, container: ModelContainer) async -> Bool {
        guard let tonight = tonight(container: container, now: .now) else { return false }
        var all = NotificationSettings()
        all.caffeine = true
        all.eveningPlan = true
        all.eveningPlanAt = 0
        all.bedtimeReminder = true
        all.bedtimeLeadMinutes = UserSettings.load().notify.bedtimeLeadMinutes
        guard let item = NotificationPlanner.plan(tonight, settings: all).first(where: { $0.kind == kind }) else { return false }
        try? await UNUserNotificationCenter.current().add(request(id: "test-\(kind.rawValue)", item: item, at: nil))
        return true
    }

    /// Today's time of a scheduled kind, for the Settings screen ("today at 14:00").
    static func todaysTime(_ kind: NotificationPlanner.Planned.Kind, settings: NotificationSettings,
                           container: ModelContainer) -> String? {
        guard let tonight = tonight(container: container, now: .now) else { return nil }
        var s = settings
        s.caffeine = true
        s.eveningPlan = true
        s.bedtimeReminder = true
        return NotificationPlanner.plan(tonight, settings: s).first { $0.kind == kind }.map { RecommendationEngine.clock($0.minute) }
    }

    private static func request(id: String, item: NotificationPlanner.Planned, at: Date?) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        content.threadIdentifier = item.kind.rawValue
        content.userInfo = ["url": item.kind == .caffeine ? "zdrave://today" : "zdrave://sleep"]
        let trigger = at.map {
            UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0),
                                          repeats: false)
        }
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    /// Tonight's bedtime and today's Recovery, from today's scores (the night that ended this morning).
    /// Falls back to the latest scored day, so the plan exists even before this morning's sync.
    private static func tonight(container: ModelContainer, now: Date) -> NotificationPlanner.Tonight? {
        let context = ModelContext(container)
        let today = CivilDay(now, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: now)).description
        var recent = FetchDescriptor<DailyScores>(predicate: #Predicate { $0.day <= today }, sortBy: [SortDescriptor(\.day, order: .reverse)])
        recent.fetchLimit = 3
        guard let scores = (try? context.fetch(recent))?.first(where: { $0.decodedSleep != nil }),
              let need = scores.decodedSleep?.need else { return nil }
        let isToday = scores.day == today
        let recovery = scores.decodedRecovery
        return NotificationPlanner.Tonight(
            bedtimeMinute: need.bedtime.bedMinuteOfDay,
            wakeMinute: need.bedtime.wakeMinuteOfDay,
            needHours: need.needTonightHours,
            debtPerNightHours: need.debtPerNightHours,
            recovery: isToday && recovery?.state == .ok ? recovery?.value : nil,
            hrvZ: isToday ? recovery?.terms.first { $0.key == "hrv" && $0.missingReason == nil }?.z : nil
        )
    }

    private static func dayKey(_ date: Date) -> String {
        CivilDay(date, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: date)).description
    }
}
