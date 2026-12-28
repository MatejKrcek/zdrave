import Charts
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

/// One horizontal lane per sleep stage ("REM • 2h 27m"), blocks placed by clock time, start / middle / end times below.
struct SleepStageLanes: View {
    let segments: [HypnogramView.Segment]
    let start: Date
    let end: Date
    let asleepMinutes: Double
    let startLabel: String
    let midLabel: String
    let endLabel: String

    private static let order: [(kind: String, name: String)] = [
        ("awake", "Awake"), ("restless", "Restless"), ("rem", "REM"), ("light", "Light"), ("deep", "Deep"), ("asleep", "Asleep"),
    ]

    private var lanes: [(kind: String, name: String, minutes: Double)] {
        Self.order.compactMap { lane in
            let minutes = segments.filter { $0.kind == lane.kind }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 60 }
            return minutes > 0 || lane.kind == "awake" ? (lane.kind, lane.name, minutes) : nil
        }
    }

    var body: some View {
        let total = max(end.timeIntervalSince(start), 60)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(lanes, id: \.kind) { lane in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(lane.name).font(.subheadline.weight(.semibold))
                        Text("• \(lane.minutes < 60 ? "\(Int(lane.minutes.rounded())) min" : Fmt.hm(minutes: lane.minutes))").font(.subheadline).foregroundStyle(Theme.textSecondary)
                        if lane.kind != "awake", asleepMinutes > 0 {
                            Text("\(Int((lane.minutes / asleepMinutes * 100).rounded()))%").font(.caption).foregroundStyle(Theme.textTertiary)
                        }
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.cardRaised)
                            ForEach(segments.filter { $0.kind == lane.kind }) { seg in
                                let x = geo.size.width * seg.start.timeIntervalSince(start) / total
                                let w = max(geo.size.width * seg.end.timeIntervalSince(seg.start) / total, 2)
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(HypnogramView.color(lane.kind))
                                    .frame(width: w, height: geo.size.height)
                                    .offset(x: x)
                            }
                        }
                    }
                    .frame(height: 22)
                    .clipShape(Capsule())
                }
            }
            HStack {
                Text(startLabel)
                Spacer()
                Text(midLabel)
                Spacer()
                Text(endLabel)
            }
            .font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            HStack {
                Text("Fell asleep")
                Spacer()
                Text("Woke up")
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.textTertiary)
        }
    }
}

struct SleepDetailView: View {
    let day: CivilDay

    var body: some View {
        ScrollView {
            SleepDayContent(day: day).padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Sleep")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One night in detail: score, stages, sleep need and the 14-night sleep bank. Used by the detail screen (from Today)
/// and by the Sleep tab's 1D view.
struct SleepDayContent: View {
    let day: CivilDay
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @State private var data: DayData?

    var body: some View {
        VStack(spacing: 14) {
            if let data {
                if let s = data.mainSleep { durationCard(s, segments: data.hypnogram) }
                hero(data)
                if let s = data.sleep?.score, s.state == .ok {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionLabel(text: "Score components", trailing: "points of 100")
                        componentRows(s)
                    }
                    .zdraveCard()
                    ExplainSection(result: s, valueColumn: "0-100", pointsUnit: "pts")
                }
                if let need = data.sleep?.need {
                    needSection(need)
                    ExplainSection(result: need.breakdown, valueColumn: "z", pointsUnit: "min")
                }
                bankChart(data)
                MetricGuideCard(term: .timeAsleep, level: data.scores?.sleepBankMinutes.map { $0 >= 0 ? .higher : .lower },
                                levelContext: "Last night")
                MetricGuideCard(term: .sleepScore, level: data.sleep?.score.value.map { $0 >= 80 ? .higher : $0 < 60 ? .lower : .normal },
                                levelContext: "Last night")
            }
        }
        .task(id: day) { reload() }
        .onChange(of: sync.scoresVersion) { reload() }
    }

    private func reload() { data = DayData.load(day, context: context, historyDays: 14) }

    private func hero(_ data: DayData) -> some View {
        let s = data.sleep?.score
        return VStack(spacing: 12) {
            HStack(spacing: 20) {
                ScoreRing(progress: (s?.value ?? 0) / 100, color: Theme.sleep, value: s?.displayValue ?? "--", label: "Sleep score",
                          size: 118, lineWidth: 13)
                VStack(alignment: .leading, spacing: 10) {
                    metric("Time asleep", data.mainSleep.map { Fmt.hm(minutes: Double($0.minutesAsleep)) } ?? "--")
                    metric("Needed", data.sleep?.need.fulfillment.map { Fmt.hm(minutes: $0.needHours * 60) } ?? "--", term: .sleepNeed)
                    metric("Fulfillment", data.sleep?.need.fulfillment.map { "\($0.percent)%" } ?? "--", term: .fulfillment)
                }
                Spacer(minLength: 0)
            }
            DefinitionLine(term: .sleepScore)
        }
        .zdraveCard()
    }

    private func metric(_ label: String, _ value: String, term: GlossaryTerm? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(Theme.numeral(20))
            HStack(spacing: 0) {
                Text(label).font(.caption).foregroundStyle(Theme.textTertiary)
                if let term { InfoButton(term: term) }
            }
        }
    }

    /// Sleep duration, the clock range, time in bed + efficiency, and one lane per sleep stage.
    private func durationCard(_ s: SleepSession, segments: [HypnogramView.Segment]) -> some View {
        let efficiency = s.minutesInBed > 0 ? Int((Double(s.minutesAsleep) / Double(s.minutesInBed) * 100).rounded()) : nil
        let startClock = Self.localClock(s.start, s.startUtcOffset)
        let endClock = Self.localClock(s.end, s.endUtcOffset)
        return VStack(alignment: .leading, spacing: 14) {
            SectionLabel(text: "Sleep duration")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.hm(minutes: Double(s.minutesAsleep))).font(Theme.numeral(44))
                Text("\(startClock)–\(endClock)").font(.headline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
            Text("You spent \(Fmt.hm(minutes: Double(s.minutesInBed))) in bed" + (efficiency.map { ", with a sleep efficiency of \($0)%." } ?? "."))
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
            if !segments.isEmpty {
                SleepStageLanes(segments: segments, start: s.start, end: s.end, asleepMinutes: Double(s.minutesAsleep),
                                startLabel: startClock, midLabel: Self.localClock(s.start.addingTimeInterval(s.end.timeIntervalSince(s.start) / 2), s.startUtcOffset),
                                endLabel: endClock)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }

    /// "22:51" in the time zone the session was recorded in.
    static func localClock(_ date: Date, _ utcOffset: Int) -> String {
        let seconds = (date.timeIntervalSince1970 + Double(utcOffset)).truncatingRemainder(dividingBy: 86400)
        return Fmt.clock(minuteOfDay: (seconds + 86400).truncatingRemainder(dividingBy: 86400) / 60)
    }

    private func componentRows(_ s: ScoreResult) -> some View {
        VStack(spacing: 12) {
            ForEach(s.terms, id: \.key) { t in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 2) {
                        Text(t.name).font(.subheadline).foregroundStyle(t.missingReason == nil ? Theme.textPrimary : Theme.textTertiary)
                        if let g = GlossaryTerm.forKey(t.key) { InfoButton(term: g) }
                        Spacer()
                        if let raw = t.value {
                            Text(String(format: t.unit == "/h" ? "%.1f/h" : "%.0f%%", raw)).font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Text(t.missingReason == nil ? String(format: "%.0f", t.points) : "—")
                            .font(.subheadline.weight(.semibold).monospacedDigit()).frame(width: 34, alignment: .trailing)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.cardRaised)
                            Capsule().fill(Theme.sleep.opacity(t.missingReason == nil ? 1 : 0))
                                .frame(width: geo.size.width * CGFloat((t.z ?? 0) / 100))
                        }
                    }
                    .frame(height: 6)
                    if let why = t.missingReason {
                        Text(why).font(.caption2).foregroundStyle(Theme.textTertiary)
                    } else if let g = GlossaryTerm.forKey(t.key) {
                        Text(g.short).font(.caption2).foregroundStyle(Theme.textTertiary)
                    }
                }
            }
        }
    }

    private func needSection(_ need: SleepNeedResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 2) { SectionLabel(text: "Sleep needed tonight", trailing: need.calibrating ? "calibrating" : nil); InfoButton(term: .sleepNeed) }
            Text("Your baseline, plus part of your recent sleep debt, minus naps you took today.").font(.caption2).foregroundStyle(Theme.textTertiary)
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.hm(minutes: need.needTonightHours * 60)).font(Theme.numeral(40))
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 0) {
                        Text("In bed by \(Fmt.clock(minuteOfDay: need.bedtime.bedMinuteOfDay))").font(.headline).foregroundStyle(Theme.sleep)
                        InfoButton(term: .bedtime)
                    }
                    Text("wake \(Fmt.clock(minuteOfDay: need.bedtime.wakeMinuteOfDay))\(need.bedtime.wakeFromSettings ? "" : " (your usual)") · efficiency \(Int(need.bedtime.sleepEfficiency * 100))% · 15 min to fall asleep")
                        .font(.caption2).foregroundStyle(Theme.textTertiary)
                }
            }
            VStack(spacing: 8) {
                needRow(need.baseline.fromGoal ? "Your sleep goal" : "Recommended for your age", minutes: need.baseline.hours * 60, signed: false,
                        detail: baselineDetail(need.baseline))
                needRow("Sleep debt catch-up", minutes: need.debtTermHours * 60,
                        detail: "Sleep debt: \(Fmt.hm(minutes: need.debtPerNightHours * 60)) a night less than your baseline, on average over the last \(need.debtNights) nights. At most \(Int(((need.catchUpMaxHours ?? 0.5) * 60).rounded())) min a night is added (Settings).",
                        term: .sleepDebt)
                if need.napCreditHours > 0 { needRow("Naps today", minutes: -need.napCreditHours * 60) }
            }
            if need.illnessHint == true, let delta = need.skinTempDeltaC {
                Text(String(format: "Skin temperature is %+.1f °C above your baseline. That can be an early sign of illness. Extra sleep helps, but Zdrave does not add a made-up amount for it.", delta))
                    .font(.caption).foregroundStyle(Theme.recoveryMid)
            }
        }
        .zdraveCard()
    }

    private func baselineDetail(_ b: SleepNeedResult.Baseline) -> String {
        let weekends = b.observedHours.map { " Your free weekend nights: \(Fmt.hm(minutes: $0 * 60)) (\(b.freeNights) nights)." } ?? ""
        if b.fromGoal { return "Set in Settings." + weekends }
        return "National Sleep Foundation: \(b.ageHours >= 9 ? "8-10 h for teenagers" : b.ageHours < 8 ? "7-8 h for adults over 65" : "7-9 h for adults"). Set a goal in Settings to use your own number." + weekends
    }

    private func needRow(_ name: String, minutes: Double, signed: Bool = true, detail: String? = nil, term: GlossaryTerm? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                Text(name).font(.subheadline)
                if let term { InfoButton(term: term) }
                Spacer()
                Text(signed ? Fmt.signedHM(minutes: minutes) : Fmt.hm(minutes: minutes))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(signed ? (abs(minutes) < 1 ? Theme.textTertiary : minutes > 0 ? Theme.recoveryMid : Theme.recoveryHigh) : Theme.textPrimary)
            }
            if let detail { Text(detail).font(.caption2).foregroundStyle(Theme.textTertiary) }
        }
    }

    private func bankChart(_ data: DayData) -> some View {
        let points = data.history.compactMap { s -> (String, Double)? in s.sleepBankMinutes.map { (s.day, $0) } }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) { SectionLabel(text: "Sleep bank · 14 nights", trailing: "asleep − needed"); InfoButton(term: .sleepBank) }
            Text(GlossaryTerm.sleepBank.short).font(.caption2).foregroundStyle(Theme.textTertiary)
            Chart(points, id: \.0) { p in
                BarMark(x: .value("Night", String(p.0.suffix(5))), y: .value("min", p.1), width: .ratio(0.65))
                    .foregroundStyle(p.1 >= 0 ? Theme.recoveryHigh : Theme.recoveryLow)
                    .cornerRadius(3)
            }
            .chartXAxis { AxisMarks { AxisValueLabel().font(.system(size: 8)) } }
            .chartYAxis { AxisMarks { AxisGridLine().foregroundStyle(Theme.hairline); AxisValueLabel() } }
            .frame(height: 140)
            if let debt = data.sleep?.need.debtPerNightHours {
                Text("Sleep debt: \(Fmt.hm(minutes: debt * 60)) a night less than your baseline, on average over the last 14 nights. Every night counts equally, so a long night lowers it a little and a few longer nights lower it a lot.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .zdraveCard()
    }
}
