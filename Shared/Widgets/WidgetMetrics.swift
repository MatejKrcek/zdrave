import SwiftUI
import ZdraveCore
import ZdraveScoring

// MARK: - Configuration values (AppEnum conformances live in the widget target)

enum MetricKind: String, CaseIterable, Sendable, Codable {
    case recovery, strain, sleepScore, sleepNeed, energy, stress, virtualAge, steps, hrv, restingHR

    var title: String {
        switch self {
        case .recovery: "Recovery"
        case .strain: "Strain"
        case .sleepScore: "Sleep"
        case .sleepNeed: "Sleep need"
        case .energy: "Energy"
        case .stress: "Stress"
        case .virtualAge: "Virtual age"
        case .steps: "Steps"
        case .hrv: "HRV"
        case .restingHR: "Resting HR"
        }
    }

    var symbol: String {
        switch self {
        case .recovery: "bolt.heart.fill"
        case .strain: "flame.fill"
        case .sleepScore: "moon.fill"
        case .sleepNeed: "bed.double.fill"
        case .energy: "battery.75percent"
        case .stress: "waveform.path"
        case .virtualAge: "hourglass"
        case .steps: "figure.walk"
        case .hrv: "waveform.path.ecg"
        case .restingHR: "heart.fill"
        }
    }

    /// One-line definition shown when "Show what it means" is on.
    var definition: String {
        switch self {
        case .recovery: "How ready your body is, from last night vs. your normal"
        case .strain: "How hard your heart worked today"
        case .sleepScore: "How good last night's sleep was"
        case .sleepNeed: "Sleep your body needs tonight"
        case .energy: "Energy left: charged by rest, drained by the day"
        case .stress: "Heart rate vs. your calm level, while still"
        case .virtualAge: "How old your habits make your body look"
        case .steps: "Fitbit steps today"
        case .hrv: "Heartbeat variability overnight - higher is better"
        case .restingHR: "Lowest steady heart rate overnight - lower is better"
        }
    }

    var deepLink: URL {
        let host = switch self {
        case .recovery, .hrv, .restingHR: "recovery"
        case .strain: "strain"
        case .sleepScore, .sleepNeed: "sleep"
        case .energy: "energy"
        case .stress: "stress"
        case .virtualAge: "age"
        case .steps: "today"
        }
        return URL(string: "zdrave://\(host)")!
    }
}

enum WidgetStyleKind: String, CaseIterable, Sendable, Codable { case ring, number, trend }
enum TrendRange: Int, CaseIterable, Sendable, Codable { case week = 7, twoWeeks = 14, month = 30 }
enum WidgetLook: String, CaseIterable, Sendable, Codable { case zdrave, classic, mono }

struct MetricConfig: Sendable, Equatable {
    var metric: MetricKind = .recovery
    var style: WidgetStyleKind = .ring
    var trend: TrendRange = .week
    var showDefinition = true
    var look: WidgetLook = .zdrave
}

// MARK: - Palettes

struct WidgetPalette {
    let primary: Color
    let secondary: Color
    let tertiary: Color
    let track: Color
    let good: Color
    let bad: Color
    let accent: Color
    let mono: Bool
    let look: WidgetLook

    static func of(_ look: WidgetLook) -> WidgetPalette {
        switch look {
        case .zdrave:
            WidgetPalette(primary: Theme.textPrimary, secondary: Theme.textSecondary, tertiary: Theme.textTertiary,
                          track: Theme.cardRaised, good: Theme.recoveryHigh, bad: Theme.recoveryLow, accent: Theme.energy,
                          mono: false, look: look)
        case .classic:
            // The Scriptable widgets' night palette: #f2f5f9 text, #8b93a1 muted, #2fd4c6 accent, #30d158 better, #ff9f0a worse.
            WidgetPalette(primary: Color(hex: 0xF2F5F9), secondary: Color(hex: 0x8B93A1), tertiary: Color(hex: 0x5D6573),
                          track: Color.white.opacity(0.10), good: Color(hex: 0x30D158), bad: Color(hex: 0xFF9F0A),
                          accent: Color(hex: 0x2FD4C6), mono: false, look: look)
        case .mono:
            WidgetPalette(primary: .white, secondary: .white.opacity(0.65), tertiary: .white.opacity(0.4),
                          track: .white.opacity(0.15), good: .white, bad: .white, accent: .white, mono: true, look: look)
        }
    }

    /// Metric colour, flattened to white in the mono look.
    func tint(_ c: Color) -> Color { mono ? .white : c }

    /// Sleep-stage colour; in mono the stages stay distinguishable by opacity.
    func stage(_ kind: String, _ override: Color?) -> Color {
        if mono {
            return .white.opacity(["deep": 1.0, "rem": 0.75, "light": 0.45, "awake": 0.25][kind] ?? 0.45)
        }
        return override ?? WFmt.stageColor(kind)
    }

    @ViewBuilder var background: some View {
        switch look {
        case .zdrave: Theme.background
        case .classic: LinearGradient(colors: [Color(hex: 0x0B0F16), Color(hex: 0x151D2C)], startPoint: .top, endPoint: .bottom)
        case .mono: Color.black
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Readings

/// Everything a widget needs to draw one metric, independent of layout.
struct MetricReading {
    var value: String
    var unit: String
    /// 0...1 for rings / gauges; nil when the metric has no natural scale.
    var progress: Double?
    var caption: String
    var color: Color
    /// Extra lines for medium layouts (drivers, components, stages...).
    var details: [String]
    var hasData: Bool
}

extension ZdraveEntry {
    func reading(_ m: MetricKind) -> MetricReading {
        switch m {
        case .recovery:
            let r = recovery
            let drivers = (r?.terms ?? []).filter { $0.missingReason == nil }.sorted { abs($0.points) > abs($1.points) }.prefix(3)
                .map { "\(short($0.key)) \($0.points >= 0 ? "+" : "−")\(Int(abs($0.points).rounded()))" }
            return MetricReading(value: r?.shortValue ?? "--", unit: r?.value != nil ? "%" : "", progress: (r?.value ?? 0) / 100,
                                 caption: r?.bandWord ?? "No data yet", color: r?.widgetColor ?? Theme.calibrating,
                                 details: drivers, hasData: r?.value != nil)
        case .strain:
            let s = strain
            let target = s?.targetLow.flatMap { lo in s?.targetHigh.map { "target \(Int(lo.rounded()))–\(Int($0.rounded()))" } }
            return MetricReading(value: s?.breakdown.shortValue ?? "--", unit: s?.breakdown.value != nil ? "%" : "",
                                 progress: min((s?.breakdown.value ?? 0) / 120, 1), caption: target ?? "today",
                                 color: Theme.strain,
                                 details: s.map { ["active \(Int($0.activeStrain.rounded()))% · passive \(Int($0.passiveStrain.rounded()))%",
                                                   "load \(Int($0.load.rounded()))"] } ?? [],
                                 hasData: s?.breakdown.value != nil)
        case .sleepScore:
            let s = sleep?.score
            let stagesLine = ["deep", "rem", "light"].compactMap { k in stageMinutes[k].map { "\(k.capitalized) \(WFmt.compactHM(Double($0)))" } }
            return MetricReading(value: s?.shortValue ?? "--", unit: "", progress: (s?.value ?? 0) / 100,
                                 caption: asleepMinutes.map { "\(WFmt.hm(Double($0))) asleep" } ?? "no sleep",
                                 color: Theme.sleep, details: stagesLine, hasData: s?.value != nil)
        case .sleepNeed:
            let n = sleep?.need
            return MetricReading(value: n.map { WFmt.clock($0.needTonightHours * 60) } ?? "--", unit: n == nil ? "" : "h",
                                 progress: n.map { min($0.needTonightHours / 10, 1) }, caption: n.map { "bed by \(WFmt.clock($0.bedtime.bedMinuteOfDay))" } ?? "",
                                 color: Theme.sleep,
                                 details: n.map { ["debt \(WFmt.compactHM($0.debtPerNightHours * 60))/night",
                                                   "wake \(WFmt.clock($0.bedtime.wakeMinuteOfDay))"] } ?? [],
                                 hasData: n != nil)
        case .energy:
            let e = energy
            return MetricReading(value: e?.end.map { "\(Int($0.rounded()))" } ?? "--", unit: "", progress: (e?.end ?? 0) / 100,
                                 caption: e?.wake.map { "at wake \(Int($0.rounded()))" } ?? "of 100", color: Theme.energy,
                                 details: e?.lowest.map { ["lowest \(Int($0.rounded()))"] } ?? [], hasData: e?.end != nil)
        case .stress:
            let a = stress?.average
            let word = a.map { $0 >= 75 ? "High" : $0 >= 50 ? "Elevated" : $0 >= 25 ? "Balanced" : "Calm" } ?? "No data yet"
            return MetricReading(value: a.map { "\(Int($0.rounded()))" } ?? "--", unit: "", progress: (a ?? 0) / 100,
                                 caption: word, color: a.map(WFmt.stressColor) ?? Theme.calibrating,
                                 details: stress.map { ["calm \(WFmt.compactHM(Double($0.minutesCalm)))",
                                                        "high \(WFmt.compactHM(Double($0.minutesHigh)))"] } ?? [],
                                 hasData: a != nil)
        case .virtualAge:
            let va = virtualAge
            return MetricReading(value: va.map { String(format: "%.1f", $0.virtualAge) } ?? "--", unit: "", progress: nil,
                                 caption: va.map { String(format: "%@%.1f yrs · %@", $0.delta < 0 ? "−" : "+", abs($0.delta), $0.paceDirection) } ?? "",
                                 color: Theme.age,
                                 details: (va?.rows ?? []).filter { $0.source != "neutral" }.sorted { abs($0.years) > abs($1.years) }.prefix(3)
                                    .map { String(format: "%@ %@%.1f", $0.label, $0.years >= 0 ? "+" : "−", abs($0.years)) },
                                 hasData: va != nil)
        case .steps:
            let s = Double(stepsToday ?? 0)
            return MetricReading(value: stepsToday.map { $0 >= 10_000 ? String(format: "%.1fk", Double($0) / 1000) : $0.formatted() } ?? "--",
                                 unit: "", progress: min(s / 10_000, 1),
                                 caption: s >= 10_000 ? "goal reached" : "\(Int(10_000 - s).formatted()) to go",
                                 color: Theme.energy, details: [], hasData: stepsToday != nil)
        case .hrv:
            let dev = zip(hrv, hrvBaseline).map { ($0.0 - $0.1) / $0.1 * 100 }
            return MetricReading(value: hrv.map { "\(Int($0.rounded()))" } ?? "--", unit: "ms", progress: nil,
                                 caption: hrvBaseline.map { "normal \(Int($0.rounded()))" } ?? "",
                                 color: dev.map { $0 >= 0 ? Theme.recoveryHigh : Theme.recoveryLow } ?? Theme.recoveryHigh,
                                 details: dev.map { [String(format: "%+.0f%% vs. normal", $0)] } ?? [], hasData: hrv != nil)
        case .restingHR:
            let dev = zip(restingHR, restingHRBaseline).map { ($0.0 - $0.1) / $0.1 * 100 }
            return MetricReading(value: restingHR.map { "\(Int($0.rounded()))" } ?? "--", unit: "bpm", progress: nil,
                                 caption: restingHRBaseline.map { "normal \(Int($0.rounded()))" } ?? "",
                                 color: dev.map { $0 <= 0 ? Theme.recoveryHigh : Theme.recoveryLow } ?? Theme.recoveryLow,
                                 details: dev.map { [String(format: "%+.0f%% vs. normal", $0)] } ?? [], hasData: restingHR != nil)
        }
    }

    private func short(_ key: String) -> String {
        ["hrv": "HRV", "rhr": "RHR", "respRate": "Resp", "temperature": "Temp", "spo2": "SpO₂"][key] ?? key
    }

    private func zip(_ a: Double?, _ b: Double?) -> (Double, Double)? {
        guard let a, let b, b != 0 else { return nil }
        return (a, b)
    }
}
