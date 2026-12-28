import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

struct StrainDetailView: View {
    let day: CivilDay
    @Environment(\.modelContext) private var context
    @State private var data: DayData?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let data, let s = data.strain {
                    hero(s)
                    zonesCard(s)
                    if !s.workouts.isEmpty || !data.hrr.isEmpty { workoutsCard(s, hrr: data.hrr) }
                    trend(data)
                    ExplainSection(result: s.breakdown, valueColumn: "zone", pointsUnit: "load")
                    MetricGuideCard(term: .strain, level: MetricLevel.of(s.strain, low: s.targetLow, high: s.targetHigh),
                                    levelContext: "Today")
                    method(s)
                } else {
                    Text("No strain for this day yet.").foregroundStyle(Theme.textSecondary).padding(.top, 60)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Strain")
        .navigationBarTitleDisplayMode(.inline)
        .task { data = DayData.load(day, context: context, historyDays: 30) }
    }

    private func hero(_ s: StrainResult) -> some View {
        VStack(spacing: 10) {
            StrainRing(strain: s.breakdown.value, targetLow: s.targetLow, targetHigh: s.targetHigh, size: 200, lineWidth: 18)
            DefinitionLine(term: .strain)
            if let lo = s.targetLow, let hi = s.targetHigh {
                HStack(spacing: 2) {
                    Text("Target today \(Int(lo.rounded()))–\(Int(hi.rounded()))%").font(.headline).foregroundStyle(Theme.strain)
                    InfoButton(term: .targetStrain)
                }
                Text("The lighter arc on the ring. \(GlossaryTerm.targetStrain.short)").font(.caption2).foregroundStyle(Theme.textTertiary)
                    .multilineTextAlignment(.center)
                Text(targetAdvice(s, lo, hi)).font(.subheadline).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            }
            Divider().overlay(Theme.hairline)
            HStack(alignment: .top, spacing: 14) {
                DefinedStat(term: .activeStrain, value: "\(Int(s.activeStrain.rounded()))%", label: "Active", color: Theme.strain)
                DefinedStat(term: .passiveStrain, value: "\(Int(s.passiveStrain.rounded()))%", label: "Passive", color: Theme.strain.opacity(0.7))
                DefinedStat(term: .load, value: "\(Int(s.load.rounded()))", label: "Load")
            }
        }
        .frame(maxWidth: .infinity)
        .zdraveCard()
    }

    private func targetAdvice(_ s: StrainResult, _ lo: Double, _ hi: Double) -> String {
        guard let v = s.breakdown.value else { return "" }
        if v < lo { return "\(Int((lo - v).rounded()))% to go to reach today's target." }
        if v <= hi { return "You're in today's target range." }
        return "Above today's target - recovery will need more sleep tonight."
    }

    private func stat(_ label: String, _ v: Double, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(Int(v.rounded()))%").font(Theme.numeral(20)).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(Theme.textTertiary)
        }
    }

    private func zonesCard(_ s: StrainResult) -> some View {
        let maxMin = max(s.zoneMinutes.dropFirst().max() ?? 1, 1)
        let colors: [Color] = [Theme.textTertiary, Theme.energy, Theme.recoveryHigh, Theme.recoveryMid, Theme.stress, Theme.recoveryLow]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) { SectionLabel(text: "Time in zones", trailing: s.zones.method.title); InfoButton(term: .hrZones) }
            Text(GlossaryTerm.hrZones.short + " The ×number is how much each minute counts toward load.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
            HStack(spacing: 10) {
                Text("Light").font(.caption.weight(.bold)).frame(width: 60, alignment: .leading)
                Text("\(Int(s.lightThreshold.rounded()))+ bpm, counts ×0.5 · walking, chores").font(.caption2).foregroundStyle(Theme.textTertiary)
                Spacer()
                Text(Fmt.hm(minutes: Double(s.lightMinutes))).font(.caption.monospacedDigit())
            }
            ForEach(1...5, id: \.self) { z in
                HStack(spacing: 10) {
                    Text("Z\(z)").font(.caption.weight(.bold)).frame(width: 24, alignment: .leading)
                    Text("\(Int(s.zones.lowerBounds[z - 1].rounded()))+").font(.caption2.monospacedDigit()).foregroundStyle(Theme.textTertiary)
                        .frame(width: 36, alignment: .leading)
                    GeometryReader { geo in
                        Capsule().fill(colors[z]).frame(width: max(geo.size.width * CGFloat(s.zoneMinutes[z]) / CGFloat(maxMin), 2), height: 8)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    Text(Fmt.hm(minutes: Double(s.zoneMinutes[z]))).font(.caption.monospacedDigit()).frame(width: 60, alignment: .trailing)
                    Text("×\(Int(ScoringConfig.bundled.strain.zoneWeights[z]))").font(.caption2).foregroundStyle(Theme.textTertiary)
                }
                .frame(height: 22)
            }
        }
        .zdraveCard()
    }

    private func workoutsCard(_ s: StrainResult, hrr: [HRRResult]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Workouts", trailing: "strain on its own")
            ForEach(s.workouts, id: \.id) { w in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(w.name).font(.subheadline.weight(.semibold))
                        Text("\(w.minutes) min · max zone \(w.maxZone) · load \(Int(w.load.rounded()))").font(.caption).foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                    Text("\(Int(w.strain.rounded()))%").font(Theme.numeral(20)).foregroundStyle(Theme.strain)
                }
                if let h = hrr.first(where: { $0.workoutID == w.id }) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.heart.fill").foregroundStyle(Theme.recoveryHigh)
                        Text("Heart-rate recovery: −\(Int(h.drop.rounded())) bpm in 2 min (\(Int(h.peakHR)) → \(Int(h.hrAfter2Min.rounded())))")
                            .font(.caption)
                        InfoButton(term: .hrr)
                    }
                }
            }
            Text("Per-workout strain uses the same curve, so workouts don't add up linearly to the day.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .zdraveCard()
    }

    private func trend(_ data: DayData) -> some View {
        let rows = data.history.compactMap { s -> (Date, Double, Double?, Double?)? in
            guard let v = s.strain, let d = CivilDay(s.day) else { return nil }
            return (d.utcMidnight, v, s.targetStrainLow, s.targetStrainHigh)
        }
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Last 30 days", trailing: "shaded = target")
            Chart {
                ForEach(rows, id: \.0) { r in
                    if let lo = r.2, let hi = r.3 {
                        RectangleMark(x: .value("Day", r.0, unit: .day), yStart: .value("lo", lo), yEnd: .value("hi", hi), width: .ratio(0.9))
                            .foregroundStyle(Theme.strain.opacity(0.15))
                    }
                    BarMark(x: .value("Day", r.0, unit: .day), y: .value("Strain", r.1), width: .ratio(0.5))
                        .foregroundStyle(Theme.strain).cornerRadius(3)
                }
            }
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel() } }
            .frame(height: 150)
        }
        .zdraveCard()
    }

    private func method(_ s: StrainResult) -> some View {
        let c = ScoringConfig.bundled.strain
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Method")
            Text("Every minute of heart rate is placed in a zone and weighted (zone 1 = 1 ... zone 5 = 5; below zone 1 counts 0). The day's load is the sum. Strain then grows logarithmically, so each extra unit of load matters less: a load of \(Int(c.referenceLoad)) is 100%, and very hard days can exceed it. Workout minutes count as active strain, everything else (stairs, walking, a busy day) as passive. The target range starts from your 30-day strain baseline and moves with today's recovery and the last three days.")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
        .zdraveCard()
    }
}

/// Strain ring with the target band drawn on the track.
struct StrainRing: View {
    var strain: Double?
    var targetLow: Double?
    var targetHigh: Double?
    var size: CGFloat = 96
    var lineWidth: CGFloat = 10
    /// The ring shows 0...120 % (strain can exceed 100).
    static let scale = 120.0

    var body: some View {
        ZStack {
            Circle().stroke(Theme.cardRaised, lineWidth: lineWidth)
            if let lo = targetLow, let hi = targetHigh {
                Circle().trim(from: lo / Self.scale, to: min(hi / Self.scale, 1))
                    .stroke(Theme.strain.opacity(0.25), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            Circle().trim(from: 0, to: max(0.001, min((strain ?? 0) / Self.scale, 1)))
                .stroke(Theme.strain, style: StrokeStyle(lineWidth: lineWidth * 0.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: Theme.strain.opacity(0.5), radius: 6)
            VStack(spacing: -2) {
                Text(strain.map { "\(Int($0.rounded()))" } ?? "--").font(Theme.numeral(size * 0.32))
                Text("STRAIN").font(.system(size: max(size * 0.07, 8), weight: .bold)).foregroundStyle(Theme.strain)
            }
        }
        .frame(width: size, height: size)
    }
}
