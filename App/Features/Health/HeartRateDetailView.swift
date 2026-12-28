import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// Heart rate over a day (minute by minute, with zones) or over longer periods (daily min–max + resting HR).
struct HeartRateDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @State private var period: SleepView.Period = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "ZDHealthPeriod"), let p = SleepView.Period(rawValue: raw) { return p }
        #endif
        return .day
    }()
    @State private var back = 0
    @State private var today = HealthStore.today
    @State private var loaded = false
    // D
    @State private var minutes: [HRMinutePoint] = []
    @State private var strain: StrainResult?
    // W / M / 3M / Y
    @State private var ranges: [DailyHRRange] = []
    @State private var resting: [VitalPoint] = []

    private var window: PeriodWindow { PeriodWindow(period: period, back: back, today: today) }
    private static let heart = Theme.recoveryLow

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                PeriodControls(period: $period, back: $back, window: window)
                if period == .day {
                    dayContent
                } else {
                    rangeContent
                }
                MetricGuideCard(term: .heartRate)
                MetricGuideCard(term: .hrZones)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Heart rate")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(period.rawValue)|\(back)") {
            ranges = []
            resting = []
            minutes = []
            loaded = false
            await reload()
        }
        .onChange(of: sync.scoresVersion) { Task { await reload() } }
    }

    // MARK: Data

    private func reload() async {
        today = HealthStore.today
        let w = PeriodWindow(period: period, back: back, today: today)
        if period == .day {
            minutes = HealthStore.minutes(of: w.end, context: context)
            strain = HealthStore.strain(of: w.end, context: context)
            loaded = true
            return
        }
        resting = HealthStore.points(.rhr, HealthStore.vitals(from: w.start, to: w.end, context: context))
        let r = await HealthStore.dailyRanges(from: w.start, to: w.end, container: context.container)
        // Ignore a result for a period the person already moved away from.
        guard w == PeriodWindow(period: period, back: back, today: today) else { return }
        ranges = r
        loaded = true
    }

    // MARK: - Day

    private var dayLow: Int? { minutes.map(\.low).filter { $0 > 0 }.min() }
    private var dayHigh: Int? { minutes.map(\.high).max() }

    @ViewBuilder private var dayContent: some View {
        if minutes.isEmpty {
            if loaded {
                HealthEmptyCard(text: "No data for this period yet.",
                                note: "Minute heart rate is kept for about 90 days.")
            }
        } else {
            dayChartCard
            zonesCard
        }
    }

    private var dayChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(dayLow ?? 0)–\(dayHigh ?? 0)").font(Theme.numeral(40))
                    Text("bpm").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                if let sub = highSubtitle {
                    Text(sub).font(.caption).foregroundStyle(Theme.textTertiary)
                }
            }
            Chart {
                zoneLines
                ForEach(minutes) { m in
                    LineMark(x: .value("Hour", m.hour), y: .value("bpm", m.avg), series: .value("Segment", m.segment))
                        .foregroundStyle(Self.heart)
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }
            }
            .chartXScale(domain: 0.0...24.0)
            .chartYScale(domain: dayYDomain)
            .chartXAxis {
                AxisMarks(values: [0.0, 5.0, 10.0, 15.0, 20.0]) { v in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel { Text(String(format: "%02d:00", Int((v.as(Double.self) ?? 0).rounded()))) }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: yAxisValues) { v in
                    AxisValueLabel { Text("\(Int((v.as(Double.self) ?? 0).rounded()))") }
                }
            }
            .frame(height: 220)
            if let zones = strain?.zones {
                zoneLegend(zones)
            }
        }
        .zdraveCard()
    }

    private var highSubtitle: String? {
        guard let high = dayHigh else { return nil }
        guard let zones = strain?.zones else { return "High of \(high) bpm" }
        let z = zones.zone(for: Double(high))
        return z == 0 ? "High of \(high) bpm, below your zones"
            : "High of \(high) bpm in the \(HRZoneStyle.names[z]) zone"
    }

    private var dayYDomain: ClosedRange<Double> {
        var lo = minutes.map(\.avg).min() ?? 40
        var hi = minutes.map(\.avg).max() ?? 120
        if let b = strain?.zones.lowerBounds { lo = min(lo, b.first ?? lo); hi = max(hi, (b.last ?? hi) + 5) }
        return (lo - 5)...(hi + 5)
    }

    private var yAxisValues: [Double] {
        if let b = strain?.zones.lowerBounds, !b.isEmpty { return b }
        let d = dayYDomain
        return stride(from: (d.lowerBound / 20).rounded(.up) * 20, through: d.upperBound, by: 20).map { $0 }
    }

    @ChartContentBuilder private var zoneLines: some ChartContent {
        if let bounds = strain?.zones.lowerBounds {
            ForEach(Array(bounds.enumerated()), id: \.offset) { i, b in
                RuleMark(y: .value("Zone \(i + 1)", b))
                    .foregroundStyle(HRZoneStyle.colors[min(i + 1, 5)].opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
        }
    }

    private func zoneLegend(_ zones: HRZones) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading),
                            GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(zones.lowerBounds.enumerated()), id: \.offset) { i, b in
                HStack(spacing: 5) {
                    Capsule().fill(HRZoneStyle.colors[min(i + 1, 5)]).frame(width: 10, height: 3)
                    Text("\(HRZoneStyle.names[min(i + 1, 5)]) \(Int(b.rounded()))+").font(.caption2).foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    @ViewBuilder private var zonesCard: some View {
        if let s = strain, s.zoneMinutes.count == 6 {
            let total = max(s.zoneMinutes.reduce(0, +), 1)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 2) {
                    SectionLabel(text: "Time in heart-rate zones", trailing: s.zones.method.title)
                    InfoButton(term: .hrZones)
                }
                ForEach([5, 4, 3, 2, 1, 0], id: \.self) { z in
                    zoneRow(z, minutes: s.zoneMinutes[z], total: total)
                }
                Text("Share of the minutes your watch measured heart rate that day.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            .zdraveCard()
        } else if loaded {
            HealthEmptyCard(text: "Heart-rate zones appear once this day is scored.")
        }
    }

    private func zoneRow(_ z: Int, minutes: Int, total: Int) -> some View {
        let share = Double(minutes) / Double(total)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(HRZoneStyle.names[z]).font(.subheadline.weight(.semibold))
                Text("• \(Int((share * 100).rounded()))% • \(minutes < 60 ? "\(minutes) min" : Fmt.hm(minutes: Double(minutes)))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                Spacer()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.cardRaised)
                    Capsule().fill(HRZoneStyle.colors[z]).frame(width: max(geo.size.width * share, minutes > 0 ? 3 : 0))
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: - Week / month / 3 months / year

    private struct RangeBucket: Identifiable {
        let day: CivilDay
        let low: Int?
        let high: Int?
        let rhr: Double?
        let date: Date
        var id: String { day.description }
    }

    private var rangeBuckets: [RangeBucket] {
        let w = window
        let rangeGroups = Dictionary(grouping: ranges) { w.bucket($0.day) }
        let rhrGroups = Dictionary(grouping: resting) { w.bucket($0.day) }
        let days = Set(rangeGroups.keys).union(rhrGroups.keys)
        return days.map { d in
            let rs = rangeGroups[d] ?? []
            return RangeBucket(day: d, low: rs.map(\.low).min(), high: rs.map(\.high).max(),
                               rhr: HealthStore.mean((rhrGroups[d] ?? []).map(\.value)), date: w.midDate(d))
        }
        .sorted { $0.day < $1.day }
    }

    @ViewBuilder private var rangeContent: some View {
        if ranges.isEmpty && resting.isEmpty {
            if loaded {
                HealthEmptyCard(text: "No data for this period yet.",
                                note: "Minute heart rate is kept for about 90 days; resting heart rate goes back further.")
            }
        } else {
            rangeChartCard
            rangeStatsCard
        }
    }

    private var rangeChartCard: some View {
        let data = rangeBuckets
        let avgRHR = HealthStore.mean(resting.map(\.value))
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(avgRHR.map { "\(Int($0.rounded()))" } ?? "--").font(Theme.numeral(40))
                    Text("bpm average resting").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                Text("Bars = daily low to high, dots = resting heart rate · \(window.bucketName)")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            }
            Chart {
                ForEach(data) { b in rangeMarks(b) }
            }
            .chartXScale(domain: HealthStore.chartDate(window.start)...HealthStore.chartDate(window.end.adding(days: 1)))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel()
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: period == .week ? 7 : 5)) { _ in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel(format: xFormat)
                }
            }
            .frame(height: 220)
            if window.start < HealthStore.today.adding(days: -88) {
                Text("Minute heart rate is kept for about 90 days, so older days show only resting heart rate.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
        }
        .zdraveCard()
    }

    @ChartContentBuilder private func rangeMarks(_ b: RangeBucket) -> some ChartContent {
        if let lo = b.low, let hi = b.high {
            BarMark(x: .value("Date", b.date), yStart: .value("Low", lo), yEnd: .value("High", hi), width: .fixed(barWidth))
                .foregroundStyle(Self.heart.opacity(0.55))
                .clipShape(Capsule())
        }
        if let r = b.rhr {
            PointMark(x: .value("Date", b.date), y: .value("Resting", r))
                .foregroundStyle(Theme.textPrimary)
                .symbolSize(period == .month || period == .quarter ? 16 : 26)
        }
    }

    private var barWidth: CGFloat {
        switch period {
        case .week: 14
        case .month: 5
        case .quarter: 10
        case .year: 12
        case .day: 4
        }
    }

    private var xFormat: Date.FormatStyle {
        switch period {
        case .day, .week: .dateTime.weekday(.narrow)
        case .year: .dateTime.month(.abbreviated)
        default: .dateTime.day().month(.abbreviated)
        }
    }

    private var rangeStatsCard: some View {
        let rhr = resting.map(\.value)
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "This period")
            HStack {
                stat("Lowest", ranges.map(\.low).min().map { "\($0)" })
                stat("Highest", ranges.map(\.high).max().map { "\($0)" })
                stat("Avg resting", HealthStore.mean(rhr).map { "\(Int($0.rounded()))" })
            }
            Text("Lowest and highest are single minutes from the watch; resting heart rate is the steady overnight value.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .zdraveCard()
    }

    private func stat(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "--").font(Theme.numeral(22))
                Text("bpm").font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
