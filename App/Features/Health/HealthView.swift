import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// The Health tab: heart rate and the overnight vitals, each with today's value and the last 7 days.
struct HealthView: View {
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @State private var path = NavigationPath()
    @State private var today = HealthStore.today
    @State private var week: [CivilDay] = []
    @State private var points: [VitalMetric: [VitalPoint]] = [:]
    @State private var bands: [VitalMetric: NormalBand] = [:]
    @State private var hrRanges: [DailyHRRange] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 12) {
                    NavigationLink(value: HealthRoute.heartRate) { heartRateCard }
                        .buttonStyle(.plain)
                    ForEach(VitalMetric.allCases) { m in
                        NavigationLink(value: HealthRoute.vital(m)) { vitalCard(m) }
                            .buttonStyle(.plain)
                    }
                    Text("The green band is your normal range: your personal baseline ± one standard deviation.")
                        .font(.caption2).foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Health")
            .navigationDestination(for: HealthRoute.self) { route in
                switch route {
                case .heartRate: HeartRateDetailView()
                case .vital(let m): VitalDetailView(metric: m)
                }
            }
        }
        .task {
            #if DEBUG
            // Simulator screenshots: `-ZDHealthOpen heartRate` (or a VitalMetric raw value) opens that detail.
            if let raw = UserDefaults.standard.string(forKey: "ZDHealthOpen"), path.isEmpty {
                if raw == "heartRate" { path.append(HealthRoute.heartRate) }
                else if let m = VitalMetric(rawValue: raw) { path.append(HealthRoute.vital(m)) }
            }
            #endif
            await reload()
        }
        .onChange(of: sync.scoresVersion) { Task { await reload() } }
    }

    // MARK: Data

    private func reload() async {
        let t = HealthStore.today
        let from = t.adding(days: -6)
        let rows = HealthStore.vitals(from: from, to: t, context: context)
        var p: [VitalMetric: [VitalPoint]] = [:]
        var b: [VitalMetric: NormalBand] = [:]
        for m in VitalMetric.allCases {
            p[m] = HealthStore.points(m, rows)
            b[m] = HealthStore.band(m, asOf: t, context: context)
        }
        today = t
        week = (0..<7).map { from.adding(days: $0) }
        points = p
        bands = b
        loaded = true
        hrRanges = await HealthStore.dailyRanges(from: from, to: t, container: context.container)
    }

    // MARK: Cards

    private var heartRateCard: some View {
        let latest = hrRanges.last
        return card(
            title: "Heart rate",
            value: latest.map { "\($0.low)–\($0.high)" },
            unit: "bpm",
            day: latest?.day
        ) {
            WeekRangeChart(week: week, today: today, ranges: hrRanges)
        }
    }

    private func vitalCard(_ m: VitalMetric) -> some View {
        let latest = points[m]?.last
        return card(
            title: m.title,
            value: latest.map { m.number($0.value) },
            unit: m == .spo2 ? "%" : m.unit,
            day: latest?.day
        ) {
            WeekLineChart(week: week, today: today, points: points[m] ?? [], band: bands[m])
        }
    }

    private func card<C: View>(title: String, value: String?, unit: String, day: CivilDay?,
                               @ViewBuilder chart: () -> C) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value).font(Theme.numeral(30)).foregroundStyle(Theme.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(unit).font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Text(day.map(HealthStore.relativeLabel) ?? "").font(.caption).foregroundStyle(Theme.textTertiary)
                } else {
                    Text(loaded ? "No data yet" : " ").font(.subheadline).foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            chart().frame(width: 150, height: 86)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.textTertiary)
        }
        .frame(minHeight: 96)
        .contentShape(Rectangle())
        .zdraveCard()
    }
}

// MARK: - Mini 7-day charts

/// Weekday letters under a 7-slot mini chart, today's letter highlighted.
private struct WeekAxis {
    let week: [CivilDay]
    let today: CivilDay

    @AxisContentBuilder var content: some AxisContent {
        AxisMarks(values: (0..<7).map(Double.init)) { v in
            AxisValueLabel(centered: false) {
                if let i = v.as(Double.self).map({ Int($0.rounded()) }), week.indices.contains(i) {
                    Text(HealthStore.weekdayLetter(week[i]))
                        .font(.caption2.weight(week[i] == today ? .bold : .regular))
                        .foregroundStyle(week[i] == today ? Theme.textPrimary : Theme.textTertiary)
                }
            }
        }
    }
}

/// Small line chart of one value per day, with the normal band behind it.
struct WeekLineChart: View {
    let week: [CivilDay]
    let today: CivilDay
    let points: [VitalPoint]
    let band: NormalBand?

    private var indexed: [(Int, Double)] {
        points.compactMap { p in week.firstIndex(of: p.day).map { ($0, p.value) } }
    }

    private var domain: ClosedRange<Double> {
        var xs = indexed.map(\.1)
        if let band { xs += [band.low, band.high] }
        guard let lo = xs.min(), let hi = xs.max() else { return 0...1 }
        let pad = max((hi - lo) * 0.15, 0.1)
        return (lo - pad)...(hi + pad)
    }

    var body: some View {
        Chart {
            bandMark
            ForEach(indexed, id: \.0) { i, v in
                LineMark(x: .value("Day", Double(i)), y: .value("Value", v))
                    .foregroundStyle(Theme.textSecondary)
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Day", Double(i)), y: .value("Value", v))
                    .foregroundStyle(band.map { $0.contains(v) } ?? true ? Theme.textPrimary : Theme.recoveryMid)
                    .symbolSize(week.indices.contains(i) && week[i] == today ? 40 : 22)
            }
        }
        .chartXScale(domain: -0.5...6.5)
        .chartYScale(domain: domain)
        .chartYAxis(.hidden)
        .chartXAxis { WeekAxis(week: week, today: today).content }
    }

    @ChartContentBuilder private var bandMark: some ChartContent {
        if let band {
            RectangleMark(xStart: .value("s", -0.5), xEnd: .value("e", 6.5),
                          yStart: .value("low", band.low), yEnd: .value("high", band.high))
                .foregroundStyle(Theme.recoveryHigh.opacity(0.16))
        }
    }
}

/// Small floating-bar chart of each day's heart-rate min–max.
struct WeekRangeChart: View {
    let week: [CivilDay]
    let today: CivilDay
    let ranges: [DailyHRRange]

    private var indexed: [(Int, DailyHRRange)] {
        ranges.compactMap { r in week.firstIndex(of: r.day).map { ($0, r) } }
    }

    var body: some View {
        Chart {
            ForEach(indexed, id: \.0) { i, r in
                BarMark(x: .value("Day", Double(i)), yStart: .value("Low", r.low), yEnd: .value("High", r.high), width: 6)
                    .foregroundStyle(Theme.recoveryLow.opacity(week[i] == today ? 1 : 0.6))
                    .clipShape(Capsule())
            }
        }
        .chartXScale(domain: -0.5...6.5)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis(.hidden)
        .chartXAxis { WeekAxis(week: week, today: today).content }
    }
}
