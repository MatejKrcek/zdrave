import Foundation
import SwiftData
import ZdraveCore
import ZdraveScoring

/// Everything the Today / detail screens need for one civil day, decoded from SwiftData.
@MainActor
struct DayData {
    let day: CivilDay
    var scores: DailyScores?
    var recovery: ScoreResult?
    var sleep: SleepBundle?
    var virtualAge: VirtualAgeResult?
    var strain: StrainResult?
    var stress: StressResult?
    var energy: EnergyResult?
    var hrr: [HRRResult] = []
    var workouts: [Workout] = []
    var vitals: DailyVitals?
    var baselines: [String: ZdraveCore.Baseline] = [:]
    var mainSleep: SleepSession?
    var history: [DailyScores] = []

    static func load(_ day: CivilDay, context: ModelContext, historyDays: Int = 30) -> DayData {
        let key = day.description
        var data = DayData(day: day)
        data.scores = try? context.fetch(FetchDescriptor<DailyScores>(predicate: #Predicate { $0.day == key })).first
        let decoder = JSONDecoder()
        data.recovery = data.scores?.recoveryBreakdown.flatMap { try? decoder.decode(ScoreResult.self, from: $0) }
        data.sleep = data.scores?.sleepBreakdown.flatMap { try? decoder.decode(SleepBundle.self, from: $0) }
        data.virtualAge = data.scores?.decodedVirtualAge
        data.strain = data.scores?.strainBreakdown.flatMap { try? decoder.decode(StrainResult.self, from: $0) }
        data.stress = data.scores?.stressCurve.flatMap { try? decoder.decode(StressResult.self, from: $0) }
        data.energy = data.scores?.energyCurve.flatMap { try? decoder.decode(EnergyResult.self, from: $0) }
        data.hrr = data.scores?.heartRateRecovery.flatMap { try? decoder.decode([HRRResult].self, from: $0) } ?? []
        let dayStart = day.start(utcOffsetSeconds: TimeZone.current.secondsFromGMT())
        let dayEnd = dayStart.addingTimeInterval(86400)
        data.workouts = (try? context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.start >= dayStart && $0.start < dayEnd }, sortBy: [SortDescriptor(\.start)]
        ))) ?? []
        data.vitals = try? context.fetch(FetchDescriptor<DailyVitals>(predicate: #Predicate { $0.day == key })).first
        for b in (try? context.fetch(FetchDescriptor<ZdraveCore.Baseline>(predicate: #Predicate { $0.day == key }))) ?? [] {
            data.baselines[b.metric] = b
        }
        data.mainSleep = try? context.fetch(FetchDescriptor<SleepSession>(
            predicate: #Predicate { $0.wakeDay == key && $0.isMain }
        )).first
        let from = day.adding(days: -historyDays).description
        data.history = (try? context.fetch(FetchDescriptor<DailyScores>(
            predicate: #Predicate { $0.day > from && $0.day <= key }, sortBy: [SortDescriptor(\.day)]
        ))) ?? []
        return data
    }

    var hypnogram: [HypnogramView.Segment] {
        (mainSleep?.stages ?? []).sorted { $0.start < $1.start }
            .map { HypnogramView.Segment(start: $0.start, end: $0.end, kind: $0.kind) }
    }

    /// Overnight vitals with their personal baselines, for the "vs your baseline" card.
    struct VitalRow: Identifiable {
        let id: String
        let name: String
        let value: String
        let baseline: String?
        let deviationPercent: Double?
        let isGood: Bool?
        let symbol: String
    }

    var vitalRows: [VitalRow] {
        guard let v = vitals else { return [] }
        func row(_ key: String, _ name: String, _ symbol: String, _ value: Double?, unit: String, digits: Int,
                 higherIsBetter: Bool?, baselineTransform: (Double) -> Double = { $0 }) -> VitalRow? {
            guard let value else { return nil }
            let base = baselines[key].map { baselineTransform($0.mean) }
            let dev = base.map { $0 != 0 ? (value - $0) / $0 * 100 : 0 }
            let good: Bool? = dev.flatMap { d in
                guard let higherIsBetter, abs(d) >= 1 else { return nil }
                return (d > 0) == higherIsBetter
            }
            let fmt = "%.\(digits)f"
            return VitalRow(id: key, name: name, value: String(format: fmt, value) + " " + unit,
                            baseline: base.map { String(format: fmt, $0) + " " + unit },
                            deviationPercent: dev, isGood: good, symbol: symbol)
        }
        return [
            row("hrv", "HRV", "waveform.path.ecg", v.hrvAvgMs, unit: "ms", digits: 0, higherIsBetter: true),
            row("rhr", "Resting HR", "heart.fill", v.restingHR.map(Double.init), unit: "bpm", digits: 0, higherIsBetter: false),
            row("respRate", "Respiratory rate", "lungs.fill", v.respRate, unit: "/min", digits: 1, higherIsBetter: false),
            row("spo2", "Blood oxygen", "drop.fill", v.spo2Avg, unit: "%", digits: 1, higherIsBetter: true),
            row("temperature", "Skin temperature", "thermometer.medium", v.nightlyTempC, unit: "°C", digits: 2, higherIsBetter: nil),
        ].compactMap { $0 }
    }
}
