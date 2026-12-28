import SwiftUI
import WidgetKit
import ZdraveCore
import ZdraveScoring

// Native re-creations of the Scriptable widgets (legacy/scriptable/*.js): same layouts, same night palette
// (#0b0f16 → #151d2c, #f2f5f9 text, #8b93a1 muted, #2fd4c6 accent), now fed by Zdrave's engines.

enum Classic {
    static let palette = WidgetPalette.of(.classic)
    static let green = Color(hex: 0x30D158)
    static let yellow = Color(hex: 0xFFD60A)
    static let red = Color(hex: 0xFF453A)
    static let teal = Color(hex: 0x2FD4C6)
    static let orange = Color(hex: 0xFF9F0A)
    static let stageColors: [String: Color] = [
        "deep": Color(hex: 0x4C7DFF), "rem": Color(hex: 0xA178FF), "light": Color(hex: 0x3A4A6B), "awake": Color(hex: 0xFF8A4C),
    ]

    static func label(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(palette.secondary)
    }
}

// MARK: - widget-readiness.js (medium)

struct ClassicReadinessView: View {
    let entry: ZdraveEntry
    var body: some View {
        let p = Classic.palette
        let r = entry.recovery
        let color: Color = r?.value.map { $0 >= 67 ? Classic.green : $0 >= 34 ? Classic.yellow : Classic.red } ?? p.secondary
        let verdict = r?.value.map { $0 >= 67 ? "Ready to train" : $0 >= 34 ? "Take it easy" : "Rest day" } ?? "no data"
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Classic.label("Readiness")
                    Text(r?.shortValue ?? "--").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(color)
                    Text(verdict).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.primary)
                    if r?.state == .calibrating { Text("calibrating").font(.system(size: 9)).foregroundStyle(p.tertiary) }
                }
                .frame(width: 112, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Classic.label("Sleep")
                        Text(entry.sleep?.score.shortValue ?? "--").font(.system(size: 12, weight: .bold)).foregroundStyle(p.primary)
                    }
                    Text(entry.asleepMinutes.map { WFmt.hm(Double($0)) } ?? "--").font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(p.primary)
                    Text("\(WFmt.time(entry.sleepStart)) → \(WFmt.time(entry.sleepEnd))").font(.system(size: 10)).foregroundStyle(p.secondary)
                    WStageBar(minutes: entry.stageMinutes, palette: p, colors: Classic.stageColors).frame(height: 5)
                    WStageLegend(minutes: entry.stageMinutes, palette: p, colors: Classic.stageColors, fontSize: 9)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline) {
                Classic.label("Avg sleep")
                Spacer()
                ForEach([("7d", entry.avgSleep7), ("1m", entry.avgSleep30), ("3m", entry.avgSleep90)], id: \.0) { k, v in
                    HStack(spacing: 2) {
                        Text(k).foregroundStyle(p.tertiary)
                        Text(v.map { WFmt.compactHM($0) } ?? "--").foregroundStyle(p.primary).fontWeight(.semibold)
                    }
                    .font(.system(size: 10))
                }
            }
            HStack {
                Text("RHR \(entry.restingHR.map { "\(Int($0))" } ?? "--") · HRV \(entry.hrv.map { "\(Int($0.rounded()))" } ?? "--") ms")
                Spacer()
                Text(WFmt.time(entry.date))
            }
            .font(.system(size: 9)).foregroundStyle(p.secondary)
        }
    }
}

// MARK: - widget-age.js (medium) / widget-age-large.js (large)

struct ClassicVirtualAgeView: View {
    let entry: ZdraveEntry
    let family: WidgetFamily

    var body: some View {
        let p = Classic.palette
        if let va = entry.virtualAge {
            let older = va.delta > 0
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        Classic.label("Virtual age")
                        Text(String(format: "%.1f", va.virtualAge)).font(.system(size: family == .systemLarge ? 40 : 38, weight: .heavy, design: .rounded))
                            .foregroundStyle(p.primary)
                        Text(String(format: "%@%.1f y vs %.1f", older ? "+" : "−", abs(va.delta), va.chronologicalAge))
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(older ? Classic.orange : Classic.green)
                        Text("pace \(va.paceDirection)").font(.system(size: 10)).foregroundStyle(p.secondary)
                    }
                    if family != .systemLarge {
                        Spacer(minLength: 8)
                        drivers(Array(va.rows.filter { abs($0.years) >= 0.05 }.sorted { abs($0.years) > abs($1.years) }.prefix(3)))
                            .frame(width: 168)
                    }
                }
                if family == .systemLarge {
                    Rectangle().fill(p.track).frame(height: 1)
                    VStack(spacing: 3) {
                        ForEach(va.rows, id: \.key) { row in
                            HStack {
                                Text(row.label).font(.system(size: 10)).foregroundStyle(row.source == "neutral" ? p.tertiary : p.primary).lineLimit(1)
                                Spacer()
                                Text(valueRef(row)).font(.system(size: 9)).foregroundStyle(p.secondary)
                                Text(row.source == "neutral" ? "—" : String(format: "%@%.1f", row.years > 0 ? "+" : row.years < 0 ? "−" : "", abs(row.years)))
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                                    .foregroundStyle(row.years > 0.05 ? Classic.orange : row.years < -0.05 ? Classic.green : p.secondary)
                                    .frame(width: 30, alignment: .trailing)
                            }
                        }
                    }
                    Rectangle().fill(p.track).frame(height: 1)
                    Classic.label("Do this next")
                    ForEach(va.recommendations.prefix(2), id: \.text) { r in
                        Text("• \(r.text)").font(.system(size: 9)).foregroundStyle(p.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                } else if let next = va.recommendations.first {
                    Text("→ \(next.text)").font(.system(size: 9)).foregroundStyle(Classic.teal).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
        } else {
            Text("Set your birth date in Zdrave").font(.caption).foregroundStyle(p.secondary)
        }
    }

    /// Bars growing from the centre, like the medium Scriptable widget (half = 56 px).
    private func drivers(_ rows: [VirtualAgeResult.Row]) -> some View {
        let p = Classic.palette
        let maxAbs = max(rows.map { abs($0.years) }.max() ?? 0.5, 0.5)
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(rows, id: \.key) { row in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.label).font(.system(size: 10)).foregroundStyle(p.primary).lineLimit(1)
                        Spacer()
                        Text(String(format: "%@%.1f", row.years > 0 ? "+" : "−", abs(row.years))).font(.system(size: 10, weight: .bold))
                            .foregroundStyle(row.years > 0 ? Classic.orange : Classic.green)
                    }
                    GeometryReader { geo in
                        let half = geo.size.width / 2
                        let len = max(3, half * CGFloat(abs(row.years) / maxAbs))
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.track).frame(height: 4)
                            Capsule().fill(row.years > 0 ? Classic.orange : Classic.green).frame(width: len, height: 4)
                                .offset(x: row.years > 0 ? half : half - len)
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
    }

    private func valueRef(_ row: VirtualAgeResult.Row) -> String {
        func f(_ v: Double) -> String {
            switch row.unit {
            case "min": WFmt.compactHM(v)
            case "steps": "\(Int(v.rounded()))"
            case "bpm", "ml/kg/min", "FFMI": String(format: "%.1f", v)
            default: "\(Int(v.rounded()))"
            }
        }
        guard let a = row.average else { return "— / \(row.reference.map(f) ?? "—")" }
        return "\(f(a)) / \(row.reference.map(f) ?? "—")"
    }
}

// MARK: - widget-sleepneed.js (medium)

struct ClassicSleepNeedView: View {
    let entry: ZdraveEntry
    var body: some View {
        let p = Classic.palette
        let n = entry.sleep?.need
        let pct = n?.fulfillment?.percent
        let (verdict, color): (String, Color) = {
            guard let pct else { return ("no data", p.secondary) }
            if pct >= 100 { return ("Fully restored", Classic.green) }
            if pct >= 85 { return ("Good enough", Classic.teal) }
            if pct >= 70 { return ("Getting by", Classic.yellow) }
            return ("Sleep deficit", Classic.red)
        }()
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Classic.label("Sleep fulfillment")
                    Text(pct.map { "\($0)%" } ?? "--").font(.system(size: 38, weight: .heavy, design: .rounded)).foregroundStyle(color)
                    Text(verdict).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.primary)
                    if let f = n?.fulfillment {
                        Text("\(WFmt.compactHM(f.asleepHours * 60)) of \(WFmt.compactHM(f.needHours * 60)) needed").font(.system(size: 9))
                            .foregroundStyle(p.secondary)
                    }
                }
                .frame(width: 130, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Classic.label("Tonight")
                    Text(n.map { WFmt.compactHM($0.needTonightHours * 60) } ?? "--").font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(p.primary)
                    Text(n.map { "in bed by \(WFmt.clock($0.bedtime.bedMinuteOfDay))" } ?? "").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Classic.teal)
                    if let n {
                        component("catch-up", n.debtTermHours * 60)
                        component("naps", -n.napCreditHours * 60)
                    }
                }
            }
            Spacer(minLength: 0)
            if let n {
                Text(n.calibrating ? "calibrating · \(n.nightsInHistory) nights"
                     : String(format: "debt %d min/night · SE %d %% · wake %@", Int((n.debtPerNightHours * 60).rounded()), Int(n.bedtime.sleepEfficiency * 100), WFmt.clock(n.bedtime.wakeMinuteOfDay)))
                    .font(.system(size: 9)).foregroundStyle(p.secondary)
            }
        }
    }

    private func component(_ name: String, _ minutes: Double) -> some View {
        let p = Classic.palette
        let color: Color = abs(minutes) < 1 ? p.tertiary : minutes > 0 ? Classic.yellow : Classic.green
        return HStack(spacing: 4) {
            Text(name).foregroundStyle(p.secondary)
            Spacer()
            Text(String(format: "%@%d min", minutes >= 0 ? "+" : "−", Int(abs(minutes).rounded()))).foregroundStyle(color)
        }
        .font(.system(size: 9))
    }
}

// MARK: - new_widget-age-sleep.js (medium)

struct ClassicAgeSleepView: View {
    let entry: ZdraveEntry
    var body: some View {
        let p = Classic.palette
        let va = entry.virtualAge
        let n = entry.sleep?.need
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Classic.label("Virtual age")
                    Text(va.map { String(format: "%.1f", $0.virtualAge) } ?? "--").font(.system(size: 34, weight: .heavy, design: .rounded))
                        .foregroundStyle(p.primary)
                    if let va {
                        Text(String(format: "%@%.1f y · pace %@", va.delta > 0 ? "+" : "−", abs(va.delta), va.paceDirection))
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(va.delta > 0 ? Classic.orange : Classic.green)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Classic.label("Sleep")
                    Text(n?.fulfillment.map { "\($0.percent)%" } ?? "--").font(.system(size: 34, weight: .heavy, design: .rounded))
                        .foregroundStyle(Classic.teal)
                    Text("fulfilled last night").font(.system(size: 10)).foregroundStyle(p.secondary)
                }
            }
            Spacer(minLength: 0)
            if let n {
                Text("TONIGHT \(WFmt.compactHM(n.needTonightHours * 60)) · bed \(WFmt.clock(n.bedtime.bedMinuteOfDay)) · wake \(WFmt.clock(n.bedtime.wakeMinuteOfDay)) · debt \(Int((n.debtPerNightHours * 60).rounded())) min/night")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(p.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

// MARK: - new_widget-stress-trend.js (medium) / new_widget-stress.js (large)

struct ClassicStressView: View {
    let entry: ZdraveEntry
    let family: WidgetFamily

    static func band(_ v: Double) -> (String, Color) {
        v <= 25 ? ("Calm", Classic.green) : v <= 50 ? ("Balanced", Classic.teal) : v <= 75 ? ("Strained", Classic.yellow) : ("High stress", Classic.red)
    }

    var body: some View {
        let p = Classic.palette
        let today = entry.stress?.average
        let values = entry.stressTrend.compactMap { $0 }
        let usual = values.isEmpty ? nil : values.sorted()[values.count / 2]
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Classic.label("Stress")
                    Text(today.map { "\(Int($0.rounded()))" } ?? "--").font(.system(size: 38, weight: .heavy, design: .rounded))
                        .foregroundStyle(today.map { Self.band($0).1 } ?? p.secondary)
                    Text(today.map { Self.band($0).0 } ?? "no data").font(.system(size: 12, weight: .semibold)).foregroundStyle(p.primary)
                    if let usual, let today {
                        let d = Int((today - usual).rounded())
                        Text("usually \(Int(usual.rounded())) · today \(d >= 0 ? "+" : "")\(d)").font(.system(size: 9))
                            .foregroundStyle(abs(d) <= 5 ? p.secondary : d > 0 ? Classic.yellow : Classic.green)
                    }
                }
                .frame(width: 108, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    WTrendBars(values: entry.stressTrend, color: Classic.teal, palette: p, colorFor: { Self.band($0).1 })
                    Text("optimum ≤25 · ok ≤50 · bad ≥76").font(.system(size: 8)).foregroundStyle(p.tertiary)
                }
            }
            if family == .systemLarge {
                Rectangle().fill(p.track).frame(height: 1)
                Classic.label("Today, minute by minute")
                if let s = entry.stress {
                    WTrendBars(values: s.curve.map { $0.flatMap { $0 >= 0 ? $0 : nil } }, color: Classic.teal, palette: p,
                               colorFor: { Self.band($0).1 })
                        .frame(height: 70)
                    Text("calm \(WFmt.compactHM(Double(s.minutesCalm))) · high \(WFmt.compactHM(Double(s.minutesHigh))) · moving \(WFmt.compactHM(Double(s.minutesMasked)))")
                        .font(.system(size: 10)).foregroundStyle(p.secondary)
                }
                Classic.label("What's driving it")
                ForEach((entry.recovery?.terms ?? []).filter { $0.missingReason == nil }.sorted { abs($0.points) > abs($1.points) }.prefix(3), id: \.key) { t in
                    HStack {
                        Text(t.name).font(.system(size: 10)).foregroundStyle(p.primary)
                        Spacer()
                        Text(t.z.map { String(format: "%+.1f σ", $0) } ?? "").font(.system(size: 10, weight: .bold))
                            .foregroundStyle((t.z ?? 0) >= 0 ? Classic.green : Classic.orange)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - widget.js (small)

struct ClassicStepsView: View {
    let entry: ZdraveEntry
    static let goal = 10_000.0
    var body: some View {
        let p = Classic.palette
        let steps = Double(entry.stepsToday ?? 0)
        let done = min(steps / Self.goal, 1)
        VStack(alignment: .leading, spacing: 6) {
            Classic.label("Steps today")
            Spacer(minLength: 0)
            Text(Int(steps).formatted()).font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(p.primary)
                .minimumScaleFactor(0.6)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(p.track)
                    Capsule().fill(Classic.teal).frame(width: max(geo.size.width * done, 4))
                }
            }
            .frame(height: 6)
            Text("\(Int((100 * steps / Self.goal).rounded()))% of goal · \(steps >= Self.goal ? "goal reached" : "\(Int(Self.goal - steps).formatted()) to go")")
                .font(.system(size: 9)).foregroundStyle(p.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

// MARK: - widget-alarm.js (medium)

struct ClassicAlarmView: View {
    let date: Date
    static let presets = ["05:30", "06:00", "06:30", "07:00", "07:30"]
    static let shortcutName = "Set Alarm"

    static func plus8h(from date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date.addingTimeInterval(8 * 3600))
        var h = c.hour ?? 0, m = Int((Double(c.minute ?? 0) / 5).rounded()) * 5
        if m == 60 { m = 0; h = (h + 1) % 24 }
        return String(format: "%02d:%02d", h, m)
    }

    static func url(_ time: String) -> URL {
        var c = URLComponents(string: "shortcuts://run-shortcut")!
        c.queryItems = [.init(name: "name", value: shortcutName), .init(name: "input", value: "text"), .init(name: "text", value: time)]
        return c.url!
    }

    var body: some View {
        let p = Classic.palette
        let tiles = Self.presets.map { ($0, false) } + [(Self.plus8h(from: date), true)]
        VStack(alignment: .leading, spacing: 8) {
            Classic.label("Alarm")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(tiles, id: \.0) { time, smart in
                    Link(destination: Self.url(time)) {
                        VStack(spacing: 0) {
                            Text(time).font(.system(size: 16, weight: .bold, design: .rounded)).monospacedDigit()
                            if smart { Text("+8 h").font(.system(size: 8, weight: .bold)) }
                        }
                        .foregroundStyle(smart ? Color(hex: 0x0B0F16) : p.primary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(smart ? Classic.teal : p.track, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }
}
