import Foundation
import SwiftData
import SwiftUI
import ZdraveCore
import ZdraveScoring

// MARK: - Metrics

/// The overnight vitals the Health tab shows, one card and one detail screen each.
enum VitalMetric: String, CaseIterable, Identifiable, Hashable {
    case rhr, hrv, respRate, spo2, skinTemp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rhr: "Resting heart rate (RHR)"
        case .hrv: "Heart rate variability (HRV)"
        case .respRate: "Breathing rate"
        case .spo2: "Blood oxygen (SpO₂)"
        case .skinTemp: "Skin temperature variation"
        }
    }

    var shortTitle: String {
        switch self {
        case .rhr: "Resting heart rate"
        case .hrv: "HRV"
        case .respRate: "Breathing rate"
        case .spo2: "Blood oxygen"
        case .skinTemp: "Skin temperature"
        }
    }

    var unit: String {
        switch self {
        case .rhr: "bpm"
        case .hrv: "ms"
        case .respRate: "breaths/min"
        case .spo2: "%"
        case .skinTemp: "°C"
        }
    }

    var digits: Int {
        switch self {
        case .rhr, .hrv: 0
        case .respRate, .spo2, .skinTemp: 1
        }
    }

    /// `Baseline.metric` key written by ScoreComputer.
    var baselineKey: String {
        switch self {
        case .rhr: "rhr"
        case .hrv: "hrv"
        case .respRate: "respRate"
        case .spo2: "spo2"
        case .skinTemp: "temperature"
        }
    }

    var term: GlossaryTerm {
        switch self {
        case .rhr: .rhr
        case .hrv: .hrv
        case .respRate: .respRate
        case .spo2: .spo2
        case .skinTemp: .skinTemp
        }
    }

    var explanation: String {
        switch self {
        case .rhr:
            "Your lowest steady heart rate, measured mostly while you sleep. A value higher than your usual can follow hard training, alcohol, a late meal, stress or a starting illness."
        case .hrv:
            "How much the time between heartbeats varies during sleep. A value lower than your usual often means your body is under more load than normal; compare it only with your own range."
        case .respRate:
            "How many breaths you take per minute while asleep. It is usually very stable, so a value higher than your usual is worth noticing."
        case .spo2:
            "The average share of oxygen in your blood during sleep. Most nights sit in a narrow range; single low nights are often a measurement artefact."
        case .skinTemp:
            "How much your skin temperature during sleep differs from your Fitbit baseline. Small swings are normal; a value higher than your usual for several nights can come with illness, alcohol or a warm room."
        }
    }

    func value(_ v: DailyVitals) -> Double? {
        switch self {
        case .rhr: v.restingHR.map(Double.init)
        case .hrv: v.hrvAvgMs
        case .respRate: v.respRate
        case .spo2: v.spo2Avg
        case .skinTemp:
            if let n = v.nightlyTempC, let b = v.fitbitTempBaselineC { n - b } else { nil }
        }
    }

    /// The number alone ("63", "-0.3").
    func number(_ x: Double) -> String {
        let factor = pow(10, Double(digits))
        let rounded = (x * factor).rounded() / factor
        let s = String(format: "%.\(digits)f", rounded == 0 ? 0 : rounded)
        if self == .skinTemp, x >= 0.05 { return "+" + s }
        return s
    }

    /// The number with its unit ("63 bpm", "-0.3 °C", "97.2%").
    func format(_ x: Double) -> String {
        self == .spo2 ? number(x) + "%" : number(x) + " " + unit
    }
}

/// One day's value of a metric.
struct VitalPoint: Identifiable, Hashable {
    let day: CivilDay
    let value: Double
    var id: String { day.description }
}

/// The person's normal range: baseline mean ± 1 SD.
struct NormalBand: Equatable {
    let low: Double
    let high: Double
    func contains(_ x: Double) -> Bool { x >= low && x <= high }
}

/// One day's heart-rate range from the minute data.
struct DailyHRRange: Sendable, Identifiable, Hashable {
    let day: CivilDay
    let low: Int
    let high: Int
    var id: String { day.description }
}

/// One minute of heart rate placed on the day's local clock.
struct HRMinutePoint: Identifiable {
    let hour: Double
    let avg: Double
    let low: Int
    let high: Int
    /// Increments after a gap of more than 5 minutes (watch off), so the line breaks there.
    var segment = 0
    var id: Double { hour }
}

/// Where the Health tab can navigate.
enum HealthRoute: Hashable {
    case heartRate
    case vital(VitalMetric)
}

// MARK: - Loading

@MainActor
enum HealthStore {
    static var today: CivilDay { CivilDay(.now, utcOffsetSeconds: TimeZone.current.secondsFromGMT()) }

    /// Real instant the civil day starts at in the phone's time zone, using that day's own UTC offset (DST safe).
    nonisolated static func localStart(_ day: CivilDay) -> Date {
        let guess = day.utcMidnight
        let offset = TimeZone.current.secondsFromGMT(for: guess)
        let start = day.start(utcOffsetSeconds: offset)
        return day.start(utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: start))
    }

    /// Date used on chart x axes for a civil day (its local midnight).
    nonisolated static func chartDate(_ day: CivilDay) -> Date { localStart(day) }

    static func vitals(from: CivilDay, to: CivilDay, context: ModelContext) -> [DailyVitals] {
        let lo = from.description, hi = to.description
        return (try? context.fetch(FetchDescriptor<DailyVitals>(
            predicate: #Predicate { $0.day >= lo && $0.day <= hi }, sortBy: [SortDescriptor(\.day)]
        ))) ?? []
    }

    static func points(_ metric: VitalMetric, _ rows: [DailyVitals]) -> [VitalPoint] {
        rows.compactMap { r in
            guard let d = CivilDay(r.day), let v = metric.value(r) else { return nil }
            return VitalPoint(day: d, value: v)
        }
    }

    /// Normal band from the newest baseline row on or before `asOf`. Nil while the baseline has no spread yet.
    static func band(_ metric: VitalMetric, asOf: CivilDay, context: ModelContext) -> NormalBand? {
        let key = metric.baselineKey, upTo = asOf.description
        var d = FetchDescriptor<ZdraveCore.Baseline>(
            predicate: #Predicate { $0.metric == key && $0.day <= upTo }, sortBy: [SortDescriptor(\.day, order: .reverse)]
        )
        d.fetchLimit = 1
        guard let b = (try? context.fetch(d))?.first, b.sd > 0 else { return nil }
        var center = b.mean
        if metric == .skinTemp {
            // The stored baseline is of the absolute nightly temperature; the card shows the variation from
            // Fitbit's own baseline, so shift the band by the newest Fitbit baseline.
            var v = FetchDescriptor<DailyVitals>(
                predicate: #Predicate { $0.day <= upTo && $0.fitbitTempBaselineC != nil },
                sortBy: [SortDescriptor(\.day, order: .reverse)]
            )
            v.fetchLimit = 1
            guard let fitbit = (try? context.fetch(v))?.first?.fitbitTempBaselineC else { return nil }
            center -= fitbit
        }
        return NormalBand(low: center - b.sd, high: center + b.sd)
    }

    /// Minute heart rate of one civil day, on that day's local clock (0...24 h).
    static func minutes(of day: CivilDay, context: ModelContext) -> [HRMinutePoint] {
        let start = localStart(day)
        let end = localStart(day.adding(days: 1))
        let rows = (try? context.fetch(FetchDescriptor<MinuteHeartRate>(
            predicate: #Predicate { $0.minute >= start && $0.minute < end }, sortBy: [SortDescriptor(\.minute)]
        ))) ?? []
        let google = DataSourceKind.googleHealth.rawValue
        var byMinute: [Date: MinuteHeartRate] = [:]
        for r in rows where byMinute[r.minute] == nil || r.source == google { byMinute[r.minute] = r }
        var points = byMinute.values
            .map { HRMinutePoint(hour: $0.minute.timeIntervalSince(start) / 3600, avg: $0.avg, low: $0.min, high: $0.max) }
            .sorted { $0.hour < $1.hour }
        var seg = 0
        for i in points.indices {
            if i > 0, points[i].hour - points[i - 1].hour > 5.0 / 60 { seg += 1 }
            points[i].segment = seg
        }
        return points
    }

    /// Daily min–max heart rate for every civil day in `from...to`, aggregated off the main thread.
    nonisolated static func dailyRanges(from: CivilDay, to: CivilDay, container: ModelContainer) async -> [DailyHRRange] {
        let start = localStart(from)
        let end = localStart(to.adding(days: 1))
        return await Task.detached(priority: .userInitiated) { () -> [DailyHRRange] in
            let ctx = ModelContext(container)
            var d = FetchDescriptor<MinuteHeartRate>(predicate: #Predicate { $0.minute >= start && $0.minute < end })
            d.propertiesToFetch = [\.minute, \.min, \.max]
            let rows = (try? ctx.fetch(d)) ?? []
            let tz = TimeZone.current
            var acc: [CivilDay: (Int, Int)] = [:]
            for r in rows where r.min > 0 && r.max > 0 {
                let day = CivilDay(r.minute, utcOffsetSeconds: tz.secondsFromGMT(for: r.minute))
                if let cur = acc[day] {
                    acc[day] = (Swift.min(cur.0, r.min), Swift.max(cur.1, r.max))
                } else {
                    acc[day] = (r.min, r.max)
                }
            }
            return acc.map { DailyHRRange(day: $0.key, low: $0.value.0, high: $0.value.1) }.sorted { $0.day < $1.day }
        }.value
    }

    static func strain(of day: CivilDay, context: ModelContext) -> StrainResult? {
        let key = day.description
        return (try? context.fetch(FetchDescriptor<DailyScores>(predicate: #Predicate { $0.day == key })))?.first?.decodedStrain
    }

    // MARK: Helpers

    nonisolated static func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }

    nonisolated static func format(_ day: CivilDay, _ template: String) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: day.utcMidnight)
    }

    /// "Today", "Yesterday" or "Nov 12".
    static func relativeLabel(_ day: CivilDay) -> String {
        let t = today
        if day == t { return "Today" }
        if day == t.adding(days: -1) { return "Yesterday" }
        return format(day, "MMM d")
    }

    /// Single-letter weekday (M T W T F S S).
    nonisolated static func weekdayLetter(_ day: CivilDay) -> String {
        ["S", "M", "T", "W", "T", "F", "S"][day.weekday - 1]
    }
}

// MARK: - Heart-rate zones

enum HRZoneStyle {
    /// Index 0 = below zone 1, then zones 1...5. Same colours as the Strain screen's zone card.
    static let colors: [Color] = [Theme.textTertiary, Theme.energy, Theme.recoveryHigh, Theme.recoveryMid, Theme.stress, Theme.recoveryLow]
    static let names = ["Below zones", "Warm-up", "Easy", "Moderate", "Hard", "Peak"]
}

// MARK: - Periods

/// A period (reusing the Sleep tab's periods) shifted `back` whole periods into the past.
struct PeriodWindow: Equatable {
    let period: SleepView.Period
    let back: Int
    let today: CivilDay

    var end: CivilDay { today.adding(days: -back * period.days) }
    var start: CivilDay { end.adding(days: -(period.days - 1)) }

    var label: String {
        if period == .day {
            return back == 0 ? "Today" : back == 1 ? "Yesterday" : HealthStore.format(end, "EEE MMM d")
        }
        let sameYear = start.year == end.year && end.year == today.year
        let t = sameYear ? "MMM d" : "MMM d yyyy"
        return "\(HealthStore.format(start, t)) – \(HealthStore.format(end, t))"
    }

    static func short(_ p: SleepView.Period) -> String {
        switch p {
        case .day: "D"
        case .week: "W"
        case .month: "M"
        case .quarter: "3M"
        case .year: "Y"
        }
    }

    /// What one chart point stands for in this period.
    var bucketName: String {
        switch period {
        case .quarter: "weekly averages"
        case .year: "monthly averages"
        default: "per day"
        }
    }

    /// Start of the bucket a day falls in (a day, a week from the period start, or a calendar month).
    func bucket(_ day: CivilDay) -> CivilDay {
        switch period {
        case .quarter: start.adding(days: start.days(to: day) / 7 * 7)
        case .year: CivilDay(year: day.year, month: day.month, day: 1)
        default: day
        }
    }

    /// Middle of the bucket that starts on `bucketDay`, so marks sit centred in their day, week or month.
    func midDate(_ bucketDay: CivilDay) -> Date {
        let span: Int
        switch period {
        case .quarter: span = min(7, bucketDay.days(to: end) + 1)
        case .year:
            let next = bucketDay.month == 12 ? CivilDay(year: bucketDay.year + 1, month: 1, day: 1)
                : CivilDay(year: bucketDay.year, month: bucketDay.month + 1, day: 1)
            span = bucketDay.days(to: min(next, end.adding(days: 1)))
        default: span = 1
        }
        return HealthStore.chartDate(bucketDay).addingTimeInterval(Double(max(span, 1)) * 43200)
    }

    var chartUnit: Calendar.Component {
        switch period {
        case .quarter: .weekOfYear
        case .year: .month
        default: .day
        }
    }
}

/// D / W / M / 3M / Y picker plus the "‹ Oct 16 – Nov 15 ›" row with a reset button.
struct PeriodControls: View {
    @Binding var period: SleepView.Period
    @Binding var back: Int
    let window: PeriodWindow

    var body: some View {
        VStack(spacing: 10) {
            Picker("Period", selection: $period) {
                ForEach(SleepView.Period.allCases) { Text(PeriodWindow.short($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Button { back += 1 } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36) }
                Spacer()
                Text(window.label).font(.headline)
                if back > 0 {
                    Button { back = 0 } label: {
                        Image(systemName: "arrow.uturn.forward.circle").font(.subheadline)
                    }
                    .accessibilityLabel("Back to the current period")
                }
                Spacer()
                Button { back = max(back - 1, 0) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36) }
                    .disabled(back == 0)
            }
            .foregroundStyle(Theme.textPrimary)
        }
        .onChange(of: period) { back = 0 }
    }
}

/// Card shown when a period has nothing stored.
struct HealthEmptyCard: View {
    var text = "No data for this period yet."
    var note: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(.subheadline).foregroundStyle(Theme.textSecondary)
            if let note { Text(note).font(.caption2).foregroundStyle(Theme.textTertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }
}
