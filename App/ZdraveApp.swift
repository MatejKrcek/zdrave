import SwiftData
import SwiftUI
import UserNotifications
import ZdraveCore

@main
struct ZdraveApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var session = AppSession()
    @State private var sync: SyncCoordinator
    private let container: ModelContainer

    init() {
        let container: ModelContainer
        do {
            container = try ZdraveStore.makeContainer()
        } catch {
            fatalError("Could not open the Zdrave store: \(error)")
        }
        self.container = container
        _sync = State(initialValue: SyncCoordinator(container: container))
        Self.setUpMorningReport(container: container)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(sync)
                .preferredColorScheme(.dark)
                .tint(Theme.energy)
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                sync.syncNow()
                Task { await MorningReport.requestPermissionIfNeeded() }
            case .background: SyncCoordinator.scheduleBackgroundRefresh()
            default: break
            }
        }
        .backgroundTask(.appRefresh(SyncCoordinator.refreshTaskID)) { [container] in
            await SyncCoordinator.runBackgroundRefresh(container: container)
        }
    }
}

extension ZdraveApp {
    /// Runs on every launch, including the background launches HealthKit and iOS make: the notification delegate
    /// (tap → Sleep tab) and the HealthKit wakes that drive the morning sleep report must exist before they are needed.
    static func setUpMorningReport(container: ModelContainer) {
        UNUserNotificationCenter.current().delegate = MorningReport.delegate
        let settings = UserSettings.load()
        if MorningReport.isEnabled && settings.useHealthKit {
            HealthKitReader.shared.startWakeObservers {
                await SyncCoordinator.runMorningCheck(container: container)
            }
        } else {
            HealthKitReader.shared.stopWakeObservers()
        }
        #if DEBUG
        Task { await MorningReport.debugRun(container: container) }
        DayNotifications.debugPrint(container: container)
        #endif
    }
}

/// App-wide observable state: connection status and sign-in errors.
@MainActor
@Observable
final class AppSession {
    var isGoogleConnected = GoogleAuth.isConnected
    var accountEmail = GoogleAuth.accountEmail
    var appleHealthOnly = UserSettings.load().appleHealthOnly

    /// Show the app (not the sign-in screen) when Google is connected or the user chose Apple Health only.
    var canUseApp: Bool { isGoogleConnected || appleHealthOnly }

    func useAppleHealthOnly() {
        var settings = UserSettings.load()
        settings.appleHealthOnly = true
        settings.useHealthKit = true
        settings.save()
        appleHealthOnly = true
    }
    var isSigningIn = false
    var lastError: String?

    func signIn() async -> Bool {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await GoogleAuth.shared.signIn()
            _ = try await GoogleHealthClient.shared.identity() // proves the iOS client works with the health scopes
            lastError = nil
        } catch GoogleAuthError.cancelled {
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        isGoogleConnected = GoogleAuth.isConnected
        accountEmail = GoogleAuth.accountEmail
        if isGoogleConnected {
            var settings = UserSettings.load()
            settings.appleHealthOnly = false
            settings.save()
            appleHealthOnly = false
        }
        return isGoogleConnected
    }

    func signOut() async {
        await GoogleAuth.shared.signOut()
        isGoogleConnected = false
        accountEmail = nil
    }
}
