import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

// MARK: - Shared curve charts

/// 288 five-minute buckets -> chart points (hours since local midnight).
struct CurvePoint: Identifiable {
    let id: Int
    let hour: Double
    let value: Double
}

func curvePoints(_ curve: [Double?]) -> [CurvePoint] {
    curve.enumerated().compactMap { i, v in v.flatMap { $0 >= 0 ? CurvePoint(id: i, hour: Double(i) * 5 / 60, value: $0) : nil } }
}

func maskedHours(_ curve: [Double?]) -> [Double] {
    curve.enumerated().compactMap { i, v in v == -1 ? Double(i) * 5 / 60 : nil }
}

struct StressTimeline: View {
    var curve: [Double?]
    var compact = false

    static func color(_ v: Double) -> Color {
        v >= 75 ? Theme.recoveryLow : v >= 50 ? Theme.stress : v >= 25 ? Theme.recoveryMid : Theme.energy
    }

    var body: some View {
        Chart {
            ForEach(maskedHours(curve), id: \.self) { h in
                RectangleMark(xStart: .value("t", h), xEnd: .value("t", h + 5.0 / 60), yStart: .value("lo", 0), yEnd: .value("hi", 100))
                    .foregroundStyle(Theme.strain.opacity(0.18))
            }
            ForEach(curvePoints(curve)) { p in
                BarMark(x: .value("Time", p.hour), y: .value("Stress", p.value), width: .fixed(compact ? 1.2 : 2))
                    .foregroundStyle(Self.color(p.value))
            }
        }
        .chartXScale(domain: 0...24)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 24]) { v in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0):00").font(.system(size: 9)) }
            }
        }
        .chartYAxis(compact ? .hidden : .automatic)
    }
}

extension EnergyResult {
    /// Minute of the day where the curve stops: the start of its last 5-minute bucket. The engine ends the curve
    /// where heart-rate data ends, so for today this is when the tracker last uploaded.
    var lastDataMinute: Int? { curve.lastIndex { $0 != nil }.map { $0 * 5 } }

    /// The minute the data ends, when that is more than an hour before now (today) or before midnight (a past day).
    /// nil when the curve reaches the present or the end of the day.
    func dataEndsEarly(isToday: Bool, now: Date = .now) -> Int? {
        guard let last = lastDataMinute else { return nil }
        let reference = isToday ? Self.minuteOfDay(now) : 1440
        return reference - last > 60 ? last : nil
    }

    /// The longest gap of at least an hour inside the curve (between two stretches of data), as minutes of the day.
    var longestInnerGap: (from: Int, to: Int)? {
        guard let first = curve.firstIndex(where: { $0 != nil }), let last = curve.lastIndex(where: { $0 != nil }) else { return nil }
        var best: (Int, Int)?
        var gapStart: Int?
        for i in first...last {
            if curve[i] == nil { if gapStart == nil { gapStart = i } } else if let s = gapStart {
                if (i - s) * 5 >= 60, (i - s) > (best.map { $0.1 - $0.0 } ?? 0) { best = (s, i) }
                gapStart = nil
            }
        }
        return best.map { (from: $0.0 * 5, to: $0.1 * 5) }
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

/// Explains an empty stretch in the Energy Bank chart (no heart rate), so it is not mistaken for the result.
struct EnergyDataGapNote: View {
    let result: EnergyResult
    let isToday: Bool
    var compact = false

    var body: some View {
        if let text {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.recoveryMid)
                Text(text)
            }
            .font(compact ? .caption2 : .caption)
            .foregroundStyle(Theme.textSecondary)
        }
    }

    private var text: String? {
        let sync = compact ? " Wore your tracker then? Sync it in the Fitbit app."
            : " If you wore your tracker then, open the Fitbit app to sync it; Zdrave picks the data up on its next sync."
        if let end = result.dataEndsEarly(isToday: isToday) {
            return "No heart-rate data after \(Fmt.clock(minuteOfDay: Double(end))), so the Energy Bank stops there." + sync
        }
        if let gap = result.longestInnerGap {
            return "No heart-rate data from \(Fmt.clock(minuteOfDay: Double(gap.from))) to \(Fmt.clock(minuteOfDay: Double(gap.to))), so the chart is empty there."
                + (compact ? "" : " The level after the gap is an estimate.") + sync
        }
        return nil
    }
}

struct EnergyCurveChart: View {
    var curve: [Double?]
    var nowHour: Double?
    var compact = false

    var body: some View {
        let points = curvePoints(curve)
        // A new segment starts after every gap, so the line and area are not drawn across hours without data.
        let segment: [Int: Int] = {
            var out: [Int: Int] = [:], seg = 0, prev: Int?
            for p in points { if let prev, p.id != prev + 1 { seg += 1 }; out[p.id] = seg; prev = p.id }
            return out
        }()
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Time", p.hour), y: .value("Energy", p.value), series: .value("Segment", segment[p.id] ?? 0))
                    .foregroundStyle(LinearGradient(colors: [Theme.energy.opacity(0.45), Theme.energy.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", p.hour), y: .value("Energy", p.value), series: .value("Segment", segment[p.id] ?? 0))
                    .foregroundStyle(Theme.energy).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
            }
            if let nowHour, let last = points.last(where: { $0.hour <= nowHour }) {
                PointMark(x: .value("Now", last.hour), y: .value("Energy", last.value))
                    .foregroundStyle(Theme.textPrimary).symbolSize(compact ? 30 : 60)
            }
        }
        .chartXScale(domain: 0...24)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 24]) { v in
                AxisGridLine().foregroundStyle(Theme.hairline)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0):00").font(.system(size: 9)) }
            }
        }
        .chartYAxis(compact ? .hidden : .automatic)
    }
}

// MARK: - Stress detail

struct StressDetailView: View {
    let day: CivilDay
    @Environment(\.modelContext) private var context
    @State private var data: DayData?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let data, let s = data.stress {
                    VStack(spacing: 8) {
                        Text("STRESS").font(Theme.label).foregroundStyle(Theme.textTertiary)
                        Text(s.average.map { "\(Int($0.rounded()))" } ?? "--").font(Theme.numeral(64))
                            .foregroundStyle(s.average.map(StressTimeline.color) ?? Theme.calibrating)
                        Text(bandText(s.average)).font(.headline).foregroundStyle(Theme.textSecondary)
                        DefinitionLine(term: .stress)
                        Text("0–25 calm · 25–50 balanced · 50–75 elevated · 75+ high").font(.caption2).foregroundStyle(Theme.textTertiary)
                        if s.breakdown.state == .calibrating || s.breakdown.calibrationProgress < 1 {
                            VStack(spacing: 4) {
                                ProgressView(value: s.breakdown.calibrationProgress).tint(Theme.energy)
                                Text("Personalising: \(Int(s.breakdown.calibrationProgress * 30)) of 30 days").font(.caption2).foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .zdraveCard()

                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Through the day", trailing: "purple = movement / workout")
                        StressTimeline(curve: s.curve).frame(height: 160)
                        HStack {
                            minutes("High", s.minutesHigh, Theme.recoveryLow)
                            minutes("Calm", s.minutesCalm, Theme.energy)
                            minutes("Moving", s.minutesMasked, Theme.strain)
                        }
                        Label("Physical effort and mental stress can't be fully separated from heart rate. Minutes with steps or workouts are left out.",
                              systemImage: "info.circle")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    .zdraveCard()
                    trend(data)
                    ExplainSection(result: s.breakdown, valueColumn: "", pointsUnit: "")
                    MetricGuideCard(term: .stress, level: s.average.map { $0 >= 50 ? .higher : $0 < 25 ? .lower : .normal },
                                    levelContext: "Today")
                } else {
                    Text("No stress data for this day.").foregroundStyle(Theme.textSecondary).padding(.top, 60)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Stress")
        .navigationBarTitleDisplayMode(.inline)
        .task { data = DayData.load(day, context: context, historyDays: 14) }
    }

    private func bandText(_ v: Double?) -> String {
        guard let v else { return "No data" }
        return v >= 75 ? "High stress" : v >= 50 ? "Elevated" : v >= 25 ? "Balanced" : "Calm"
    }

    private func minutes(_ label: String, _ m: Int, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Fmt.hm(minutes: Double(m))).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(c)
            Text(label).font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func trend(_ data: DayData) -> some View {
        let rows = data.history.compactMap { s -> (Date, Double)? in
            guard let v = s.stressAverage, let d = CivilDay(s.day) else { return nil }
            return (d.utcMidnight, v)
        }
        let usual = BaselineEngine.median(rows.map(\.1))
        return VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "14-day trend", trailing: usual.map { "usually \(Int($0.rounded()))" })
            Chart {
                ForEach(rows, id: \.0) { r in
                    BarMark(x: .value("Day", r.0, unit: .day), y: .value("Stress", r.1), width: .ratio(0.6))
                        .foregroundStyle(StressTimeline.color(r.1)).cornerRadius(3)
                }
                if let usual { RuleMark(y: .value("Usual", usual)).foregroundStyle(Theme.textTertiary).lineStyle(StrokeStyle(dash: [4, 4])) }
            }
            .chartYScale(domain: 0...100)
            .frame(height: 130)
        }
        .zdraveCard()
    }
}

// MARK: - Energy detail

struct EnergyDetailView: View {
    let day: CivilDay
    @Environment(\.modelContext) private var context
    @State private var data: DayData?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let data, let e = data.energy {
                    let endsAt = e.dataEndsEarly(isToday: isToday)
                    VStack(spacing: 8) {
                        Text("ENERGY BANK").font(Theme.label).foregroundStyle(Theme.textTertiary)
                        Text(e.end.map { "\(Int($0.rounded()))" } ?? "--").font(Theme.numeral(64)).foregroundStyle(Theme.energy)
                        DefinitionLine(term: .energyBank)
                        HStack(spacing: 18) {
                            labeled("At wake", e.wake ?? e.start)
                            labeled("Lowest", e.lowest)
                            labeled(endsAt.map { "At \(Fmt.clock(minuteOfDay: Double($0)))" } ?? (isToday ? "Now" : "End of day"), e.end)
                        }
                        Text("100 = fully charged, 0 = empty. At wake = after the night's recharge and the Recovery anchor.")
                            .font(.caption2).foregroundStyle(Theme.textTertiary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .zdraveCard()

                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Through the day")
                        EnergyCurveChart(curve: e.curve, nowHour: isToday ? nowHour : nil).frame(height: 180)
                        EnergyDataGapNote(result: e, isToday: isToday)
                        Text("Sleep, naps and calm, still moments recharge. Time awake, stress and strain drain - faster when you're full, slower when you're low.")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    .zdraveCard()

                    VStack(alignment: .leading, spacing: 12) {
                        SectionLabel(text: "Where it went")
                        ContributionBars(terms: e.breakdown.terms.filter { $0.key != "start" }, unit: "")
                    }
                    .zdraveCard()
                    ExplainSection(result: e.breakdown, valueColumn: "", pointsUnit: "")
                    MetricGuideCard(term: .energyBank)
                } else {
                    Text("No energy data for this day.").foregroundStyle(Theme.textSecondary).padding(.top, 60)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Energy Bank")
        .navigationBarTitleDisplayMode(.inline)
        .task { data = DayData.load(day, context: context, historyDays: 7) }
    }

    private var isToday: Bool { day == CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT()) }

    private var nowHour: Double? {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute], from: .now)
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
    }

    private func labeled(_ label: String, _ v: Double?) -> some View {
        VStack(spacing: 2) {
            Text(v.map { "\(Int($0.rounded()))" } ?? "--").font(Theme.numeral(20))
            Text(label).font(.caption).foregroundStyle(Theme.textTertiary)
        }
    }
}
