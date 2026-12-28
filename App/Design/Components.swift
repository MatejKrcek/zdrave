import SwiftUI
import ZdraveCore
import ZdraveScoring

// MARK: - Colors per band / metric

extension ScoreResult.Band {
    var recoveryColor: Color {
        switch self {
        case .high: Theme.recoveryHigh
        case .medium: Theme.recoveryMid
        case .low: Theme.recoveryLow
        case .neutral: Theme.calibrating
        }
    }
}

extension ScoreResult {
    var displayValue: String { value.map { "\(Int($0.rounded()))" } ?? "--" }

    var recoveryHeadline: String {
        switch (state, band) {
        case (.calibrating, _): "Calibrating"
        case (.insufficientData, _): "Not enough data"
        case (_, .high): "Primed"
        case (_, .medium): "Steady"
        case (_, .low): "Recharge"
        default: "--"
        }
    }

    var recoveryAdvice: String {
        switch (state, band) {
        case (.calibrating, _): notes.first ?? "Learning your baseline."
        case (.insufficientData, _): notes.first ?? "Some overnight inputs are missing."
        case (_, .high): "Your body is ready for load. A good day to push."
        case (_, .medium): "Moderate effort is fine. Keep an eye on sleep tonight."
        case (_, .low): "Your system is under strain. Favor rest, easy movement and an early night."
        default: ""
        }
    }
}

// MARK: - Gauge (hero recovery dial)

/// 270° arc dial. Own design: thick rounded track, gradient fill, big rounded numeral.
struct ArcGauge: View {
    var progress: Double            // 0...1
    var color: Color
    var lineWidth: CGFloat = 18
    var value: String
    var unit: String = ""
    var caption: String

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Theme.cardRaised, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * max(0.001, min(progress, 1)))
                .stroke(
                    AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                    startAngle: .degrees(0), endAngle: .degrees(270 * max(progress, 0.01))),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(135))
                .shadow(color: color.opacity(0.45), radius: 12)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value).font(Theme.numeral(64)).foregroundStyle(Theme.textPrimary)
                    if !unit.isEmpty { Text(unit).font(.title3.weight(.bold)).foregroundStyle(Theme.textSecondary) }
                }
                Text(caption.uppercased()).font(Theme.label).foregroundStyle(color)
            }
            .offset(y: 6)
        }
        .animation(.spring(duration: 0.8), value: progress)
    }
}

/// Compact full ring with the value inside.
struct ScoreRing: View {
    var progress: Double
    var color: Color
    var value: String
    var label: String
    var size: CGFloat = 92
    var lineWidth: CGFloat = 10

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Theme.cardRaised, lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: max(0.001, min(progress, 1)))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(value).font(Theme.numeral(size * 0.32)).foregroundStyle(Theme.textPrimary)
            }
            .frame(width: size, height: size)
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
        }
        .animation(.spring(duration: 0.8), value: progress)
    }
}

// MARK: - Section header

struct SectionLabel: View {
    var text: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(text.uppercased()).font(Theme.label).foregroundStyle(Theme.textTertiary)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(Theme.textTertiary) }
        }
    }
}

// MARK: - Deviation pill (value vs. personal baseline)

struct DeviationPill: View {
    var percent: Double     // signed % vs baseline
    var isGood: Bool?

    var body: some View {
        let color: Color = isGood == nil ? Theme.textSecondary : (isGood! ? Theme.recoveryHigh : Theme.recoveryLow)
        HStack(spacing: 3) {
            Image(systemName: percent >= 0 ? "arrow.up.right" : "arrow.down.right").font(.caption2.weight(.bold))
            Text("\(abs(percent), specifier: abs(percent) < 10 ? "%.1f" : "%.0f")%").font(.caption.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}

// MARK: - Contribution bars (what moved the score)

/// Diverging bars of each term's signed points. The clearest "why" a score is what it is.
struct ContributionBars: View {
    var terms: [Term]
    var unit: String = "pts"
    var positiveIsGood = true

    var body: some View {
        let used = terms.filter { $0.missingReason == nil }
        let maxAbs = max(used.map { abs($0.points) }.max() ?? 1, 1)
        VStack(spacing: 12) {
            ForEach(used, id: \.key) { term in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        Text(term.name).font(.subheadline)
                        if let g = GlossaryTerm.forKey(term.key) { InfoButton(term: g) }
                        Spacer()
                        Text("\(term.points >= 0 ? "+" : "−")\(abs(term.points), specifier: "%.1f") \(unit)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(color(for: term.points))
                    }
                    GeometryReader { geo in
                        let half = geo.size.width / 2
                        let w = half * CGFloat(abs(term.points) / maxAbs)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.cardRaised).frame(height: 6)
                            Rectangle().fill(Theme.hairline).frame(width: 1, height: 12).offset(x: half)
                            Capsule().fill(color(for: term.points))
                                .frame(width: max(w, 3), height: 6)
                                .offset(x: term.points >= 0 ? half : half - w)
                        }
                    }
                    .frame(height: 12)
                }
            }
            let missing = terms.filter { $0.missingReason != nil }
            if !missing.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "minus.circle").foregroundStyle(Theme.textTertiary)
                    Text("Not used: " + missing.map { "\($0.name) (\($0.missingReason!.lowercased()))" }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    private func color(for points: Double) -> Color {
        if abs(points) < 0.05 { return Theme.textSecondary }
        return (points > 0) == positiveIsGood ? Theme.recoveryHigh : Theme.recoveryLow
    }
}

// MARK: - How it's calculated

/// Generic explanation of any ScoreResult: formula, one row per variable (value, baseline, z, weight, points),
/// used vs missing inputs, notes. Every score screen embeds this.
struct ExplainSection: View {
    var result: ScoreResult
    var valueColumn = "z"
    var pointsUnit = "pts"
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                HStack {
                    Image(systemName: "function").foregroundStyle(Theme.energy)
                    Text("How it's calculated").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 180 : 0))
                        .foregroundStyle(Theme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(result.formula)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cardRaised, in: RoundedRectangle(cornerRadius: 12))

                Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        Text("Input").gridColumnAlignment(.leading)
                        Text("Today")
                        Text("Base")
                        Text(valueColumn)
                        Text("w")
                        Text(pointsUnit)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.textTertiary)
                    ForEach(result.terms, id: \.key) { t in
                        GridRow {
                            Text(t.name).font(.caption).foregroundStyle(t.missingReason == nil ? Theme.textPrimary : Theme.textTertiary)
                                .gridColumnAlignment(.leading)
                            Text(t.value.map { format($0, unit: t.unit) } ?? "—")
                            Text(t.baseline.map { format($0, unit: t.unit) } ?? "—")
                            Text(t.z.map { String(format: "%+.2f", $0) } ?? "—")
                            Text(t.missingReason == nil ? String(format: "%.2f", t.weight) : "—")
                            Text(t.missingReason == nil ? String(format: "%+.1f", t.points) : "—")
                                .foregroundStyle(t.points >= 0 ? Theme.recoveryHigh : Theme.recoveryLow)
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
                .frame(maxWidth: .infinity)

                Text("Today = this day's value · Base = your baseline (normal) · \(valueColumn.isEmpty ? "" : "\(valueColumn) = \(valueColumnMeaning) · ")w = weight in the formula · \(pointsUnit.isEmpty ? "points" : pointsUnit) = how much it moved the result")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
                ForEach(result.notes, id: \.self) { note in
                    Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if !result.missingInputs.isEmpty {
                    Label("Missing: \(result.missingInputs.joined(separator: ", ")). Weights were renormalised over the inputs present.",
                          systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(Theme.recoveryMid)
                }
            }
        }
        .zdraveCard()
    }

    private var valueColumnMeaning: String {
        switch valueColumn {
        case "z": "how unusual vs. your normal (0 = normal, ±2 = rare)"
        case "0-100": "the component's own score"
        case "zone": "heart-rate zone"
        default: valueColumn
        }
    }

    private func format(_ v: Double, unit: String) -> String {
        switch unit {
        case "%": String(format: "%.1f", v)
        case "°C": String(format: "%.2f", v)
        case "br/min": String(format: "%.1f", v)
        case "min": String(format: "%.0f", v)
        default: String(format: v < 10 ? "%.1f" : "%.0f", v)
        }
    }
}

// MARK: - Hypnogram

struct HypnogramView: View {
    struct Segment: Identifiable {
        let id = UUID()
        let start: Date
        let end: Date
        let kind: String
    }
    var segments: [Segment]
    var compact = false

    static let levels: [String: Int] = ["awake": 0, "rem": 1, "light": 2, "asleep": 2, "restless": 1, "deep": 3]
    static func color(_ kind: String) -> Color {
        switch kind {
        case "awake": Theme.recoveryMid
        case "rem": Theme.energy
        case "deep": Theme.sleep
        default: Theme.strain.opacity(0.75)
        }
    }

    var body: some View {
        GeometryReader { geo in
            if let first = segments.first?.start, let last = segments.map(\.end).max(), last > first {
                let total = last.timeIntervalSince(first)
                let rowH = geo.size.height / 4
                ForEach(segments) { s in
                    let x = geo.size.width * s.start.timeIntervalSince(first) / total
                    let w = max(geo.size.width * s.end.timeIntervalSince(s.start) / total, 1)
                    let level = Self.levels[s.kind] ?? 2
                    RoundedRectangle(cornerRadius: compact ? 2 : 3)
                        .fill(Self.color(s.kind))
                        .frame(width: w, height: rowH * 0.8)
                        .position(x: x + w / 2, y: rowH * (CGFloat(level) + 0.5))
                }
            }
        }
    }
}

// MARK: - Formatting

enum Fmt {
    static func hm(minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return "\(m / 60)h \(String(format: "%02d", abs(m % 60)))m"
    }

    static func signedHM(minutes: Double) -> String {
        (minutes >= 0 ? "+" : "−") + hm(minutes: abs(minutes))
    }

    static func clock(minuteOfDay: Double) -> String {
        let m = (Int(minuteOfDay.rounded()) % 1440 + 1440) % 1440
        return String(format: "%d:%02d", m / 60, m % 60)
    }
}


// MARK: - Sync progress banner

struct SyncProgressBanner: View {
    let progress: SyncCoordinator.Progress
    var firstRun = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(progress.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((progress.fraction * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
            ProgressView(value: progress.fraction).tint(Theme.energy)
            Text(progress.detail).font(.caption).foregroundStyle(Theme.textSecondary)
            if firstRun {
                Text("The first sync downloads 90 days and takes a minute or two. Scores appear as soon as the recent days are in.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
        }
        .zdraveCard()
        .animation(.snappy, value: progress)
    }
}
