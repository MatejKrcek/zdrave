import SwiftData
import SwiftUI
import UIKit
import UserNotifications
import ZdraveCore
import ZdraveScoring

/// Settings → Notifications: what Zdrave tells you, and when (morning, afternoon, evening).
/// Changes are saved by `SettingsView`, which owns the settings and re-plans the notifications after saving.
struct NotificationSettingsView: View {
    @Binding var notify: NotificationSettings
    @Environment(\.modelContext) private var context
    @State private var status: UNAuthorizationStatus = .notDetermined
    @State private var testMessage: String?

    var body: some View {
        Form {
            if status == .denied {
                Section {
                    Text("Notifications are turned off for Zdrave in iOS Settings.")
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }

            Section {
                Toggle("Last night's sleep", isOn: binding(\.morningReport))
                if notify.morningReport {
                    Toggle("Not before a set time", isOn: Binding(
                        get: { notify.morningNotBefore != nil },
                        set: { notify.morningNotBefore = $0 ? 7 * 60 + 30 : nil }
                    ))
                    if let minutes = notify.morningNotBefore {
                        DatePicker("Not before", selection: time(minutes) { notify.morningNotBefore = $0 }, displayedComponents: .hourAndMinute)
                    }
                    testButton("Send a test") { await MorningReport.sendTest(container: context.container) }
                }
            } header: {
                Text("Morning")
            } footer: {
                Text("After you wake up: sleep score, time asleep, how much of your sleep need you got, sleep debt and Recovery. It comes once your tracker's night reaches Zdrave, usually within an hour or two of getting up, and not at all if you open Zdrave first. iOS decides when Zdrave may run in the background, so on some days it is late.")
            }

            Section {
                Toggle(isOn: binding(\.caffeine)) {
                    labeled("Last coffee", detail: today(.caffeine).map { "Today at \($0)" })
                }
                if notify.caffeine { testButton("Send a test") { await DayNotifications.sendTest(.caffeine, container: context.container) } }
            } header: {
                Text("Afternoon")
            } footer: {
                Text("9 hours before tonight's recommended bedtime. Caffeine within about 9 hours of bed shortens and lightens sleep (Gardiner et al. 2023, a meta-analysis of 24 studies).")
            }

            Section {
                Toggle("Evening plan", isOn: binding(\.eveningPlan))
                if notify.eveningPlan {
                    DatePicker("At", selection: time(notify.eveningPlanAt) { notify.eveningPlanAt = $0 }, displayedComponents: .hourAndMinute)
                    testButton("Send a test") { await DayNotifications.sendTest(.eveningPlan, container: context.container) }
                }
                Toggle(isOn: binding(\.bedtimeReminder)) {
                    labeled("Bedtime reminder", detail: today(.bedtime).map { "Today at \($0)" })
                }
                if notify.bedtimeReminder {
                    Stepper("\(notify.bedtimeLeadMinutes) min before bedtime", value: $notify.bedtimeLeadMinutes, in: 0...120, step: 15)
                    testButton("Send a test") { await DayNotifications.sendTest(.bedtime, container: context.container) }
                }
            } header: {
                Text("Evening")
            } footer: {
                Text("The evening plan says when to be in bed tonight, and adds advice only when it applies: skip alcohol when Recovery or HRV is below your normal, and how to pay back sleep debt of 2 hours or more. The bedtime is the one from Sleep Need.")
            }

            if let testMessage {
                Section { Text(testMessage).foregroundStyle(Theme.textSecondary) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Notifications")
        .task { await reloadStatus() }
    }

    /// Turning any notification on asks for permission first (once).
    private func binding(_ key: WritableKeyPath<NotificationSettings, Bool>) -> Binding<Bool> {
        Binding {
            notify[keyPath: key]
        } set: { on in
            notify[keyPath: key] = on
            if on { Task { await MorningReport.requestPermissionIfNeeded(enabled: true); await reloadStatus() } }
        }
    }

    private func time(_ minutes: Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding {
            Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(minutes) * 60)
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            set((c.hour ?? 0) * 60 + (c.minute ?? 0))
        }
    }

    private func today(_ kind: NotificationPlanner.Planned.Kind) -> String? {
        DayNotifications.todaysTime(kind, settings: notify, container: context.container)
    }

    private func labeled(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.textSecondary) }
        }
    }

    private func testButton(_ title: String, send: @escaping () async -> Bool) -> some View {
        Button(title) {
            Task {
                await MorningReport.requestPermissionIfNeeded(enabled: true)
                await reloadStatus()
                testMessage = await send()
                    ? (status == .denied ? "Notifications are off in iOS Settings, so nothing was shown." : "Sent. It shows as a banner even while Zdrave is open.")
                    : "No sleep data yet: sync first."
            }
        }
    }

    private func reloadStatus() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
