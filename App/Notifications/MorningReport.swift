import Foundation
import SwiftData
import UIKit
import UserNotifications
import ZdraveCore
import ZdraveScoring

/// The morning "how did you sleep" notification.
///
/// The rules (when, what text) live in `MorningReportEngine`. This file reads last night from the store, asks for
/// permission and posts. It runs after every score recompute:
/// - background app refresh, and a HealthKit background wake when the iPhone records new steps or sleep
///   (`SyncCoordinator.runMorningCheck`) → posts the notification;
/// - a sync while the app is open → only marks the night as seen.
enum MorningReport {
    /// Wake day ("2026-11-17") of the last night that was reported or seen. Kept outside `UserSettings`, because
    /// the Settings screen saves its own copy of that struct and would overwrite it.
    private static let handledKey = "zdrave.morningReport.handledWakeDay"
    private static let lastTryKey = "zdrave.morningReport.lastTry"
    static let openURL = "zdrave://sleep"
    static let delegate = NotificationDelegate()

    private static var defaults: UserDefaults { ZdraveDefaults.shared }
    static var isEnabled: Bool { UserSettings.load().notify.morningReport }

    private static func today(_ now: Date) -> String {
        CivilDay(now, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: now)).description
    }

    private static func localMinuteOfDay(_ now: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    /// Cheap check before a background wake starts a full sync. Records the attempt when it says yes.
    /// Main actor, so two wakes arriving together (steps + sleep observers) can't both claim it.
    @MainActor
    static func claimBackgroundTry(now: Date = .now) async -> Bool {
        // Without permission a sync would be wasted on every wake until 16:00.
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return false }
        let ok = MorningReportEngine.shouldTry(
            today: today(now), now: now, localMinuteOfDay: localMinuteOfDay(now),
            handledWakeDay: defaults.string(forKey: handledKey), enabled: isEnabled,
            lastTry: defaults.object(forKey: lastTryKey) as? Date
        )
        if ok { defaults.set(now, forKey: lastTryKey) }
        return ok
    }

    /// Ask once for permission to show notifications. Call it only while the app is on screen.
    /// `enabled` is passed by the Settings toggles, whose new value is not saved yet.
    static func requestPermissionIfNeeded(enabled: Bool = UserSettings.load().notify.morningReport
                                              || UserSettings.load().notify.anyScheduled) async {
        guard enabled else { return }
        #if DEBUG
        // Simulator runs: `-ZDNoNotificationPrompt YES` keeps the system alert from covering the app.
        if UserDefaults.standard.bool(forKey: "ZDNoNotificationPrompt") { return }
        #endif
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// After a score recompute: post the report (background) or mark the night as seen (app open).
    static func check(container: ModelContainer, appIsOpen: Bool, now: Date = .now) async {
        let today = today(now)
        if appIsOpen {
            // A report waiting for the "not before" time is pointless once the app is open: the night is on screen.
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["morning-report-\(today)"])
        }
        let night = loadNight(container: container, wakeDay: today)
        let settings = UserSettings.load().notify
        let decision = MorningReportEngine.decide(
            night: night, today: today, now: now,
            localMinuteOfDay: localMinuteOfDay(now), handledWakeDay: defaults.string(forKey: handledKey),
            enabled: settings.morningReport, appIsOpen: appIsOpen, notBefore: settings.morningNotBefore.map(Double.init)
        )
        var at: Date?
        switch decision {
        case .wait, .done:
            return
        case .skip:
            defaults.set(today, forKey: handledKey)
            return
        case .send:
            at = nil
        case .schedule(let minute):
            at = Calendar.current.startOfDay(for: now).addingTimeInterval(minute * 60)
        }
        guard let night else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        // Claim the day before posting, so two wakes running at once can't both post.
        guard await claimHandled(today) else { return }
        do {
            try await post(night, at: at)
        } catch {
            defaults.removeObject(forKey: handledKey)
        }
    }

    /// Check-and-set of the handled wake day on the main actor, so it is atomic.
    @MainActor
    private static func claimHandled(_ wakeDay: String) -> Bool {
        guard defaults.string(forKey: handledKey) != wakeDay else { return false }
        defaults.set(wakeDay, forKey: handledKey)
        return true
    }

    /// `at`: deliver at that time instead of now (the "not before" setting).
    private static func post(_ night: MorningReportEngine.Night, at: Date? = nil) async throws {
        let text = MorningReportEngine.content(night)
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.threadIdentifier = "morning-report"
        content.userInfo = ["url": openURL]
        let trigger = at.map {
            UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: $0),
                                          repeats: false)
        }
        let request = UNNotificationRequest(identifier: "morning-report-\(night.wakeDay)", content: content, trigger: trigger)
        try await UNUserNotificationCenter.current().add(request)
    }

    /// Today's main night with its scores, as plain values. Google's copy of the night wins, as in `ScoreComputer`.
    static func loadNight(container: ModelContainer, wakeDay: String) -> MorningReportEngine.Night? {
        let context = ModelContext(container)
        let sessions = (try? context.fetch(FetchDescriptor<SleepSession>(
            predicate: #Predicate { $0.wakeDay == wakeDay && $0.isMain == true }
        ))) ?? []
        let google = DataSourceKind.googleHealth.rawValue
        guard let main = sessions.first(where: { $0.source == google }) ?? sessions.max(by: { $0.minutesAsleep < $1.minutesAsleep })
        else { return nil }

        let scores = (try? context.fetch(FetchDescriptor<DailyScores>(predicate: #Predicate { $0.day == wakeDay })))?.first
        let sleep = scores?.decodedSleep
        let recovery = scores?.decodedRecovery
        let fulfillment = sleep?.need.fulfillment.flatMap { $0.nightDay.description == wakeDay ? $0 : nil }
        return MorningReportEngine.Night(
            wakeDay: wakeDay,
            end: main.end,
            bedMinuteOfDay: minuteOfDay(main.start, offset: main.startUtcOffset),
            wakeMinuteOfDay: minuteOfDay(main.end, offset: main.endUtcOffset),
            minutesAsleep: main.minutesAsleep,
            sleepScore: sleep?.score.state == .ok ? sleep?.score.value : nil,
            needPercent: fulfillment?.percent,
            debtPerNightHours: sleep?.need.debtPerNightHours,
            recovery: recovery?.state == .ok ? recovery?.value : nil
        )
    }

    /// Clock time at the session's own UTC offset (travel-safe), as minutes after midnight.
    private static func minuteOfDay(_ date: Date, offset: Int) -> Double {
        let seconds = (date.timeIntervalSince1970 + Double(offset)).truncatingRemainder(dividingBy: 86_400)
        return ((seconds + 86_400).truncatingRemainder(dividingBy: 86_400) / 60).rounded(.down)
    }

    /// Settings → "Send a test": the report for the latest stored night, now, ignoring the timing rules.
    /// Returns false when there is no night yet.
    @discardableResult
    static func sendTest(container: ModelContainer) async -> Bool {
        guard let night = latestNight(container: container) else { return false }
        try? await post(night)
        return true
    }

    private static func latestNight(container: ModelContainer) -> MorningReportEngine.Night? {
        let context = ModelContext(container)
        var latest = FetchDescriptor<SleepSession>(predicate: #Predicate { $0.isMain == true }, sortBy: [SortDescriptor(\.end, order: .reverse)])
        latest.fetchLimit = 1
        guard let wakeDay = (try? context.fetch(latest))?.first?.wakeDay else { return nil }
        return loadNight(container: container, wakeDay: wakeDay)
    }

    #if DEBUG
    /// `-ZDMorningReport print|post`: the report for the latest stored night, ignoring the timing rules.
    /// `print` writes the text to the console; `post` also shows it as a notification.
    static func debugRun(container: ModelContainer) async {
        guard let mode = UserDefaults.standard.string(forKey: "ZDMorningReport") else { return }
        guard let night = latestNight(container: container) else {
            print("ZDMorningReport: no night in the store")
            return
        }
        let text = MorningReportEngine.content(night)
        print("ZDMorningReport \(night.wakeDay)\n  title: \(text.title)\n  body:  \(text.body)")
        if mode == "post" { try? await post(night) }
    }
    #endif
}

/// Shows the report as a banner even while the app is open, and opens the Sleep tab when it is tapped.
/// Completion-handler variants: they touch no UIKit state, and the link is opened on the main actor.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["url"] as? String
        completionHandler()
        guard let link, let url = URL(string: link) else { return }
        Task { @MainActor in _ = await UIApplication.shared.open(url) }
    }
}
