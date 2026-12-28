import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// One overnight vital over a day, week, month, 3 months or a year, against the person's normal band.
struct VitalDetailView: View {
    let metric: VitalMetric
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @State private var period: SleepView.Period = {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "ZDHealthPeriod"), let p = SleepView.Period(rawValue: raw) { return p }
        #endif
        return .week
    }()
    @State private var back = 0
    @State private var today = HealthStore.today
    /// Daily values inside the window (for D: the 7 days ending on the shown day).
    @State private var points: [VitalPoint] = []
    @State private var band: NormalBand?
    @State private var loaded = false

    private var window: PeriodWindow { PeriodWindow(period: period, back: back, today: today) }

    /// One chart point: a day (D, W, M), a week (3M) or a month (Y).
    private struct Bucket: Identifiable {
        let day: CivilDay
        let value: Double
        let count: Int
        let date: Date
        var id: String { day.description }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                PeriodControls(period: $period, back: $back, window: window)
                if loaded && points.isEmpty {
                    HealthEmptyCard(text: "No data for this period yet.",
                                    note: "Overnight vitals arrive after a night with the watch on.")
                } else if !points.isEmpty {
                    chartCard
                    statsCard
                }
                aboutCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .defaultScrollAnchor(DebugFlags.scrollBottom ? .bottom : nil)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(metric.shortTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(period.rawValue)|\(back)") { reload() }
        .onChange(of: sync.scoresVersion) { reload() }
    }

    // MARK: Data

    private func reload() {
        today = HealthStore.today
        let w = PeriodWindow(period: period, back: back, today: today)
        let from = period == .day ? w.end.adding(days: -6) : w.start
        points = HealthStore.points(metric, HealthStore.vitals(from: from, to: w.end, context: context))
        band = HealthStore.band(metric, asOf: w.end, context: context)
        loaded = true
    }

    private var dayValue: Double? { points.first { $0.day == window.end }?.value }

    private var buckets: [Bucket] {
        let w = window
        let groups = Dictionary(grouping: points) { w.bucket($0.day) }
        return groups.map { day, ps in
            Bucket(day: day, value: HealthStore.mean(ps.map(\.value)) ?? 0, count: ps.count, date: w.midDate(day))
        }
        .sorted { $0.day < $1.day }
    }

    private var chartStart: CivilDay { period == .day ? window.end.adding(days: -6) : window.start }

    // MARK: Cards

    private var chartCard: some View {
        let data = buckets
        return VStack(alignment: .leading, spacing: 12) {
            header
            Chart {
                bandMark
                ForEach(data) { b in
                    LineMark(x: .value("Date", b.date), y: .value(metric.shortTitle, b.value))
                        .foregroundStyle(Theme.textSecondary)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Date", b.date), y: .value(metric.shortTitle, b.value))
                        .foregroundStyle(color(b.value))
                        .symbolSize(highlight(b) ? 70 : (period == .month || period == .quarter ? 22 : 34))
                }
            }
            .chartXScale(domain: HealthStore.chartDate(chartStart)...HealthStore.chartDate(window.end.adding(days: 1)))
            .chartYScale(domain: yDomain(data.map(\.value)))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel { Text(v.as(Double.self).map { metric.number($0) } ?? "") }
                }
            }
            .chartXAxis { xAxis }
            .frame(height: 200)
            HStack(spacing: 12) {
                legendSwatch(Theme.recoveryHigh.opacity(0.35), "Your normal range")
                legendDot(Theme.recoveryMid, "Outside it")
            }
            if band == nil {
                Text("Your normal range appears once there are enough nights to set a baseline.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
        }
        .zdraveCard()
    }

    @ViewBuilder private var header: some View {
        if period == .day {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(dayValue.map { metric.number($0) } ?? "--").font(Theme.numeral(40))
                    Text(metric == .spo2 ? "%" : metric.unit).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                Text(dayValue == nil ? "No value for this night · last 7 days below" : "That night · last 7 days below")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            }
        } else {
            let avg = HealthStore.mean(points.map(\.value))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(avg.map { metric.number($0) } ?? "--").font(Theme.numeral(40))
                    Text((metric == .spo2 ? "%" : metric.unit) + " average").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                Text(window.bucketName).font(.caption).foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var statsCard: some View {
        let xs = points.map(\.value)
        let inBand = band.map { b in xs.filter { b.contains($0) }.count }
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: period == .day ? "Last 7 days" : "This period",
                         trailing: "\(xs.count) of \(period == .day ? 7 : period.days) nights")
            HStack {
                stat("Lowest", xs.min())
                stat("Average", HealthStore.mean(xs))
                stat("Highest", xs.max())
            }
            if let band {
                Text("Normal range \(metric.number(band.low))–\(metric.format(band.high))"
                     + (inBand.map { " · \($0) of \(xs.count) nights inside it" } ?? ""))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .zdraveCard()
    }

    /// What the metric is, why it matters, and what above / below your normal range means; the case that applies to
    /// the latest night is highlighted.
    private var aboutCard: some View {
        let latest = dayValue ?? points.max { $0.day < $1.day }?.value
        return MetricGuideCard(term: metric.term, level: MetricLevel.of(latest, low: band?.low, high: band?.high),
                               levelContext: "Last night")
    }

    // MARK: Chart parts

    @ChartContentBuilder private var bandMark: some ChartContent {
        if let band {
            RectangleMark(
                xStart: .value("Start", HealthStore.chartDate(chartStart)),
                xEnd: .value("End", HealthStore.chartDate(window.end.adding(days: 1))),
                yStart: .value("Low", band.low), yEnd: .value("High", band.high)
            )
            .foregroundStyle(Theme.recoveryHigh.opacity(0.16))
        }
    }

    private var xAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: period == .day || period == .week ? 7 : 5)) { _ in
            AxisGridLine().foregroundStyle(Theme.hairline)
            AxisValueLabel(format: xFormat)
        }
    }

    private var xFormat: Date.FormatStyle {
        switch period {
        case .day, .week: .dateTime.weekday(.narrow)
        case .year: .dateTime.month(.abbreviated)
        default: .dateTime.day().month(.abbreviated)
        }
    }

    private func yDomain(_ values: [Double]) -> ClosedRange<Double> {
        var xs = values
        if let band { xs += [band.low, band.high] }
        guard let lo = xs.min(), let hi = xs.max() else { return 0...1 }
        let pad = max((hi - lo) * 0.15, metric == .rhr || metric == .hrv ? 2 : 0.2)
        return (lo - pad)...(hi + pad)
    }

    private func color(_ v: Double) -> Color {
        guard let band else { return Theme.textPrimary }
        return band.contains(v) ? Theme.textPrimary : Theme.recoveryMid
    }

    private func highlight(_ b: Bucket) -> Bool { period == .day && b.day == window.end }

    private func stat(_ label: String, _ v: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v.map { metric.number($0) } ?? "--").font(Theme.numeral(22))
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legendSwatch(_ c: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 12, height: 8)
            Text(text).font(.caption2).foregroundStyle(Theme.textTertiary)
        }
    }

    private func legendDot(_ c: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(text).font(.caption2).foregroundStyle(Theme.textTertiary)
        }
    }
}
