import SwiftUI
import ZdraveCore
import ZdraveScoring

struct SettingsView: View {
    @Environment(AppSession.self) private var session
    @Environment(SyncCoordinator.self) private var sync
    @State private var settings = UserSettings.load()
    @Environment(Router.self) private var router

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    DatePicker("Birth date", selection: birthDate, displayedComponents: .date)
                    Picker("Sex", selection: $settings.sex) {
                        Text("Not set").tag(UserSettings.Sex?.none)
                        Text("Male").tag(UserSettings.Sex?.some(.male))
                        Text("Female").tag(UserSettings.Sex?.some(.female))
                    }
                    Stepper("Height \(Int(settings.heightCm ?? 0)) cm", value: height, in: 120...230)
                }
                Section {
                    Toggle("Fixed sleep goal", isOn: hasGoal)
                    if settings.sleepGoalMinutes != nil {
                        Stepper("Goal \(Fmt.hm(minutes: Double(settings.sleepGoalMinutes ?? 480)))", value: goal, in: 360...600, step: 15)
                    }
                    Toggle("Fixed wake time", isOn: hasWake)
                    if settings.wakeTimeMinutes != nil {
                        DatePicker("Wake at", selection: wakeTime, displayedComponents: .hourAndMinute)
                    }
                    Stepper("Catch up at most \(settings.sleepCatchUpMinutes ?? 30) min a night", value: catchUp, in: 0...120, step: 15)
                } header: {
                    Text("Sleep")
                } footer: {
                    Text("Without a goal, Zdrave uses the National Sleep Foundation's recommendation for your age (8 h for adults). Sleep debt is how much less than that you sleep per night, on average over the last 14 nights; up to the catch-up limit of it is added to tonight's need. Without a wake time Zdrave uses your usual weekday wake-up.")
                }
                Section {
                    NavigationLink {
                        NotificationSettingsView(notify: $settings.notify)
                    } label: {
                        LabeledContent("Notifications", value: notificationSummary)
                    }
                }
                Section {
                    Picker("Method", selection: $settings.zoneMethod) {
                        Text("% of max HR").tag(UserSettings.ZoneMethod.percentMaxHR)
                        Text("Heart-rate reserve").tag(UserSettings.ZoneMethod.heartRateReserve)
                        Text("Lactate threshold").tag(UserSettings.ZoneMethod.lactateThreshold)
                        Text("Custom").tag(UserSettings.ZoneMethod.custom)
                    }
                    Toggle("Known max heart rate", isOn: Binding(get: { settings.maxHR != nil }, set: { settings.maxHR = $0 ? 192 : nil }))
                    if settings.maxHR != nil {
                        Stepper("Max HR \(settings.maxHR ?? 0) bpm", value: Binding(get: { settings.maxHR ?? 192 }, set: { settings.maxHR = $0 }), in: 140...225)
                    }
                    if settings.zoneMethod == .lactateThreshold {
                        Stepper("LTHR \(settings.lactateThresholdHR ?? 170) bpm",
                                value: Binding(get: { settings.lactateThresholdHR ?? 170 }, set: { settings.lactateThresholdHR = $0 }), in: 120...210)
                    }
                    if settings.zoneMethod == .custom {
                        ForEach(0..<5, id: \.self) { i in
                            Stepper("Zone \(i + 1) from \(customBounds[i]) bpm", value: Binding(
                                get: { customBounds[i] },
                                set: { var b = customBounds; b[i] = $0; settings.customZoneLowerBounds = b }
                            ), in: 60...220)
                        }
                    }
                } header: {
                    Text("Heart-rate zones")
                } footer: {
                    Text("Changing the method recalculates Strain for all history. Without a known max HR, Zdrave uses 208 − 0.7 × age. Custom starts from Fitbit's own zones.")
                }
                Section {
                    Toggle("Known VO₂max", isOn: Binding(get: { settings.vo2maxManual != nil }, set: { settings.vo2maxManual = $0 ? 45 : nil }))
                    if let v = settings.vo2maxManual {
                        Stepper("VO₂max \(Int(v)) ml/kg/min", value: Binding(get: { v }, set: { settings.vo2maxManual = $0 }), in: 20...80)
                    }
                    Toggle("Known lean mass", isOn: Binding(get: { settings.leanMassManualKg != nil }, set: { settings.leanMassManualKg = $0 ? 65 : nil }))
                    if let l = settings.leanMassManualKg {
                        Stepper("Lean mass \(Int(l)) kg", value: Binding(get: { l }, set: { settings.leanMassManualKg = $0 }), in: 30...110)
                    }
                } header: {
                    Text("Virtual age")
                } footer: {
                    Text("Fitbit Air doesn't measure these. Without them the two metrics count as 0 years.")
                }
                Section("Data sources") {
                    LabeledContent("Google Health", value: session.accountEmail ?? "Connected")
                    Button("Sign in to Google again") { Task { if await session.signIn() { sync.syncNow(force: true) } } }
                        .disabled(GoogleAuth.clientID == nil || session.isSigningIn)
                    Toggle("Fill gaps from Apple Health", isOn: $settings.useHealthKit)
                    Button("Sync now") { sync.syncNow(force: true) }.disabled(sync.isRunning)
                    Button("Disconnect Google", role: .destructive) { Task { await session.signOut() } }
                }
                Section {
                    Button("Journal") { router.journalOpen = true }
                    NavigationLink("Data & sync") { DataView(embedded: true) }
                    NavigationLink("Glossary - what every number means") { GlossaryView() }
                    NavigationLink("Widget gallery") { WidgetGalleryView(page: 1) }
                }
                Section {
                    Text("Zdrave is not a medical device and does not diagnose or treat any condition.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .onChange(of: settings) { _, new in
                new.save()
                sync.recomputeScores()
            }
            // The Journal moved out of the tab bar (its place went to Sleep); it opens from here.
            .sheet(isPresented: Binding(get: { router.journalOpen }, set: { router.journalOpen = $0 })) { JournalView() }
            .navigationDestination(isPresented: Binding(get: { router.notificationsOpen }, set: { router.notificationsOpen = $0 })) {
                NotificationSettingsView(notify: $settings.notify)
            }
        }
    }

    /// "Morning, bedtime" - which notifications are on.
    private var notificationSummary: String {
        let n = settings.notify
        let on = [(n.morningReport, "Morning"), (n.caffeine, "Coffee"), (n.eveningPlan, "Evening"), (n.bedtimeReminder, "Bedtime")]
            .filter(\.0).map(\.1)
        return on.isEmpty ? "Off" : on.joined(separator: ", ")
    }

    private var catchUp: Binding<Int> {
        Binding { settings.sleepCatchUpMinutes ?? 30 } set: { settings.sleepCatchUpMinutes = $0 }
    }

    private var customBounds: [Int] {
        settings.customZoneLowerBounds ?? [110, 130, 145, 160, 175]
    }

    private var birthDate: Binding<Date> {
        Binding {
            settings.birthDate.flatMap { CivilDay($0) }?.utcMidnight ?? Date(timeIntervalSince1970: 946_684_800)
        } set: { settings.birthDate = CivilDay($0, utcOffsetSeconds: 0).description }
    }

    private var height: Binding<Double> {
        Binding { settings.heightCm ?? 175 } set: { settings.heightCm = $0 }
    }

    private var hasGoal: Binding<Bool> {
        Binding { settings.sleepGoalMinutes != nil } set: { settings.sleepGoalMinutes = $0 ? 480 : nil }
    }

    private var goal: Binding<Int> {
        Binding { settings.sleepGoalMinutes ?? 480 } set: { settings.sleepGoalMinutes = $0 }
    }

    private var hasWake: Binding<Bool> {
        Binding { settings.wakeTimeMinutes != nil } set: { settings.wakeTimeMinutes = $0 ? 420 : nil }
    }

    private var wakeTime: Binding<Date> {
        Binding {
            Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(settings.wakeTimeMinutes ?? 420) * 60)
        } set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            settings.wakeTimeMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
        }
    }
}
