import Foundation
import SwiftData
import SwiftUI
import WidgetKit
import ZdraveCore
import ZdraveScoring

// Shared by the widget extension (real widgets) and the app (DEBUG widget gallery), so what the gallery shows is
// exactly what the home screen shows. Widgets only READ the store; they never call the API.

struct ZdraveEntry: TimelineEntry {
    struct Stage: Sendable {
        let start: Date
        let end: Date
        let kind: String
    }

    let date: Date
    var day: String?
    var recovery: ScoreResult?
    var sleep: SleepBundle?
    var strain: StrainResult?
    var energy: EnergyResult?
    var stress: StressResult?
    var virtualAge: VirtualAgeResult?
    var asleepMinutes: Int?
    var inBedMinutes: Int?
    var sleepStart: Date?
    var sleepEnd: Date?
    var stageMinutes: [String: Int] = [:]      // deep / rem / light / awake
    var stages: [Stage] = []
    var stepsToday: Int?
    var hrv: Double?
    var restingHR: Double?
    var hrvBaseline: Double?
    var restingHRBaseline: Double?
    /// Average minutes asleep over 7 / 30 / 90 days (the classic Readiness widget's footer).
    var avgSleep7: Double?
    var avgSleep30: Double?
    var avgSleep90: Double?
    /// Last 30 days per metric, oldest first (nil = no value that day).
    var history: [MetricKind: [Double?]] = [:]

    var stressTrend: [Double?] { Array((history[.stress] ?? []).suffix(14)) }

    static let empty = ZdraveEntry(date: .now)

    static var placeholder: ZdraveEntry {
        var e = ZdraveEntry(date: .now)
        e.recovery = ScoreResult(metric: "recovery", value: 72, state: .ok, band: .high, formula: "", terms: [
            Term(key: "hrv", name: "Heart rate variability", value: 52, unit: "ms", weight: 0.55, points: 7),
            Term(key: "rhr", name: "Resting heart rate", value: 57, unit: "bpm", weight: 0.2, points: 2),
        ])
        e.asleepMinutes = 462
        e.stageMinutes = ["deep": 68, "rem": 104, "light": 270, "awake": 20]
        e.stepsToday = 8420
        e.history = Dictionary(uniqueKeysWithValues: MetricKind.allCases.map { k in
            (k, (0..<30).map { Double(30 + ($0 * 7) % 45) })
        })
        return e
    }

    static func load(at date: Date = .now) -> ZdraveEntry {
        guard let container = try? ZdraveStore.makeContainer(readOnly: true) else { return .empty }
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<DailyScores>(sortBy: [SortDescriptor(\.day, order: .reverse)])
        descriptor.fetchLimit = 31
        let rows = (try? context.fetch(descriptor)) ?? []
        guard let latest = rows.first(where: { $0.recovery != nil || $0.sleepScore != nil || $0.strain != nil }) else { return .empty }
        let key = latest.day
        var e = ZdraveEntry(date: date, day: key)
        e.recovery = latest.decodedRecovery
        e.sleep = latest.decodedSleep
        e.strain = latest.decodedStrain
        e.energy = latest.decodedEnergy
        e.stress = latest.decodedStress
        e.virtualAge = latest.decodedVirtualAge

        if let main = (try? context.fetch(FetchDescriptor<SleepSession>(predicate: #Predicate { $0.wakeDay == key && $0.isMain })))?.first {
            e.asleepMinutes = main.minutesAsleep
            e.inBedMinutes = main.minutesInBed
            e.sleepStart = main.start
            e.sleepEnd = main.end
            e.stageMinutes = ["deep": main.deepMinutes ?? 0, "rem": main.remMinutes ?? 0, "light": main.lightMinutes ?? 0,
                              "awake": main.minutesAwake]
            e.stages = main.stages.sorted { $0.start < $1.start }.map { Stage(start: $0.start, end: $0.end, kind: $0.kind) }
        }

        // Sleep averages (7 / 30 / 90 nights of main sleep).
        let from90 = CivilDay(key).map { $0.adding(days: -90).description } ?? ""
        let mains = ((try? context.fetch(FetchDescriptor<SleepSession>(
            predicate: #Predicate { $0.isMain && $0.wakeDay > from90 }, sortBy: [SortDescriptor(\.wakeDay, order: .reverse)]
        ))) ?? []).map { Double($0.minutesAsleep) }
        func avg(_ n: Int) -> Double? {
            let slice = mains.prefix(n)
            return slice.isEmpty ? nil : slice.reduce(0, +) / Double(slice.count)
        }
        e.avgSleep7 = avg(7); e.avgSleep30 = avg(30); e.avgSleep90 = avg(90)

        // Vitals + baselines for the latest day.
        let from30 = CivilDay(key).map { $0.adding(days: -30).description } ?? ""
        let vitals = (try? context.fetch(FetchDescriptor<DailyVitals>(predicate: #Predicate { $0.day > from30 && $0.day <= key }))) ?? []
        let vitalsByDay = Dictionary(vitals.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        e.stepsToday = vitalsByDay[key]?.steps
        e.hrv = vitalsByDay[key]?.hrvAvgMs
        e.restingHR = vitalsByDay[key]?.restingHR.map(Double.init)
        for b in (try? context.fetch(FetchDescriptor<ZdraveCore.Baseline>(predicate: #Predicate { $0.day == key }))) ?? [] {
            if b.metric == "hrv" { e.hrvBaseline = b.mean }
            if b.metric == "rhr" { e.restingHRBaseline = b.mean }
        }

        // 30-day history per metric (oldest first).
        let scoresByDay = Dictionary(rows.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        if let today = CivilDay(key) {
            let days = (0..<30).reversed().map { today.adding(days: -$0).description }
            func series(_ f: (String) -> Double?) -> [Double?] { days.map(f) }
            e.history[.recovery] = series { scoresByDay[$0]?.recovery }
            e.history[.strain] = series { scoresByDay[$0]?.strain }
            e.history[.sleepScore] = series { scoresByDay[$0]?.sleepScore }
            e.history[.sleepNeed] = series { scoresByDay[$0]?.sleepNeedMinutes }
            e.history[.energy] = series { scoresByDay[$0]?.energyEnd }
            e.history[.stress] = series { scoresByDay[$0]?.stressAverage }
            e.history[.virtualAge] = series { scoresByDay[$0]?.virtualAge }
            e.history[.steps] = series { vitalsByDay[$0]?.steps.map(Double.init) }
            e.history[.hrv] = series { vitalsByDay[$0]?.hrvAvgMs }
            e.history[.restingHR] = series { vitalsByDay[$0]?.restingHR.map(Double.init) }
        }
        return e
    }
}

// MARK: - Helpers

extension ScoreResult {
    var widgetColor: Color {
        guard state == .ok else { return Theme.calibrating }
        switch band {
        case .high: return Theme.recoveryHigh
        case .medium: return Theme.recoveryMid
        case .low: return Theme.recoveryLow
        case .neutral: return Theme.calibrating
        }
    }
    var shortValue: String { value.map { "\(Int($0.rounded()))" } ?? "--" }
    var bandWord: String {
        switch (state, band) {
        case (.calibrating, _): "Calibrating"
        case (.insufficientData, _): "No data yet"
        case (_, .high): "Primed"
        case (_, .medium): "Steady"
        case (_, .low): "Recharge"
        default: ""
        }
    }
}

enum WFmt {
    static func hm(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    static func compactHM(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m >= 60 ? "\(m / 60)h\(String(format: "%02d", m % 60))m" : "\(m)m"
    }

    static func clock(_ minuteOfDay: Double) -> String {
        let m = (Int(minuteOfDay.rounded()) % 1440 + 1440) % 1440
        return String(format: "%d:%02d", m / 60, m % 60)
    }

    static func time(_ d: Date?) -> String {
        guard let d else { return "--" }
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func stressColor(_ v: Double) -> Color {
        v >= 75 ? Theme.recoveryLow : v >= 50 ? Theme.stress : v >= 25 ? Theme.recoveryMid : Theme.energy
    }

    static func stageColor(_ kind: String) -> Color {
        switch kind {
        case "deep": Theme.sleep
        case "rem": Theme.energy
        case "awake": Theme.recoveryMid
        default: Theme.strain.opacity(0.8)
        }
    }
}
