import BackgroundTasks
import Foundation
import SwiftData
import UIKit
import WidgetKit
import ZdraveCore

/// Runs syncs (foreground pull on open, manual, BGAppRefreshTask) one at a time, then reloads widgets.
/// Only the main app and its background task ever call the API.
@MainActor
@Observable
final class SyncCoordinator {
    enum Phase: Equatable {
        case idle
        case syncingRecent
        case backfilling
        case failed(String)
    }

    /// Must match `BGTaskSchedulerPermittedIdentifiers` (`$(PRODUCT_BUNDLE_IDENTIFIER).refresh`), which differs between
    /// the paid-team build (com.matejkrcek.Zdrave) and the Personal build (cz.matejkrcek.zdrave).
    nonisolated static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "com.matejkrcek.Zdrave") + ".refresh"

    private(set) var phase: Phase = .idle

    /// What the sync is doing right now, for the progress banner. nil when idle.
    struct Progress: Equatable {
        var title: String
        var detail: String
        var fraction: Double
    }
    private(set) var progress: Progress?

    private func report(_ title: String, _ detail: String, _ fraction: Double) {
        progress = Progress(title: title, detail: detail, fraction: min(max(fraction, 0), 1))
    }

    /// Progress callback for an engine stage that spans [from, to] of the overall bar.
    private func stage(_ title: String, from: Double, to: Double) -> @Sendable (String, Int, Int) -> Void {
        { [weak self] step, index, total in
            Task { @MainActor in
                self?.report(title, "\(step) · \(index + 1) of \(total)", from + (to - from) * Double(index) / Double(max(total, 1)))
            }
        }
    }
    private(set) var lastReport: SyncEngine.Report?
    private(set) var lastFinishedAt: Date?
    /// Bumped whenever DailyScores were recomputed, so screens reload.
    private(set) var scoresVersion = 0
    private let container: ModelContainer
    private var running: Task<Void, Never>?

    init(container: ModelContainer) {
        self.container = container
    }

    var isRunning: Bool { running != nil }

    /// Pull on app open: recent window, then (once) the 90-day backfill.
    /// `force`: download every type ("Sync now", after sign-in). Without it, types that are up to date are skipped
    /// (`SyncPlanner`), so opening the app often costs few or no API requests.
    func syncNow(includeBackfill: Bool = true, force: Bool = false) {
        #if DEBUG
        // Simulator screenshots on a copied database: `-ZDNoSync YES` keeps the stored data untouched.
        // Add `-ZDRecompute YES` to recompute the scores from it (after an engine change).
        if UserDefaults.standard.bool(forKey: "ZDNoSync") {
            if UserDefaults.standard.bool(forKey: "ZDRecompute") { recomputeScores() }
            return
        }
        #endif
        guard running == nil, GoogleAuth.isConnected || UserSettings.load().appleHealthOnly else { return }
        running = Task {
            await self.perform(includeBackfill: includeBackfill, force: force)
            self.running = nil
        }
    }

    /// One sync at a time across the app (this, the background refresh and the morning check), with background time
    /// so leaving the app doesn't cut the download off halfway.
    func perform(includeBackfill: Bool, force: Bool = false) async {
        await SyncGate.shared.acquire()
        let background = BackgroundTime.begin("Sync")
        await performLocked(includeBackfill: includeBackfill, force: force)
        background.end()
        await SyncGate.shared.release()
    }

    /// Order is chosen so scores appear fast: recent Google data → scores → Apple Health → 90-day backfill → scores.
    private func performLocked(includeBackfill: Bool, force: Bool) async {
        defer { progress = nil }
        let engine = SyncEngine(modelContainer: container)

        guard GoogleAuth.isConnected else {
            // Apple Health only.
            report("Reading Apple Health", "heart rate, sleep, steps, workouts", 0.1)
            await HealthKitReader.shared.importAll(into: container)
            report("Calculating scores", "Recovery, Strain, Sleep, Stress, Energy", 0.85)
            await computeScores()
            await MorningReport.check(container: container, appIsOpen: true)
            lastReport = SyncEngine.Report()
            lastFinishedAt = .now
            phase = .idle
            Self.scheduleBackgroundRefresh()
            return
        }

        phase = .syncingRecent
        var report = await engine.sync(window: .recent, force: force, progress: stage("Downloading recent data from Google", from: 0, to: 0.35))
        #if DEBUG
        print("ZDSync recent: \(report.requests) requests; fetched \(report.counts.keys.sorted()); skipped \(report.skipped); errors \(report.errors)")
        #endif
        self.report("Calculating scores", "Recovery, Strain, Sleep, Stress, Energy", 0.38)
        await computeScores()
        // The app is open, so last night is on screen: mark it as seen instead of sending the morning report.
        await MorningReport.check(container: container, appIsOpen: true)

        self.report("Reading Apple Health", "fills gaps in the Google data", 0.45)
        await HealthKitReader.shared.importAll(into: container)

        if includeBackfill {
            phase = .backfilling
            let backfill = await engine.sync(window: .backfill, progress: stage("Downloading history (sleep: 1 year, the rest: 90 days)", from: 0.55, to: 0.9))
            report.counts.merge(backfill.counts) { $0 + $1 }
            report.errors.merge(backfill.errors) { $1 }
            report.requests += backfill.requests
            #if DEBUG
            print("ZDSync backfill: \(backfill.requests) requests; fetched \(backfill.counts.keys.sorted()); errors \(backfill.errors)")
            #endif
        }
        self.report("Calculating scores", "Recovery, Strain, Sleep, Stress, Energy", 0.93)
        await computeScores()
        lastReport = report
        lastFinishedAt = .now
        if report.errors.values.contains(where: { $0.contains("reconnect") || $0.contains("expired") }) {
            phase = .failed("Google access expired - reconnect in Settings.")
        } else {
            phase = report.errors.isEmpty ? .idle : .failed(report.errors.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
        }
        WidgetCenter.shared.reloadAllTimelines()
        Self.scheduleBackgroundRefresh()
    }

    /// Recompute all scores from what's stored (after a sync, or when settings change), then reload widgets.
    func recomputeScores() {
        Task { await computeScores() }
    }

    private func computeScores() async {
        let computer = ScoreComputer(modelContainer: container)
        try? await computer.recompute()
        scoresVersion += 1
        WidgetCenter.shared.reloadAllTimelines()
        // Tonight's bedtime may have moved: re-plan the afternoon and evening notifications.
        await DayNotifications.refresh(container: container)
    }

    // MARK: Background refresh

    static func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Body of the BGAppRefreshTask: incremental sync only (no backfill), then reload widgets.
    /// Skips when another sync is running: waiting would use up the few seconds iOS gives a background task.
    nonisolated static func runBackgroundRefresh(container: ModelContainer, alwaysFetch: Set<String> = []) async {
        guard GoogleAuth.isConnected || UserSettings.load().appleHealthOnly,
              await SyncGate.shared.tryAcquire() else { return }
        await HealthKitReader.shared.importAll(into: container)
        if GoogleAuth.isConnected {
            _ = await SyncEngine(modelContainer: container).sync(window: .recent, alwaysFetch: alwaysFetch)
        }
        await SyncGate.shared.release()
        try? await ScoreComputer(modelContainer: container).recompute()
        await MorningReport.check(container: container, appIsOpen: false)
        await DayNotifications.refresh(container: container)
        await MainActor.run {
            WidgetCenter.shared.reloadAllTimelines()
            scheduleBackgroundRefresh()
        }
    }

    /// HealthKit woke the app (new steps or sleep in Apple Health). While the morning report is still owed, sync and
    /// try to send it; otherwise do nothing, so the hourly step wakes cost nothing for the rest of the day.
    nonisolated static func runMorningCheck(container: ModelContainer) async {
        // While the app is open (or opening: `.inactive` at launch), its own sync handles last night.
        guard await UIApplication.shared.applicationState == .background,
              await MorningReport.claimBackgroundTry() else { return }
        // A HealthKit wake gives the app only seconds; ask iOS for the usual extra background time for the sync.
        let task = await BackgroundTime.begin("Morning sleep report")
        // Sleep even if it synced minutes ago: the night may have reached Google since.
        await runBackgroundRefresh(container: container, alwaysFetch: ["sleep"])
        await task.end()
    }
}

/// A `UIApplication` background task: extra time to finish work after iOS woke the app. Ended exactly once.
@MainActor
final class BackgroundTime {
    private var id: UIBackgroundTaskIdentifier = .invalid

    static func begin(_ name: String) -> BackgroundTime {
        let task = BackgroundTime()
        task.id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak task] in task?.end() }
        return task
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Lets only one sync write at a time. The foreground sync waits its turn; background work uses `tryAcquire` and
/// skips instead of waiting.
actor SyncGate {
    static let shared = SyncGate()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard busy else { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }   // `release` hands over without clearing `busy`
    }

    func tryAcquire() -> Bool {
        guard !busy else { return false }
        busy = true
        return true
    }

    func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }
}
