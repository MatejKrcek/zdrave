import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

struct VirtualAgeDetailView: View {
    let day: CivilDay
    @Environment(\.modelContext) private var context
    @State private var data: DayData?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let va = data?.virtualAge {
                    hero(va)
                    habits(va)
                    if !va.recommendations.isEmpty { recommendations(va) }
                    trend
                    ExplainSection(result: va.breakdown, valueColumn: "z", pointsUnit: "yrs")
                    MetricGuideCard(term: .virtualAge, level: MetricLevel.of(va.virtualAge, low: va.chronologicalAge - 0.5,
                                                                              high: va.chronologicalAge + 0.5),
                                    levelContext: "You")
                    method
                } else {
                    Text("Add your birth date in Settings to see your virtual age.")
                        .foregroundStyle(Theme.textSecondary).padding(.top, 60)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Virtual Age")
        .navigationBarTitleDisplayMode(.inline)
        .task { data = DayData.load(day, context: context, historyDays: 90) }
    }

    private func hero(_ va: VirtualAgeResult) -> some View {
        let younger = va.delta < 0
        let color = younger ? Theme.recoveryHigh : Theme.stress
        return VStack(spacing: 8) {
            Text("VIRTUAL AGE").font(Theme.label).foregroundStyle(Theme.textTertiary)
            Text(String(format: "%.1f", va.virtualAge)).font(Theme.numeral(72)).foregroundStyle(Theme.age)
            HStack(spacing: 8) {
                Text(String(format: "%@%.1f years", younger ? "−" : "+", abs(va.delta)))
                    .font(.headline).foregroundStyle(color)
                Text("vs. your age \(String(format: "%.1f", va.chronologicalAge))").font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            DefinitionLine(term: .virtualAge)
            HStack(spacing: 6) {
                Image(systemName: va.paceDirection == "improving" ? "arrow.down.right" : va.paceDirection == "worsening" ? "arrow.up.right" : "arrow.right")
                Text("Pace of aging: \(va.paceDirection) (\(String(format: "%+.1f", va.pace)) yrs over the last 30 days)")
            }
            .font(.caption)
            .foregroundStyle(va.paceDirection == "improving" ? Theme.recoveryHigh : va.paceDirection == "worsening" ? Theme.stress : Theme.textSecondary)
            HStack(spacing: 0) { Text(GlossaryTerm.pace.short).font(.caption2).foregroundStyle(Theme.textTertiary); InfoButton(term: .pace) }
            if va.calibrating {
                Text("Calibrating - \(va.daysAvailable) of 14 days of data.").font(.caption).foregroundStyle(Theme.recoveryMid)
            }
        }
        .frame(maxWidth: .infinity)
        .zdraveCard()
    }

    private func habits(_ va: VirtualAgeResult) -> some View {
        let maxAbs = max(va.rows.map { abs($0.years) }.max() ?? 1, 0.5)
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel(text: "Your habits", trailing: "\(va.metricsUsed) of 9 measured · 180 days")
            ForEach(va.rows, id: \.key) { row in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(row.label).font(.subheadline).foregroundStyle(row.source == "neutral" ? Theme.textTertiary : Theme.textPrimary)
                        Spacer()
                        Text(row.source == "neutral" ? "no data" : String(format: "%@%.2f yrs", row.years > 0 ? "+" : row.years < 0 ? "−" : "", abs(row.years)))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(row.years > 0.05 ? Theme.stress : row.years < -0.05 ? Theme.recoveryHigh : Theme.textSecondary)
                    }
                    GeometryReader { geo in
                        let half = geo.size.width / 2
                        let w = half * CGFloat(abs(row.years) / maxAbs)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.cardRaised).frame(height: 6)
                            Rectangle().fill(Theme.hairline).frame(width: 1, height: 12).offset(x: half)
                            Capsule().fill(row.years > 0 ? Theme.stress : Theme.recoveryHigh)
                                .frame(width: max(w, row.source == "neutral" ? 0 : 3), height: 6)
                                .offset(x: row.years >= 0 ? half : half - w)
                        }
                    }
                    .frame(height: 12)
                    Text(detail(row)).font(.caption2).foregroundStyle(Theme.textTertiary)
                }
            }
            Text("Green bars make you younger, orange ones older. Missing data counts as 0, never as a penalty.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .zdraveCard()
    }

    private func detail(_ row: VirtualAgeResult.Row) -> String {
        func fmt(_ v: Double) -> String {
            switch row.unit {
            case "min": return Fmt.hm(minutes: v)
            case "steps": return Int(v.rounded()).formatted()
            case "bpm", "ml/kg/min", "FFMI": return String(format: "%.1f %@", v, row.unit)
            default: return "\(Int(v.rounded())) \(row.unit)"
            }
        }
        let avg = row.average.map(fmt) ?? "—"
        let ref = row.reference.map(fmt) ?? "—"
        let overlap = row.overlap.map { String(format: " · ×%.1f overlap with VO₂max", $0) } ?? ""
        return "yours \(avg) · reference \(ref)\(overlap)"
    }

    private func recommendations(_ va: VirtualAgeResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Do this next")
            ForEach(va.recommendations, id: \.text) { r in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.forward.circle.fill").foregroundStyle(Theme.age)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text).font(.subheadline)
                        if let y = r.years { Text(String(format: "worth up to %.1f years", y)).font(.caption2).foregroundStyle(Theme.textTertiary) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }

    private var trend: some View {
        let points = (data?.history ?? []).compactMap { s -> (Date, Double)? in
            guard let v = s.virtualAge, let d = CivilDay(s.day) else { return nil }
            return (d.utcMidnight, v)
        }
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Last 90 days")
            Chart(points, id: \.0) {
                LineMark(x: .value("Day", $0.0), y: .value("Virtual age", $0.1)).foregroundStyle(Theme.age).interpolationMethod(.monotone)
                if let age = data?.virtualAge?.chronologicalAge {
                    RuleMark(y: .value("Age", age)).foregroundStyle(Theme.textTertiary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 140)
        }
        .zdraveCard()
    }

    private var method: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Method")
            Text("Nine habits, each compared with an evidence-based reference over the last 180 days and capped so no single habit dominates: sleep duration (U-curve), sleep regularity, daily steps, moderate and hard cardio vs. WHO weekly targets, strength training, resting heart rate, VO₂max and lean mass. When VO₂max is known, resting HR and zone minutes are scaled down because they carry the same cardiovascular signal. Pace compares the last 30 days with the 180-day picture. Same model as your Scriptable widget.")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
        .zdraveCard()
    }
}
