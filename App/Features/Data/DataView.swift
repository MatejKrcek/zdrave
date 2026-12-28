import SwiftData
import SwiftUI
import ZdraveCore

/// Phase 1 debug screen: what's stored locally per data type, when each was last synced, and raw charts.
struct DataView: View {
    @Environment(AppSession.self) private var session
    @Environment(SyncCoordinator.self) private var sync
    @Environment(\.modelContext) private var context
    @Query(sort: \SyncState.dataType) private var syncStates: [SyncState]
    @State private var counts: [(String, Int)] = []
    /// Pushed from Settings ("Data & sync") since its tab went to Health; then it must not open its own stack.
    var embedded = false

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    private var content: some View {
        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    account
                    if let p = sync.progress { SyncProgressBanner(progress: p) }
                    syncStatus
                    countsCard
                    NavigationLink("Raw data charts") { RawChartsView() }
                        .zdraveCard()
                    syncList
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("Data")
            .refreshable { await sync.perform(includeBackfill: false); refreshCounts() }
            .task { refreshCounts() }
            .onChange(of: sync.lastFinishedAt) { refreshCounts() }
            .onChange(of: sync.phase) { refreshCounts() }
        }
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GOOGLE HEALTH").font(Theme.label).foregroundStyle(Theme.textTertiary)
            Text(session.accountEmail ?? "Connected").font(.headline)
            Button("Disconnect", role: .destructive) { Task { await session.signOut() } }
                .font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }

    private var syncStatus: some View {
        HStack(spacing: 12) {
            switch sync.phase {
            case .idle:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.recoveryHigh)
                Text(sync.lastFinishedAt.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Ready")
            case .syncingRecent:
                ProgressView()
                Text("Syncing the last 14 days...")
            case .backfilling:
                ProgressView()
                Text("Backfilling 90 days of history...")
            case let .failed(message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.recoveryMid)
                VStack(alignment: .leading, spacing: 6) {
                    Text(message).font(.caption)
                    if message.contains("reconnect") || message.contains("expired") {
                        Button("Sign in to Google") { Task { if await session.signIn() { sync.syncNow(force: true) } } }
                            .font(.caption.weight(.semibold))
                            .disabled(GoogleAuth.clientID == nil)
                    }
                }
            }
            Spacer()
            Button(sync.isRunning ? "Syncing…" : "Sync now") { sync.syncNow(force: true) }
                .buttonStyle(.bordered)
                .disabled(sync.isRunning)
        }
        .font(.subheadline)
        .zdraveCard()
    }

    private var countsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("STORED ON THIS IPHONE").font(Theme.label).foregroundStyle(Theme.textTertiary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(counts, id: \.0) { name, value in
                    GridRow {
                        Text(name).foregroundStyle(Theme.textSecondary)
                        Text(value.formatted()).font(Theme.numeral(17))
                    }
                }
            }
            if let report = sync.lastReport {
                Text("Last run: \(report.requests) API requests")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }

    private var syncList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PER DATA TYPE").font(Theme.label).foregroundStyle(Theme.textTertiary)
            if syncStates.isEmpty {
                Text("Nothing synced yet.").foregroundStyle(Theme.textSecondary)
            }
            ForEach(syncStates) { state in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(state.dataType).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(state.lastItemCount)").font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                    }
                    Text(detail(state)).font(.caption).foregroundStyle(Theme.textSecondary)
                    if let error = state.lastError {
                        Text(error).font(.caption).foregroundStyle(Theme.recoveryLow)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zdraveCard()
    }

    private func detail(_ state: SyncState) -> String {
        let last = state.lastSuccessAt.map { "synced \($0.formatted(.relative(presentation: .named)))" } ?? "never synced"
        let from = state.backfilledFrom.map { " · history from \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
        return last + from
    }

    private func refreshCounts() {
        func count<T: PersistentModel>(_ type: T.Type) -> Int { (try? context.fetchCount(FetchDescriptor<T>())) ?? 0 }
        counts = [
            ("Heart-rate minutes", count(MinuteHeartRate.self)),
            ("Step minutes", count(MinuteSteps.self)),
            ("HRV samples", count(HRVSample.self)),
            ("Sleep sessions", count(SleepSession.self)),
            ("Workouts", count(Workout.self)),
            ("Days with vitals", count(DailyVitals.self)),
        ]
    }
}
