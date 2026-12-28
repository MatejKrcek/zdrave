import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// The Sleep tab: one night in detail (1D), or trends over 7 days, 1 month, 3 months and 1 year.
struct SleepView: View {
    enum Period: String, CaseIterable, Identifiable {
        case day = "1D", week = "7D", month = "1M", quarter = "3M", year = "1Y"
        var id: String { rawValue }
        /// Wake days covered, ending on the last day of the period.
        var days: Int {
            switch self {
            case .day: 1
            case .week: 7
            case .month: 30
            case .quarter: 91
            case .year: 365
            }
        }
    }

    @Environment(Router.self) private var router
    @State private var period: Period = {
        #if DEBUG
        // Simulator screenshots: `-ZDSleepPeriod 1M` opens that period.
        if let raw = UserDefaults.standard.string(forKey: "ZDSleepPeriod"), let p = Period(rawValue: raw) { return p }
        #endif
        return .day
    }()
    /// How many whole periods back the trend views show (0 = the period ending today).
    @State private var periodsBack = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Period", selection: $period) {
                        ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    navigator
                    if period == .day {
                        SleepDayContent(day: shownDay)
                    } else {
                        SleepTrendsView(period: period, endDay: trendEnd)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Sleep")
        }
        .onChange(of: period) { periodsBack = 0 }
        // A widget deep link (zdrave://sleep?day=…) always shows that night.
        .onChange(of: router.sleepDay) { _, day in if day != nil { period = .day } }
    }

    private var today: CivilDay { CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT()) }
    private var shownDay: CivilDay { min(router.sleepDay ?? today, today) }
    private var trendEnd: CivilDay { today.adding(days: -periodsBack * period.days) }

    /// "Last night" / "16 Oct – 15 Nov" with ‹ › and a reset button, like the other health apps.
    private var navigator: some View {
        let isCurrent = period == .day ? shownDay >= today : periodsBack == 0
        let title: String = {
            if period == .day { return shownDay == today ? "Last night" : SleepTrendsView.dayLabel(shownDay) }
            let start = trendEnd.adding(days: -(period.days - 1))
            let label = start.year == trendEnd.year && period != .year ? SleepTrendsView.shortLabel : SleepTrendsView.yearLabel
            return "\(label(start)) – \(label(trendEnd))"
        }()
        return HStack(spacing: 8) {
            Text(title).font(.headline)
            Spacer()
            navButton("chevron.left") { step(-1) }
            navButton("chevron.right") { step(1) }.disabled(isCurrent).opacity(isCurrent ? 0.35 : 1)
            navButton("arrow.counterclockwise") { router.sleepDay = nil; periodsBack = 0 }
                .disabled(isCurrent).opacity(isCurrent ? 0.35 : 1)
        }
    }

    private func navButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Theme.cardRaised))
        }
        .foregroundStyle(Theme.textPrimary)
    }

    private func step(_ direction: Int) {
        if period == .day {
            router.sleepDay = min(shownDay.adding(days: direction), today)
        } else {
            periodsBack = max(periodsBack - direction, 0)
        }
    }
}

// MARK: - Trends (7D / 1M / 3M / 1Y)

/// One main sleep with its score and the need set the evening before. Clock times are minutes from the wake day's
/// local midnight, so a 23:10 bedtime is −50 and averaging across midnight works.
struct SleepNightRow: Identifiable {
    let day: CivilDay
    var id: String { day.description }
    let asleep: Double
    let inBed: Double
    let start: Double
    let end: Double
    let deep: Double?
    let rem: Double?
    let light: Double?
    let awake: Double
    let score: Double?
    let need: Double?
    /// Sleep minus the base need (sleep goal or recommendation, minus naps). ≥ 0 = goal met.
    let bank: Double?

    var efficiency: Double? { inBed > 0 ? asleep / inBed : nil }
    var midpoint: Double { (start + end) / 2 }
    var goal: Double? { bank.map { asleep - $0 } }
}

struct SleepTrendsView: View {
    enum Metric: String, CaseIterable, Identifiable {
        case asleep = "Time asleep", score = "Sleep score"
        var id: String { rawValue }
    }

    /// How finely nights are grouped: one point per night, per 7 nights, or per calendar month.
    enum Grouping { case night, week, month }

    let period: SleepView.Period
    /// Last wake day of the period.
    let endDay: CivilDay
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @State private var metric: Metric = {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "ZDSleepMetric") == "score" { return .score }
        #endif
        return .asleep
    }()
    @State private var nights: [SleepNightRow] = []
    @State private var debtNow: Double?
    @State private var loaded = false

    /// One point in the charts or one row in the list.
    struct Bucket: Identifiable {
        let date: Date
        let first: CivilDay
        let last: CivilDay
        var id: Date { date }
        let asleep: Double
        let score: Double?
        let start: Double
        let end: Double
        let goal: Double?
        let goalMet: Int
        let goalCounted: Int
        let nights: Int
    }

    var body: some View {
        VStack(spacing: 14) {
            if nights.isEmpty {
                if loaded {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(text: "No nights yet")
                        Text("There is no sleep stored for this period. History arrives with the next sync (sleep goes back up to a year).")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .zdraveCard()
                }
            } else {
                mainCard
                listCard
                summary
                scheduleChart
                stagesCard
                MetricGuideCard(term: metric == .asleep ? .timeAsleep : .sleepScore)
            }
        }
        .task(id: "\(period.rawValue)|\(endDay)") { reload() }
        .onChange(of: sync.scoresVersion) { reload() }
    }

    // MARK: Data

    private func reload() {
        let from = endDay.adding(days: -(period.days - 1)).description
        let scoresFrom = endDay.adding(days: -period.days).description
        let to = endDay.description
        let sessions = (try? context.fetch(FetchDescriptor<SleepSession>(
            predicate: #Predicate { $0.isMain && $0.wakeDay >= from && $0.wakeDay <= to }
        ))) ?? []
        let scores = (try? context.fetch(FetchDescriptor<DailyScores>(
            predicate: #Predicate { $0.day >= scoresFrom && $0.day <= to }
        ))) ?? []
        var scoreByDay: [String: DailyScores] = [:]
        for s in scores { scoreByDay[s.day] = s }

        // Same rule as the scoring: Google wins per wake day; Apple Health only fills nights Google doesn't have.
        let google = DataSourceKind.googleHealth.rawValue
        var chosen: [String: SleepSession] = [:]
        for s in sessions where chosen[s.wakeDay] == nil || (s.source == google && chosen[s.wakeDay]?.source != google) {
            chosen[s.wakeDay] = s
        }

        nights = chosen.values.compactMap { s -> SleepNightRow? in
            guard let wake = CivilDay(s.wakeDay), s.minutesAsleep > 0 else { return nil }
            let midnight = wake.utcMidnight
            func clock(_ date: Date, _ offset: Int) -> Double {
                date.addingTimeInterval(Double(offset)).timeIntervalSince(midnight) / 60
            }
            let row = scoreByDay[s.wakeDay]
            return SleepNightRow(
                day: wake, asleep: Double(s.minutesAsleep), inBed: Double(s.minutesInBed),
                start: clock(s.start, s.startUtcOffset), end: clock(s.end, s.endUtcOffset),
                deep: s.deepMinutes.map(Double.init), rem: s.remMinutes.map(Double.init), light: s.lightMinutes.map(Double.init),
                awake: Double(s.minutesAwake), score: row?.sleepScore,
                need: scoreByDay[wake.adding(days: -1).description]?.sleepNeedMinutes, bank: row?.sleepBankMinutes
            )
        }
        .sorted { $0.day < $1.day }
        debtNow = scoreByDay[to]?.sleepDebtMinutes ?? scores.sorted { $0.day < $1.day }.last?.sleepDebtMinutes
        loaded = true
    }

    private var chartGrouping: Grouping {
        switch period {
        case .quarter: .week
        case .year: .month
        default: .night
        }
    }

    private var listGrouping: Grouping {
        switch period {
        case .day, .week: .night
        case .month, .quarter: .week
        case .year: .month
        }
    }

    /// Weeks are 7-night blocks counted back from the period's last day, so the newest row is "the last 7 nights".
    private func buckets(_ grouping: Grouping) -> [Bucket] {
        let offset = TimeZone.current.secondsFromGMT()
        let groups = Dictionary(grouping: nights) { n -> CivilDay in
            switch grouping {
            case .night: return n.day
            case .week: return endDay.adding(days: -(n.day.days(to: endDay) / 7) * 7 - 6)
            case .month: return CivilDay(year: n.day.year, month: n.day.month, day: 1)
            }
        }
        return groups.map { first, rows in
            let goals = rows.compactMap(\.goal)
            let banks = rows.compactMap(\.bank)
            return Bucket(
                date: first.start(utcOffsetSeconds: offset), first: first, last: rows.map(\.day).max() ?? first,
                asleep: Self.mean(rows.map(\.asleep))!, score: Self.mean(rows.compactMap(\.score)),
                start: Self.mean(rows.map(\.start))!, end: Self.mean(rows.map(\.end))!,
                goal: Self.mean(goals), goalMet: banks.filter { $0 >= 0 }.count, goalCounted: banks.count, nights: rows.count
            )
        }
        .sorted { $0.date < $1.date }
    }

    private var avgAsleep: Double? { Self.mean(nights.map(\.asleep)) }
    private var avgScore: Double? { Self.mean(nights.compactMap(\.score)) }
    /// The goal itself (sleep goal or recommendation). Nights with naps have a lower base need, so take the largest.
    private var avgGoal: Double? { nights.compactMap(\.goal).max() }

    // MARK: Main card (big average, chart, legend, metric chips)

    private var mainCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(metric == .asleep ? (avgAsleep.map { Fmt.hm(minutes: $0) } ?? "--") : (avgScore.map { String(format: "%.0f", $0) } ?? "--"))
                    .font(Theme.numeral(46))
                Text(metric == .asleep ? "per night (avg)" : "average score").font(.headline).foregroundStyle(Theme.textSecondary)
            }
            Text(subline).font(.subheadline).foregroundStyle(Theme.textSecondary)
            if metric == .asleep { asleepChart } else { scoreChart }
            legend
            HStack(spacing: 8) {
                ForEach(Metric.allCases) { m in
                    Button { withAnimation(.snappy) { metric = m } } label: {
                        HStack(spacing: 4) {
                            if metric == m { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                            Text(m.rawValue).font(.subheadline.weight(.medium))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(metric == m ? Theme.sleep.opacity(0.28) : Color.clear))
                        .overlay(Capsule().stroke(metric == m ? Color.clear : Theme.textTertiary, lineWidth: 1))
                    }
                    .foregroundStyle(Theme.textPrimary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }

    private var subline: String {
        switch metric {
        case .asleep:
            let banks = nights.compactMap(\.bank)
            guard !banks.isEmpty else { return "\(nights.count) of \(period.days) nights tracked" }
            let goalText = avgGoal.map { " (\(Fmt.hm(minutes: $0)))" } ?? ""
            return "Sleep goal\(goalText) met on \(banks.filter { $0 >= 0 }.count) of \(banks.count) nights"
        case .score:
            let s = nights.compactMap(\.score)
            guard let best = s.max(), let low = s.min() else { return "No scores in this period yet" }
            return "Best \(Int(best.rounded())) · lowest \(Int(low.rounded())) · \(s.count) nights scored"
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2).fill(Theme.recoveryHigh.opacity(0.25)).frame(width: 14, height: 10)
                Text(metric == .asleep ? "Sleep goal" : "Good (80+)")
            }
            HStack(spacing: 5) { Circle().fill(Theme.recoveryHigh).frame(width: 8, height: 8); Text(metric == .asleep ? "Goal met" : "80+") }
            HStack(spacing: 5) { Circle().fill(Theme.recoveryMid).frame(width: 8, height: 8); Text(metric == .asleep ? "Goal missed" : "60-79") }
            if metric == .score {
                HStack(spacing: 5) { Circle().fill(Theme.recoveryLow).frame(width: 8, height: 8); Text("<60") }
            }
        }
        .font(.caption).foregroundStyle(Theme.textSecondary)
    }

    private var asleepChart: some View {
        let data = buckets(chartGrouping)
        let goal = avgGoal
        let top = max(((data.map(\.asleep).max() ?? 480) / 60).rounded(.up) + 1, ((goal ?? 480) / 60).rounded(.up) + 1, 10)
        return Chart {
            if let goal, let first = data.first?.date, let last = data.last?.date {
                RectangleMark(xStart: .value("From", first), xEnd: .value("To", last),
                              yStart: .value("Goal", goal / 60), yEnd: .value("Top", top))
                    .foregroundStyle(Theme.recoveryHigh.opacity(0.13))
            }
            ForEach(data) { b in
                LineMark(x: .value("Date", b.date), y: .value("Hours asleep", b.asleep / 60))
                    .foregroundStyle(Theme.textTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            ForEach(data) { b in
                PointMark(x: .value("Date", b.date), y: .value("Hours asleep", b.asleep / 60))
                    .foregroundStyle(b.goal.map { b.asleep >= $0 } ?? true ? Theme.recoveryHigh : Theme.recoveryMid)
                    .symbolSize(data.count > 40 ? 18 : 42)
            }
        }
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .stride(by: 2)) { v in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel { Text("\(v.as(Double.self).map { Int($0) } ?? 0)h") }
            }
        }
        .chartXAxis { xAxis }
        .frame(height: 220)
    }

    private var scoreChart: some View {
        let data = buckets(chartGrouping).filter { $0.score != nil }
        return Group {
            if data.isEmpty {
                Text("No scores in this period yet.").font(.caption).foregroundStyle(Theme.textTertiary).frame(height: 220)
            } else {
                Chart {
                    if let first = data.first?.date, let last = data.last?.date {
                        RectangleMark(xStart: .value("From", first), xEnd: .value("To", last), yStart: .value("Good", 80), yEnd: .value("Top", 100))
                            .foregroundStyle(Theme.recoveryHigh.opacity(0.13))
                    }
                    ForEach(data) { b in
                        LineMark(x: .value("Date", b.date), y: .value("Score", b.score ?? 0))
                            .foregroundStyle(Theme.textTertiary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    ForEach(data) { b in
                        PointMark(x: .value("Date", b.date), y: .value("Score", b.score ?? 0))
                            .foregroundStyle((b.score ?? 0) >= 80 ? Theme.recoveryHigh : (b.score ?? 0) >= 60 ? Theme.recoveryMid : Theme.recoveryLow)
                            .symbolSize(data.count > 40 ? 18 : 42)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 25, 50, 75, 100]) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel()
                    }
                }
                .chartXAxis { xAxis }
                .frame(height: 220)
            }
        }
    }

    private var xAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: period == .week ? 7 : 6)) { _ in
            AxisValueLabel(format: period == .year ? .dateTime.month(.abbreviated)
                           : period == .week ? .dateTime.weekday(.narrow) : .dateTime.day())
        }
    }

    // MARK: List (nightly / weekly / monthly averages)

    private var listCard: some View {
        let rows = buckets(listGrouping).reversed()
        let title = switch listGrouping {
        case .night: "Nights"
        case .week: "Weekly averages"
        case .month: "Monthly averages"
        }
        return VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: title, trailing: metric.rawValue.lowercased())
                .padding(.bottom, 8)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, b in
                if index > 0 { Divider().overlay(Theme.hairline) }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rowTitle(b, index: index)).font(.subheadline.weight(.semibold))
                        if b.goalCounted > 0 {
                            Text(listGrouping == .night ? (b.goalMet > 0 ? "Goal met" : "Below goal")
                                 : "Goal met on \(b.goalMet) of \(b.goalCounted) nights")
                                .font(.caption).foregroundStyle(Theme.textTertiary)
                        }
                    }
                    Spacer()
                    Text(metric == .asleep ? Fmt.hm(minutes: b.asleep) : (b.score.map { String(format: "%.0f", $0) } ?? "--"))
                        .font(.title3.weight(.semibold).monospacedDigit())
                }
                .padding(.vertical, 10)
            }
        }
        .zdraveCard()
    }

    private func rowTitle(_ b: Bucket, index: Int) -> String {
        switch listGrouping {
        case .night: return Self.dayLabel(b.first)
        case .week:
            let start = b.first
            let end = min(start.adding(days: 6), endDay)
            return index == 0 && endDay == CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT())
                ? "Last 7 nights" : "\(Self.shortLabel(start)) – \(Self.shortLabel(end))"
        case .month:
            let f = DateFormatter()
            f.timeZone = TimeZone(identifier: "UTC")
            f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
            return f.string(from: b.first.utcMidnight)
        }
    }

    // MARK: Summary

    private var summary: some View {
        let avgStart = Self.mean(nights.map(\.start))
        let avgEnd = Self.mean(nights.map(\.end))
        let avgEff = Self.mean(nights.compactMap(\.efficiency))
        let consistency = Self.sd(nights.map(\.midpoint))
        let vsNeed = Self.mean(nights.compactMap { n in n.need.map { n.asleep - $0 } })
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel(text: "Averages", trailing: "\(nights.count) of \(period.days) nights")
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 14) {
                tile("Fell asleep", avgStart.map { Fmt.clock(minuteOfDay: $0) })
                tile("Woke up", avgEnd.map { Fmt.clock(minuteOfDay: $0) })
                tile("Efficiency", avgEff.map { "\(Int(($0 * 100).rounded()))%" }, term: .efficiency)
                tile("Schedule consistency", consistency.map { "±\(Int($0.rounded())) min" },
                     note: "spread of your sleep midpoint")
                tile("Vs. sleep need", vsNeed.map { Fmt.signedHM(minutes: $0) }, note: "a night, on average", term: .sleepNeed)
                tile("Sleep debt now", debtNow.map { Fmt.hm(minutes: $0) },
                     note: "a night, average of the last 14 nights", term: .sleepDebt)
            }
            if let first = nights.first?.day, first.days(to: endDay) < period.days - 7 {
                Text("Your sleep history starts \(Self.dayLabel(first)), so this period isn't full yet.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            if period == .year {
                Text("Heart-rate data goes back 90 days. Older nights are scored without the heart-rate dip part, so compare their scores with care.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
        }
        .zdraveCard()
    }

    private func tile(_ label: String, _ value: String?, note: String? = nil, term: GlossaryTerm? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value ?? "--").font(Theme.numeral(20))
            HStack(spacing: 0) {
                Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
                if let term { InfoButton(term: term) }
            }
            if let note { Text(note).font(.caption2).foregroundStyle(Theme.textTertiary) }
        }
    }

    // MARK: Schedule and stages

    private var scheduleChart: some View {
        let data = buckets(chartGrouping)
        let unit: Calendar.Component = chartGrouping == .month ? .month : chartGrouping == .week ? .weekOfYear : .day
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Schedule", trailing: "fell asleep → woke up")
            Chart(data) { b in
                BarMark(x: .value("Date", b.date, unit: unit), yStart: .value("Fell asleep", b.start), yEnd: .value("Woke up", b.end))
                    .foregroundStyle(Theme.sleep.opacity(0.85))
                    .cornerRadius(3)
            }
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .stride(by: 120)) { v in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel { Text(Fmt.clock(minuteOfDay: v.as(Double.self) ?? 0)) }
                }
            }
            .chartXAxis { xAxis }
            .frame(height: 200)
            Text("Each bar runs from falling asleep (top) to waking up (bottom). Bars at the same height = a steady schedule.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .zdraveCard()
    }

    private var stagesCard: some View {
        let staged = nights.filter { $0.deep != nil && $0.rem != nil }
        let asleep = Self.mean(staged.map(\.asleep)) ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Stages", trailing: "average night")
            if staged.isEmpty {
                Text("No stage data in this period.").font(.caption).foregroundStyle(Theme.textTertiary)
            } else {
                HStack {
                    stage("Deep", Self.mean(staged.compactMap(\.deep)), of: asleep, color: Theme.sleep)
                    stage("REM", Self.mean(staged.compactMap(\.rem)), of: asleep, color: Theme.energy)
                    stage("Light", Self.mean(staged.compactMap(\.light)), of: asleep, color: Theme.strain)
                    stage("Awake", Self.mean(staged.map(\.awake)), of: nil, color: Theme.recoveryMid)
                }
                Text("Wrist trackers estimate stages less reliably than total sleep; read them as rough trends.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
        }
        .zdraveCard()
    }

    private func stage(_ name: String, _ minutes: Double?, of total: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) { Circle().fill(color).frame(width: 7, height: 7); Text(name).font(.caption2).foregroundStyle(Theme.textTertiary) }
            Text(minutes.map { Fmt.hm(minutes: $0) } ?? "--").font(.subheadline.weight(.semibold).monospacedDigit())
            if let m = minutes, let total, total > 0 {
                Text("\(Int((m / total * 100).rounded()))%").font(.caption2).foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Helpers

    static func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }

    static func sd(_ xs: [Double]) -> Double? {
        guard xs.count > 1, let m = mean(xs) else { return nil }
        return (xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(xs.count - 1)).squareRoot()
    }

    static func dayLabel(_ day: CivilDay) -> String { format(day, "EEE d MMM") }
    static func shortLabel(_ day: CivilDay) -> String { format(day, "d MMM") }
    static func yearLabel(_ day: CivilDay) -> String { format(day, "d MMM yyyy") }

    private static func format(_ day: CivilDay, _ template: String) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: day.utcMidnight)
    }
}
