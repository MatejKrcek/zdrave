import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @Environment(Router.self) private var router
    @Environment(AppSession.self) private var session
    @State private var selectedDay = CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT())
    @State private var data: DayData?
    @State private var didAutoSelect = false
    @State private var showingFallback = false

    private var today: CivilDay { CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT()) }

    var body: some View {
        @Bindable var router = router
        return NavigationStack(path: $router.todayPath) {
            ScrollView {
                VStack(spacing: 14) {
                    header
                    banners
                    if let data {
                        recoveryHero(data)
                        HStack(spacing: 14) {
                            strainCard(data)
                            sleepCard(data)
                        }
                        energyCard(data)
                        stressCard(data)
                        needCard(data)
                        vitalsCard(data)
                        lastNightCard(data)
                        virtualAgeCard(data)
                        RecommendationsCard(data: data)
                    } else if sync.progress == nil {
                        ProgressView().padding(.top, 80)
                    }
                    syncFooter
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .defaultScrollAnchor(DebugFlags.scrollBottom ? .bottom : nil)
            .background(Theme.background.ignoresSafeArea())
            .refreshable { await sync.perform(includeBackfill: false) }
            .task(id: selectedDay) { reload() }
            .onChange(of: sync.scoresVersion) { reload() }
            .gesture(DragGesture(minimumDistance: 30).onEnded { g in
                if g.translation.width > 60 { shift(-1) } else if g.translation.width < -60 { shift(1) }
            })
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Router.Route.self) { route in
                switch route {
                case let .recovery(day): RecoveryDetailView(day: day)
                case let .sleep(day): SleepDetailView(day: day)
                case let .virtualAge(day): VirtualAgeDetailView(day: day)
                case let .strain(day): StrainDetailView(day: day)
                case let .stress(day): StressDetailView(day: day)
                case let .energy(day): EnergyDetailView(day: day)
                }
            }
        }
    }

    private func reload() {
        var loaded = DayData.load(selectedDay, context: context)
        // Morning before the Fitbit has synced last night: show the latest day that has scores instead of a blank page.
        if !didAutoSelect, selectedDay == today, loaded.recovery?.value == nil, loaded.sleep?.score.value == nil {
            let todayKey = today.description
            var d = FetchDescriptor<DailyScores>(predicate: #Predicate { $0.day < todayKey && $0.recovery != nil },
                                                 sortBy: [SortDescriptor(\.day, order: .reverse)])
            d.fetchLimit = 1
            if let latest = (try? context.fetch(d))?.first, let day = CivilDay(latest.day) {
                showingFallback = true
                selectedDay = day
                loaded = DayData.load(day, context: context)
            }
        }
        didAutoSelect = true
        data = loaded
    }

    private func shift(_ days: Int) {
        let next = selectedDay.adding(days: days)
        guard next <= today else { return }
        withAnimation(.snappy) { selectedDay = next }
    }

    // MARK: Banners

    @ViewBuilder private var banners: some View {
        if let p = sync.progress {
            SyncProgressBanner(progress: p, firstRun: data?.scores == nil)
        }
        if !session.isGoogleConnected && session.appleHealthOnly {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "heart.text.square.fill").foregroundStyle(Theme.recoveryLow)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Apple Health only").font(.subheadline.weight(.semibold))
                    Text("Strain, sleep, stress and energy come from Apple Health. Recovery needs HRV and skin temperature, which only Google has.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                    Button("Sign in to Google") { Task { if await session.signIn() { sync.syncNow(force: true) } } }
                        .font(.caption.weight(.semibold))
                        .disabled(GoogleAuth.clientID == nil || session.isSigningIn)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .zdraveCard()
        }
        if case let .failed(message) = sync.phase {
            let expired = message.contains("reconnect") || message.contains("expired")
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.recoveryMid)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(expired ? "Google access expired" : "Sync problem").font(.subheadline.weight(.semibold))
                        Text(expired
                             ? "Sign in again to download new Fitbit data. Until then Zdrave uses what's on this iPhone plus Apple Health (no HRV there, so Recovery may be missing)."
                             : message)
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                HStack(spacing: 10) {
                    if expired {
                        Button {
                            Task { if await session.signIn() { sync.syncNow(force: true) } }
                        } label: {
                            Label(session.isSigningIn ? "Signing in…" : "Sign in to Google", systemImage: "person.crop.circle.badge.checkmark")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.energy)
                        .foregroundStyle(.black)
                        .disabled(GoogleAuth.clientID == nil || session.isSigningIn)
                    }
                    Button {
                        sync.syncNow()
                    } label: {
                        Label(sync.isRunning ? "Syncing…" : "Try again", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: expired ? nil : .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .disabled(sync.isRunning)
                }
                if expired, GoogleAuth.clientID == nil {
                    Text("Sign-in needs the Google iOS client ID in Config/Shared.xcconfig.").font(.caption2).foregroundStyle(Theme.textTertiary)
                }
                if let error = session.lastError {
                    Text(error).font(.caption2).foregroundStyle(Theme.recoveryLow)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .zdraveCard()
        }
        if showingFallback && selectedDay != today, !isSyncFailed {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.energy)
                Text("Last night's data hasn't arrived yet - your Fitbit Air uploads it through the Google Health app. Showing the latest complete day.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                Button("Today") { showingFallback = false; withAnimation(.snappy) { selectedDay = today } }.font(.caption.weight(.semibold))
            }
            .zdraveCard()
        }
    }

    private var isSyncFailed: Bool {
        if case .failed = sync.phase { return true }
        return false
    }

    // MARK: Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(selectedDay == today ? "Today" : weekdayName)
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                Text(dateLine).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            HStack(spacing: 8) {
                circleButton("chevron.left") { shift(-1) }
                circleButton("chevron.right") { shift(1) }.disabled(selectedDay >= today).opacity(selectedDay >= today ? 0.35 : 1)
            }
        }
        .padding(.top, 8)
    }

    private func circleButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.bold))
                .frame(width: 36, height: 36)
                .background(Theme.card, in: Circle())
                .overlay(Circle().stroke(Theme.hairline))
        }
        .buttonStyle(.plain)
    }

    private var weekdayName: String {
        var style = Date.FormatStyle(timeZone: .gmt).weekday(.wide)
        style.locale = Locale(identifier: "en_US")
        return selectedDay.utcMidnight.formatted(style)
    }

    private var dateLine: String {
        selectedDay.utcMidnight.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt).locale(Locale(identifier: "en_GB")))
    }

    // MARK: Recovery hero

    private func recoveryHero(_ data: DayData) -> some View {
        let r = data.recovery
        let color = (r?.state == .ok ? r?.band.recoveryColor : nil) ?? Theme.calibrating
        return NavigationLink(value: Router.Route.recovery(selectedDay)) {
            VStack(spacing: 6) {
                HStack {
                    SectionLabel(text: "Recovery")
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.textTertiary)
                }
                ArcGauge(progress: (r?.value ?? 0) / 100, color: color, value: r?.displayValue ?? "--", unit: r?.value != nil ? "%" : "",
                         caption: r?.recoveryHeadline ?? "No data")
                    .frame(width: 220, height: 220)
                    .padding(.top, 4)
                Text("How ready your body is today, from last night's vitals vs. your normal")
                    .font(.caption2).foregroundStyle(Theme.textTertiary).multilineTextAlignment(.center)
                Text(r?.recoveryAdvice ?? "Sync to see today's recovery.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 8)
                if let r, r.state == .ok {
                    topDrivers(r).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .zdraveCard()
            .background(
                RadialGradient(colors: [color.opacity(0.18), .clear], center: .top, startRadius: 10, endRadius: 260)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
            )
        }
        .buttonStyle(.plain)
    }

    private func topDrivers(_ r: ScoreResult) -> some View {
        let drivers = r.terms.filter { $0.missingReason == nil }.sorted { abs($0.points) > abs($1.points) }.prefix(3)
        return HStack(spacing: 8) {
            ForEach(Array(drivers), id: \.key) { t in
                HStack(spacing: 4) {
                    Text(shortName(t.key)).font(.caption.weight(.semibold))
                    Text("\(t.points >= 0 ? "+" : "−")\(Int(abs(t.points).rounded()))")
                        .font(.caption.weight(.bold).monospacedDigit())
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(t.points >= 0 ? Theme.recoveryHigh : Theme.recoveryLow)
                .background((t.points >= 0 ? Theme.recoveryHigh : Theme.recoveryLow).opacity(0.12), in: Capsule())
            }
        }
    }

    private func shortName(_ key: String) -> String {
        ["hrv": "HRV", "rhr": "RHR", "respRate": "Resp", "temperature": "Temp", "spo2": "SpO₂"][key] ?? key
    }

    // MARK: Strain / Energy / Stress

    private func strainCard(_ data: DayData) -> some View {
        let s = data.strain
        return NavigationLink(value: Router.Route.strain(selectedDay)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Strain")
                StrainRing(strain: s?.breakdown.value, targetLow: s?.targetLow, targetHigh: s?.targetHigh, size: 96)
                    .frame(maxWidth: .infinity)
                Text(s?.targetLow.map { lo in "target \(Int(lo.rounded()))–\(Int((s?.targetHigh ?? lo).rounded()))%" } ?? " ")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                Text("How hard your heart worked today").font(.caption2).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, minHeight: 168)
            .zdraveCard()
        }
        .buttonStyle(.plain)
    }

    private func energyCard(_ data: DayData) -> some View {
        NavigationLink(value: Router.Route.energy(selectedDay)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel(text: "Energy bank")
                    Spacer()
                    if let e = data.energy?.end {
                        Text("\(Int(e.rounded()))").font(Theme.numeral(28)).foregroundStyle(Theme.energy)
                        Text("/ 100").font(.caption).foregroundStyle(Theme.textTertiary)
                    }
                }
                Text(GlossaryTerm.energyBank.short).font(.caption2).foregroundStyle(Theme.textTertiary)
                if let e = data.energy {
                    EnergyCurveChart(curve: e.curve, nowHour: selectedDay == today ? nowHour : nil, compact: true).frame(height: 110)
                    EnergyDataGapNote(result: e, isToday: selectedDay == today, compact: true)
                } else {
                    Text("Needs a day of heart-rate data.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
            }
            .zdraveCard()
        }
        .buttonStyle(.plain)
    }

    private func stressCard(_ data: DayData) -> some View {
        NavigationLink(value: Router.Route.stress(selectedDay)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel(text: "Stress")
                    Spacer()
                    if let avg = data.stress?.average {
                        Text("\(Int(avg.rounded()))").font(Theme.numeral(28)).foregroundStyle(StressTimeline.color(avg))
                        Text("avg").font(.caption).foregroundStyle(Theme.textTertiary)
                    }
                }
                Text("0–25 calm · 25–50 balanced · 50–75 elevated · 75+ high · purple = moving").font(.caption2).foregroundStyle(Theme.textTertiary)
                if let s = data.stress {
                    StressTimeline(curve: s.curve, compact: true).frame(height: 70)
                } else {
                    Text("Needs a day of heart-rate data.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
            }
            .zdraveCard()
        }
        .buttonStyle(.plain)
    }

    private var nowHour: Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: .now)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }

    // MARK: Sleep cards

    private func sleepCard(_ data: DayData) -> some View {
        let s = data.sleep?.score
        let color = s?.band == .low ? Theme.recoveryLow : Theme.sleep
        return NavigationLink(value: Router.Route.sleep(selectedDay)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Sleep")
                ScoreRing(progress: (s?.value ?? 0) / 100, color: color, value: s?.displayValue ?? "--",
                          label: data.mainSleep.map { "\(Fmt.hm(minutes: Double($0.minutesAsleep))) asleep" } ?? "no sleep", size: 96)
                    .frame(maxWidth: .infinity)
                Text("How good last night's sleep was").font(.caption2).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, minHeight: 168)
            .zdraveCard()
        }
        .buttonStyle(.plain)
    }

    private func needCard(_ data: DayData) -> some View {
        let need = data.sleep?.need
        return NavigationLink(value: Router.Route.sleep(selectedDay)) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Tonight")
                Text(need.map { Fmt.hm(minutes: $0.needTonightHours * 60) } ?? "--")
                    .font(Theme.numeral(30)).foregroundStyle(Theme.textPrimary)
                Text("sleep needed tonight - your baseline plus part of your sleep debt, minus naps").font(.caption).foregroundStyle(Theme.textSecondary)
                Divider().overlay(Theme.hairline)
                HStack(spacing: 6) {
                    Image(systemName: "bed.double.fill").foregroundStyle(Theme.sleep)
                    Text(need.map { "In bed by \(Fmt.clock(minuteOfDay: $0.bedtime.bedMinuteOfDay))" } ?? "--")
                        .font(.subheadline.weight(.semibold))
                }
                if let debt = need?.debtPerNightHours, debt >= 0.25 {
                    Text("Debt \(Fmt.hm(minutes: debt * 60)) a night").font(.caption).foregroundStyle(Theme.recoveryMid)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
            .zdraveCard()
        }
        .buttonStyle(.plain)
    }

    // MARK: Virtual age

    private func virtualAgeCard(_ data: DayData) -> some View {
        NavigationLink(value: Router.Route.virtualAge(selectedDay)) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel(text: "Virtual age")
                    if let va = data.virtualAge {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(format: "%.1f", va.virtualAge)).font(Theme.numeral(40)).foregroundStyle(Theme.age)
                            Text(String(format: "%@%.1f yrs", va.delta < 0 ? "−" : "+", abs(va.delta)))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(va.delta < 0 ? Theme.recoveryHigh : Theme.stress)
                        }
                        Text("pace \(va.paceDirection) · \(va.metricsUsed)/9 habits measured")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        Text(GlossaryTerm.virtualAge.short).font(.caption2).foregroundStyle(Theme.textTertiary)
                    } else {
                        Text("Set your birth date in Settings").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.textTertiary)
            }
            .zdraveCard()
        }
        .buttonStyle(.plain)
    }

    // MARK: Vitals

    private func vitalsCard(_ data: DayData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) { SectionLabel(text: "Overnight vitals", trailing: "vs. your 30-day normal"); InfoButton(term: .baseline) }
            Text("Arrows show how far last night was from your own normal. Green = better than usual, red = worse.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
            if data.vitalRows.isEmpty {
                Text("No overnight vitals for this day.").font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            ForEach(data.vitalRows) { row in
                HStack(spacing: 12) {
                    Image(systemName: row.symbol).frame(width: 22).foregroundStyle(Theme.textSecondary)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 0) {
                            Text(row.name).font(.subheadline)
                            if let g = GlossaryTerm.forKey(row.id) { InfoButton(term: g) }
                        }
                        if let b = row.baseline { Text("your normal \(b)").font(.caption2).foregroundStyle(Theme.textTertiary) }
                    }
                    Spacer()
                    Text(row.value).font(.subheadline.weight(.semibold).monospacedDigit())
                    if let dev = row.deviationPercent { DeviationPill(percent: dev, isGood: row.isGood) }
                }
            }
        }
        .zdraveCard()
    }

    // MARK: Last night

    private func lastNightCard(_ data: DayData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Last night", trailing: data.mainSleep.map { window($0) })
            if data.hypnogram.isEmpty {
                Text("No sleep stages recorded.").font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else {
                HypnogramView(segments: data.hypnogram, compact: true).frame(height: 64)
            }
            if let s = data.mainSleep {
                HStack {
                    stat("Asleep", Fmt.hm(minutes: Double(s.minutesAsleep)))
                    stat("Deep", s.deepMinutes.map { Fmt.hm(minutes: Double($0)) } ?? "--")
                    stat("REM", s.remMinutes.map { Fmt.hm(minutes: Double($0)) } ?? "--")
                    if let f = data.sleep?.need.fulfillment { stat("Fulfilled", "\(f.percent)%") }
                }
            }
        }
        .zdraveCard()
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func window(_ s: SleepSession) -> String {
        let f = Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "en_GB"))
        return "\(s.start.formatted(f)) → \(s.end.formatted(f))"
    }

    private var syncFooter: some View {
        HStack(spacing: 6) {
            if sync.isRunning { ProgressView().controlSize(.mini) }
            Text(sync.isRunning ? "Syncing…" : sync.lastFinishedAt.map { "Updated \($0.formatted(.relative(presentation: .named)))" } ?? "")
        }
        .font(.caption)
        .foregroundStyle(Theme.textTertiary)
        .padding(.top, 4)
    }
}
