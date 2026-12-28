import Charts
import SwiftData
import SwiftUI
import ZdraveCore

/// Raw synced data, unprocessed - proves sync works before any scoring exists.
struct RawChartsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DailyVitals.day, order: .reverse) private var vitals: [DailyVitals]
    @Query(filter: #Predicate<SleepSession> { $0.isMain }, sort: \SleepSession.end, order: .reverse) private var sleeps: [SleepSession]
    @State private var heartRate: [(Date, Double)] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                chartCard("Heart rate · last 24 h (per minute)", color: Theme.recoveryLow) {
                    Chart(heartRate, id: \.0) { LineMark(x: .value("Time", $0.0), y: .value("BPM", $0.1)) }
                        .chartYScale(domain: .automatic(includesZero: false))
                }
                chartCard("Resting HR · 30 days", color: Theme.recoveryLow) {
                    Chart(recent.compactMap { v in v.restingHR.map { (v.day, Double($0)) } }, id: \.0) {
                        LineMark(x: .value("Day", $0.0), y: .value("bpm", $0.1)); PointMark(x: .value("Day", $0.0), y: .value("bpm", $0.1))
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                }
                chartCard("HRV (avg RMSSD) · 30 days", color: Theme.recoveryHigh) {
                    Chart(recent.compactMap { v in v.hrvAvgMs.map { (v.day, $0) } }, id: \.0) {
                        LineMark(x: .value("Day", $0.0), y: .value("ms", $0.1)); PointMark(x: .value("Day", $0.0), y: .value("ms", $0.1))
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                }
                chartCard("Sleep · 30 nights (hours asleep)", color: Theme.sleep) {
                    Chart(Array(sleeps.prefix(30)), id: \SleepSession.uid) {
                        BarMark(x: .value("Night", $0.wakeDay), y: .value("h", Double($0.minutesAsleep) / 60))
                    }
                }
                chartCard("Skin temp vs Fitbit baseline · 30 days (°C)", color: Theme.stress) {
                    Chart(tempDeltas, id: \.0) { BarMark(x: .value("Day", $0.0), y: .value("Δ°C", $0.1)) }
                }
                chartCard("Steps · 30 days", color: Theme.energy) {
                    Chart(recent.compactMap { v in v.steps.map { (v.day, $0) } }, id: \.0) {
                        BarMark(x: .value("Day", $0.0), y: .value("steps", $0.1))
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Raw data")
        .task { loadHeartRate() }
    }

    private var recent: [DailyVitals] { Array(vitals.prefix(30)).reversed() }

    private var tempDeltas: [(String, Double)] {
        recent.compactMap { v -> (String, Double)? in
            guard let n = v.nightlyTempC, let b = v.fitbitTempBaselineC else { return nil }
            return (v.day, n - b)
        }
    }

    private func loadHeartRate() {
        let since = Date().addingTimeInterval(-86400)
        let rows = (try? context.fetch(FetchDescriptor<MinuteHeartRate>(
            predicate: #Predicate { $0.minute >= since }, sortBy: [SortDescriptor(\.minute)]
        ))) ?? []
        heartRate = rows.map { ($0.minute, $0.avg) }
    }

    private func chartCard<C: View>(_ title: String, color: Color, @ViewBuilder chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(Theme.label).foregroundStyle(Theme.textTertiary)
            chart()
                .foregroundStyle(color)
                .chartXAxis(.hidden)
                .frame(height: 140)
        }
        .zdraveCard()
    }
}
