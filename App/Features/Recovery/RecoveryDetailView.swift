import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

struct RecoveryDetailView: View {
    let day: CivilDay
    @Environment(\.modelContext) private var context
    @State private var data: DayData?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let data, let r = data.recovery {
                    hero(r)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 2) { SectionLabel(text: "What moved your score", trailing: "vs. your average (\(averageLabel))"); InfoButton(term: .points) }
                        Text("Each bar shows how many points that signal added (green) or took away (red) compared with your average night. Tap ⓘ next to a signal for what it is.")
                            .font(.caption2).foregroundStyle(Theme.textTertiary)
                        ContributionBars(terms: r.terms)
                    }
                    .zdraveCard()
                    trend(data)
                    ExplainSection(result: r)
                    MetricGuideCard(term: .recovery, level: r.value.map { $0 >= 67 ? .higher : $0 <= 33 ? .lower : .normal },
                                    levelContext: "Today")
                    methodology
                } else {
                    Text("No recovery for this day yet.").foregroundStyle(Theme.textSecondary).padding(.top, 60)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Recovery")
        .navigationBarTitleDisplayMode(.inline)
        .task { data = DayData.load(day, context: context, historyDays: 30) }
    }

    private var averageLabel: String {
        let c = ScoringConfig.bundled.recovery
        return "\(Int(RecoveryEngine.logistic(0, k: c.logisticK, b: c.logisticB).rounded()))"
    }

    private func hero(_ r: ScoreResult) -> some View {
        let color = r.state == .ok ? r.band.recoveryColor : Theme.calibrating
        return VStack(spacing: 10) {
            ArcGauge(progress: (r.value ?? 0) / 100, color: color, value: r.displayValue, unit: r.value != nil ? "%" : "",
                     caption: r.recoveryHeadline)
                .frame(width: 230, height: 230)
            Text(r.recoveryAdvice).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(Theme.textSecondary)
            DefinitionLine(term: .recovery)
            if r.state == .calibrating {
                ProgressView(value: r.calibrationProgress).tint(Theme.calibrating)
            }
            bandsLegend
        }
        .frame(maxWidth: .infinity)
        .zdraveCard()
    }

    private var bandsLegend: some View {
        let b = ScoringConfig.bundled.recovery.bands
        return HStack(spacing: 14) {
            legend(Theme.recoveryLow, "1–\(Int(b.medium) - 1)")
            legend(Theme.recoveryMid, "\(Int(b.medium))–\(Int(b.high) - 1)")
            legend(Theme.recoveryHigh, "\(Int(b.high))–100")
        }
        .font(.caption2)
        .foregroundStyle(Theme.textTertiary)
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Circle().fill(c).frame(width: 7, height: 7); Text(t) }
    }

    private func trend(_ data: DayData) -> some View {
        let points = data.history.compactMap { s -> (String, Double)? in s.recovery.map { (s.day, $0) } }
        let c = ScoringConfig.bundled.recovery.bands
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Last 30 days", trailing: points.isEmpty ? nil : "avg \(Int((points.map(\.1).reduce(0, +) / Double(points.count)).rounded()))%")
            Chart(points, id: \.0) { p in
                BarMark(x: .value("Day", String(p.0.suffix(5))), y: .value("Recovery", p.1), width: .ratio(0.7))
                    .foregroundStyle(p.1 >= c.high ? Theme.recoveryHigh : p.1 >= c.medium ? Theme.recoveryMid : Theme.recoveryLow)
                    .cornerRadius(3)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: [0, 34, 67, 100]) { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel() } }
            .frame(height: 150)
        }
        .zdraveCard()
    }

    private var methodology: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Method")
            Text("""
            Each overnight signal is compared with your own baseline: an exponentially weighted mean of the last ~30 nights and the spread (SD) of the last 60. HRV is compared on a log scale. Higher resting heart rate, faster breathing and a warmer-than-usual skin temperature count against you; a cooler night earns no bonus. The weighted average of these z-scores (S) is mapped through an S-curve so your normal night lands around \(averageLabel).
            """)
            .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
        .zdraveCard()
    }
}
