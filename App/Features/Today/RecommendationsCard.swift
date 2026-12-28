import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// "Recommendations for today" at the bottom of Today: wake window, bedtime, caffeine cut-off, training, and alerts,
/// each with the person's own numbers, the reason and the source (see RecommendationEngine).
struct RecommendationsCard: View {
    let data: DayData
    @Environment(\.modelContext) private var context
    @State private var items: [Recommendation] = []
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Recommendations for today", trailing: "from your data")
            if items.isEmpty {
                Text("Recommendations appear after a few nights of data.").font(.caption).foregroundStyle(Theme.textTertiary)
            }
            ForEach(items) { item in
                Button {
                    withAnimation(.snappy) {
                        if expanded.contains(item.id) { expanded.remove(item.id) } else { expanded.insert(item.id) }
                    }
                } label: {
                    row(item)
                }
                .buttonStyle(.plain)
                if item.id != items.last?.id { Divider().overlay(Theme.hairline) }
            }
            Text("Tap a recommendation for the reason and the source. Not medical advice.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
        .task(id: data.day) { reload() }
    }

    private func row(_ item: Recommendation) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol(item.kind))
                .font(.body.weight(.semibold))
                .foregroundStyle(color(item.kind))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: expanded.contains(item.id) ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundStyle(Theme.textTertiary)
                }
                if expanded.contains(item.id) {
                    Text(item.detail).font(.footnote).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Source: \(item.source)").font(.caption2).foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func symbol(_ kind: Recommendation.Kind) -> String {
        switch kind {
        case .health: "cross.case.fill"
        case .wake: "alarm.fill"
        case .bedtime: "bed.double.fill"
        case .caffeine: "cup.and.saucer.fill"
        case .training: "figure.run"
        case .alcohol: "wineglass.fill"
        case .debt: "moon.zzz.fill"
        }
    }

    private func color(_ kind: Recommendation.Kind) -> Color {
        switch kind {
        case .health, .alcohol: Theme.recoveryMid
        case .wake, .bedtime, .debt: Theme.sleep
        case .caffeine: Theme.age
        case .training: Theme.strain
        }
    }

    // MARK: Data

    private func reload() {
        let day = data.day
        let from = day.adding(days: -14).description
        let to = day.description
        let sessions = (try? context.fetch(FetchDescriptor<SleepSession>(
            predicate: #Predicate { $0.isMain && $0.wakeDay > from && $0.wakeDay <= to }
        ))) ?? []
        // Google wins per wake day, as everywhere else.
        let google = DataSourceKind.googleHealth.rawValue
        var chosen: [String: SleepSession] = [:]
        for s in sessions where chosen[s.wakeDay] == nil || (s.source == google && chosen[s.wakeDay]?.source != google) {
            chosen[s.wakeDay] = s
        }
        var wakes: [CivilDay: Double] = [:]
        for (key, s) in chosen {
            guard let d = CivilDay(key) else { continue }
            let seconds = (s.end.timeIntervalSince1970 + Double(s.endUtcOffset)).truncatingRemainder(dividingBy: 86400)
            wakes[d] = (seconds + 86400).truncatingRemainder(dividingBy: 86400) / 60
        }

        let need = data.sleep?.need
        let z = { (key: String) in data.recovery?.terms.first { $0.key == key && $0.missingReason == nil }?.z }
        items = RecommendationEngine.compute(.init(
            today: day, wakeMinutes: wakes,
            bedtimeMinute: need?.bedtime.bedMinuteOfDay, plannedWakeMinute: need?.bedtime.wakeMinuteOfDay,
            wakeFromSettings: need?.bedtime.wakeFromSettings ?? false, sleepNeedHours: need?.needTonightHours,
            sleepEfficiency: need?.bedtime.sleepEfficiency, debtPerNightHours: need?.debtPerNightHours, catchUpHours: need?.catchUpMaxHours,
            recovery: data.recovery?.state == .ok ? data.recovery?.value : nil, hrvZ: z("hrv"), rhrZ: z("rhr"),
            targetStrainLow: data.strain?.targetLow, targetStrainHigh: data.strain?.targetHigh,
            skinTempDelta: need?.skinTempDeltaC
        ))
        if DebugFlags.scrollBottom { expanded = Set(items.map(\.id)) }
    }
}
