import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// Daily yes/no and quantity tags. After 30+ logged days, shows which tags go together with next-day Recovery and
/// Sleep (effect size + sample count). Association only - never causation.
struct JournalView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<JournalTag> { !$0.archived }, sort: \JournalTag.order) private var tags: [JournalTag]
    @Query private var entries: [JournalEntry]
    @Query(sort: \DailyScores.day) private var scores: [DailyScores]
    @State private var day = CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT())
    @State private var newTagName = ""
    @State private var newTagIsQuantity = false

    private var today: CivilDay { CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT()) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    dayPicker
                    VStack(spacing: 0) {
                        ForEach(tags) { tag in
                            tagRow(tag)
                            if tag.id != tags.last?.id { Divider().overlay(Theme.hairline) }
                        }
                    }
                    .zdraveCard()
                    addTag
                    insights
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Journal")
            .task { seedDefaultTagsIfNeeded() }
        }
    }

    // MARK: Day

    private var dayPicker: some View {
        HStack {
            Button { day = day.adding(days: -1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            VStack(spacing: 2) {
                Text(day == today ? "Today" : day == today.adding(days: -1) ? "Yesterday" : day.description).font(.headline)
                Text("Log what you did - it's compared with the next morning").font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Button { if day < today { day = day.adding(days: 1) } } label: { Image(systemName: "chevron.right") }
                .disabled(day >= today)
        }
        .zdraveCard()
    }

    // MARK: Tags

    private func entry(_ tag: JournalTag) -> JournalEntry? {
        let key = day.description
        return entries.first { $0.day == key && $0.tagId == tag.id }
    }

    private func tagRow(_ tag: JournalTag) -> some View {
        HStack {
            Text(tag.name).font(.subheadline)
            Spacer()
            if tag.kind == "quantity" {
                let q = entry(tag)?.quantity ?? 0
                Text("\(q, specifier: q.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f") \(tag.unit ?? "")")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(q > 0 ? Theme.textPrimary : Theme.textTertiary)
                Stepper("", value: Binding(get: { q }, set: { set(tag, quantity: max($0, 0)) }), step: tag.unit == "l" ? 0.5 : 1)
                    .labelsHidden()
            } else {
                Toggle("", isOn: Binding(get: { entry(tag)?.boolValue ?? false }, set: { set(tag, bool: $0) }))
                    .labelsHidden().tint(Theme.energy)
            }
        }
        .padding(.vertical, 10)
    }

    private func set(_ tag: JournalTag, bool: Bool? = nil, quantity: Double? = nil) {
        let e = entry(tag) ?? {
            let created = JournalEntry(day: day.description, tagId: tag.id)
            context.insert(created)
            return created
        }()
        if let bool { e.boolValue = bool }
        if let quantity { e.quantity = quantity }
        e.updatedAt = .now
        try? context.save()
    }

    private var addTag: some View {
        HStack(spacing: 10) {
            TextField("New tag", text: $newTagName).textFieldStyle(.plain)
            Picker("", selection: $newTagIsQuantity) {
                Text("Yes/No").tag(false)
                Text("Amount").tag(true)
            }
            .pickerStyle(.segmented).frame(width: 150)
            Button {
                let name = newTagName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                context.insert(JournalTag(name: name, kind: newTagIsQuantity ? "quantity" : "bool", order: tags.count))
                try? context.save()
                newTagName = ""
            } label: { Image(systemName: "plus.circle.fill").font(.title3) }
        }
        .zdraveCard()
    }

    // MARK: Insights

    private var loggedDays: Int { Set(entries.map(\.day)).count }

    private var insights: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "What goes with your next morning", trailing: "\(loggedDays) days logged")
            if loggedDays < JournalImpactEngine.minDaysOfJournal {
                ProgressView(value: Double(loggedDays), total: Double(JournalImpactEngine.minDaysOfJournal)).tint(Theme.energy)
                Text("Insights unlock after \(JournalImpactEngine.minDaysOfJournal) logged days. Each tag also needs at least 5 days with and 5 without.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                let impacts = computeImpacts()
                if impacts.isEmpty {
                    Text("Not enough variation yet - keep logging.").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                ForEach(impacts, id: \.self) { i in impactRow(i) }
            }
            Text("These are associations in your own data, not causes. Many things change together.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .zdraveCard()
    }

    private func impactRow(_ i: JournalImpact) -> some View {
        let positive = i.effect > 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(i.tagName).font(.subheadline.weight(.semibold))
                Text("→ \(i.outcome)").font(.caption).foregroundStyle(Theme.textTertiary)
                Spacer()
                Text(i.strength).font(.caption.weight(.bold)).foregroundStyle(positive ? Theme.recoveryHigh : Theme.recoveryLow)
            }
            if i.kind == "bool", let w = i.meanWith, let wo = i.meanWithout {
                Text("next-day \(i.outcome.lowercased()) \(Int(w.rounded())) with vs \(Int(wo.rounded())) without · d = \(String(format: "%+.2f", i.effect)) · n = \(i.nWith) / \(i.nWithout)")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                Text("more → \(positive ? "higher" : "lower") next-day \(i.outcome.lowercased()) · ρ = \(String(format: "%+.2f", i.effect)) · n = \(i.n)")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func computeImpacts() -> [JournalImpact] {
        var recovery: [CivilDay: Double] = [:], sleep: [CivilDay: Double] = [:]
        for s in scores {
            guard let d = CivilDay(s.day) else { continue }
            if let r = s.recovery { recovery[d] = r }
            if let sl = s.sleepScore { sleep[d] = sl }
        }
        var out: [JournalImpact] = []
        for tag in tags {
            let mine = entries.filter { $0.tagId == tag.id }
            for (outcome, series) in [("Recovery", recovery), ("Sleep", sleep)] {
                if tag.kind == "quantity" {
                    let e = Dictionary(mine.compactMap { e in CivilDay(e.day).map { ($0, e.quantity ?? 0) } }, uniquingKeysWith: { $1 })
                    if let i = JournalImpactEngine.quantityImpact(tag: tag.name, outcome: outcome, entries: e, next: series) { out.append(i) }
                } else {
                    let e = Dictionary(mine.compactMap { e in CivilDay(e.day).map { ($0, e.boolValue ?? false) } }, uniquingKeysWith: { $1 })
                    if let i = JournalImpactEngine.boolImpact(tag: tag.name, outcome: outcome, entries: e, next: series) { out.append(i) }
                }
            }
        }
        return out.filter { $0.strength != "none" }.sorted { abs($0.effect) > abs($1.effect) }
    }

    // MARK: Defaults

    private func seedDefaultTagsIfNeeded() {
        guard (try? context.fetchCount(FetchDescriptor<JournalTag>())) == 0 else { return }
        let defaults: [(String, String, String?)] = [
            ("Alcohol", "quantity", "drinks"), ("Caffeine after 2 pm", "bool", nil), ("Late meal", "bool", nil),
            ("Morning sunlight", "bool", nil), ("Screens in bed", "bool", nil), ("Water", "quantity", "l"),
            ("Meditation", "bool", nil), ("Sauna", "bool", nil),
        ]
        for (i, d) in defaults.enumerated() { context.insert(JournalTag(name: d.0, kind: d.1, unit: d.2, order: i)) }
        try? context.save()
    }
}

extension JournalImpact: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(tagName); hasher.combine(outcome) }
}
