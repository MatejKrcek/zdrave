import Foundation
import HealthKit
import os
import SwiftData
import ZdraveCore

/// Apple Health, read-only, secondary source.
///
/// Everything Apple Health has is imported and stored with `source = healthkit`:
/// per-minute heart rate and steps, daily resting HR / SpO2 / respiratory rate / active energy, sleep (with stages)
/// and workouts. That includes samples the Google Health / Fitbit app copied INTO Apple Health - they're the
/// fallback when the Google API is unavailable (e.g. an expired token) or hasn't synced yet.
///
/// "API wins" is resolved at compute time (`ScoreComputer.prepare`), so the order of syncs never matters:
/// - minutes / days that have Google data ignore Apple Health;
/// - a night or workout that Google has suppresses the Apple Health copy;
/// - daily vitals: the Google sync overwrites any value Apple Health filled in.
/// HRV and skin temperature never come from Apple Health (Google Health doesn't write them; Apple Watch HRV is
/// SDNN, not comparable with Fitbit's RMSSD).
final class HealthKitReader: Sendable {
    static let shared = HealthKitReader()
    static let stateKey = "healthkit"

    private let store = HKHealthStore()

    private var readTypes: Set<HKObjectType> {
        [
            HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate),
            HKQuantityType(.restingHeartRate), HKQuantityType(.oxygenSaturation), HKQuantityType(.respiratoryRate),
            HKCategoryType(.sleepAnalysis), HKObjectType.workoutType(),
        ]
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAuthorization() async throws {
        guard isAvailable else { return }
        try await store.requestAuthorization(toShare: [], read: readTypes)
        // On a fresh install the wake observers had to wait for this sheet (see `startWakeObservers`).
        startObserversIfReady()
    }

    // MARK: Background wakes

    /// Lets HealthKit wake the app in the background when Apple Health gets new sleep or new steps. The first steps
    /// the iPhone records in the morning are the closest thing iOS has to a "the user is awake" event; iOS wakes the
    /// app for steps at most once an hour. Must run on every launch, including background launches.
    /// `onUpdate` runs to the end before HealthKit is told the update was handled.
    func startWakeObservers(onUpdate: @escaping @Sendable () async -> Void) {
        guard isAvailable else { return }
        wake.withLock { $0.onUpdate = onUpdate }
        // Before the Health permission sheet has been answered (fresh install), observer queries fail with
        // "authorization not determined" and never retry; `requestAuthorization` starts them after the sheet.
        Task {
            guard (try? await store.statusForAuthorizationRequest(toShare: [], read: readTypes)) == .unnecessary else { return }
            startObserversIfReady()
        }
    }

    /// The handler for background wakes, kept until the observers can start. They start once per process.
    private let wake = OSAllocatedUnfairLock(initialState: WakeState())
    private struct WakeState: Sendable {
        var onUpdate: (@Sendable () async -> Void)?
        var started = false
    }

    private func startObserversIfReady() {
        let handler: (@Sendable () async -> Void)? = wake.withLock { state in
            guard !state.started, let onUpdate = state.onUpdate else { return nil }
            state.started = true
            return onUpdate
        }
        guard let onUpdate = handler else { return }
        let types: [(HKSampleType, HKUpdateFrequency)] = [
            (HKCategoryType(.sleepAnalysis), .immediate),
            (HKQuantityType(.stepCount), .hourly),
        ]
        for (type, frequency) in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                // HealthKit stops waking the app if the completion handler is not called on every path, so it is
                // also called after 25 s even if the sync is still running (it keeps going on background time).
                let done = CompletionHandler(completion)
                guard error == nil else { done.call(); return }
                Task {
                    await onUpdate()
                    done.call()
                }
                Task {
                    try? await Task.sleep(for: .seconds(25))
                    done.call()
                }
            }
            store.execute(query)
            store.enableBackgroundDelivery(for: type, frequency: frequency) { _, _ in }
        }
    }

    /// The morning report is off (or Apple Health is not used): stop background wakes.
    func stopWakeObservers() {
        guard isAvailable else { return }
        wake.withLock { $0.onUpdate = nil }
        store.disableAllBackgroundDelivery { _, _ in }
    }

    /// HealthKit's completion handler, callable from several tasks but run only once.
    /// `@unchecked`: the closure is only touched under the lock.
    private final class CompletionHandler: @unchecked Sendable {
        private let state: OSAllocatedUnfairLock<(() -> Void)?>
        init(_ call: @escaping () -> Void) { state = OSAllocatedUnfairLock(uncheckedState: call) }
        func call() {
            let handler = state.withLockUnchecked { current -> (() -> Void)? in
                defer { current = nil }
                return current
            }
            handler?()
        }
    }

    static func isMirror(_ sample: HKSample) -> Bool {
        let bundle = sample.sourceRevision.source.bundleIdentifier.lowercased()
        let name = sample.sourceRevision.source.name.lowercased()
        let device = sample.device?.name?.lowercased() ?? ""
        return bundle.contains("fitbit") || bundle.contains("google") || name.contains("fitbit")
            || name.contains("google") || device.contains("fitbit")
    }

    // MARK: Import

    struct Batch: Sendable {
        var hrMinutes: [(Date, Double, Double, Double)] = []      // start, avg, min, max
        var stepMinutes: [(Date, Int)] = []
        var daily: [String: DailyValues] = [:]
        var workouts: [WorkoutValue] = []
        var sleep: [SleepValue] = []
    }

    struct DailyValues: Sendable {
        var restingHR: Double?
        var spo2: Double?
        var respRate: Double?
        var activeEnergy: Double?
        var steps: Double?
    }

    struct WorkoutValue: Sendable {
        let uuid: String, start: Date, end: Date, type: String, kcal: Double?, distance: Double?, mirror: Bool
    }

    struct SleepValue: Sendable {
        let uuid: String, start: Date, end: Date, stage: String
    }

    /// Imports Apple Health data since the last import (first run: 90 days), then records progress in SyncState.
    func importAll(into container: ModelContainer, days: Int = 90) async {
        guard isAvailable, UserSettings.load().useHealthKit else { return }
        try? await requestAuthorization()
        let importer = HealthKitImporter(modelContainer: container)
        let since = await importer.importStart(defaultDays: days)
        var batch = Batch()
        let offset = TimeZone.current.secondsFromGMT()
        do {
            batch.hrMinutes = try await minuteStats(.heartRate, since: since)
            batch.stepMinutes = try await minuteSums(.stepCount, unit: .count(), since: since).map { ($0.0, Int($0.1.rounded())) }
            for (type, key) in [(HKQuantityTypeIdentifier.restingHeartRate, "rhr"), (.oxygenSaturation, "spo2"),
                                (.respiratoryRate, "resp")] {
                for (day, value) in try await dailyAverages(type, since: since, offset: offset) {
                    var v = batch.daily[day] ?? DailyValues()
                    switch key {
                    case "rhr": v.restingHR = value
                    case "spo2": v.spo2 = value * 100      // HealthKit stores 0...1
                    default: v.respRate = value
                    }
                    batch.daily[day] = v
                }
            }
            for (day, kcal) in try await dailySums(.activeEnergyBurned, unit: .kilocalorie(), since: since, offset: offset) {
                var v = batch.daily[day] ?? DailyValues(); v.activeEnergy = kcal; batch.daily[day] = v
            }
            for (day, steps) in try await dailySums(.stepCount, unit: .count(), since: since, offset: offset) {
                var v = batch.daily[day] ?? DailyValues(); v.steps = steps; batch.daily[day] = v
            }
            batch.workouts = try await fetchWorkouts(since: since)
            batch.sleep = try await fetchSleep(since: since)
            await importer.apply(batch, until: .now)
        } catch {
            await importer.recordError(error.localizedDescription)
        }
    }

    // MARK: Queries

    private func minuteStats(_ id: HKQuantityTypeIdentifier, since: Date) async throws -> [(Date, Double, Double, Double)] {
        let unit = HKUnit.count().unitDivided(by: .minute())
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: since, end: nil)),
            options: [.discreteAverage, .discreteMin, .discreteMax], anchorDate: since, intervalComponents: DateComponents(minute: 1)
        )
        var out: [(Date, Double, Double, Double)] = []
        try await query.result(for: store).enumerateStatistics(from: since, to: .now) { s, _ in
            guard let avg = s.averageQuantity()?.doubleValue(for: unit) else { return }
            out.append((s.startDate, avg, s.minimumQuantity()?.doubleValue(for: unit) ?? avg, s.maximumQuantity()?.doubleValue(for: unit) ?? avg))
        }
        return out
    }

    private func minuteSums(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date) async throws -> [(Date, Double)] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: since, end: nil)),
            options: .cumulativeSum, anchorDate: since, intervalComponents: DateComponents(minute: 1)
        )
        var out: [(Date, Double)] = []
        try await query.result(for: store).enumerateStatistics(from: since, to: .now) { s, _ in
            if let v = s.sumQuantity()?.doubleValue(for: unit), v > 0 { out.append((s.startDate, v)) }
        }
        return out
    }

    private func dailyAverages(_ id: HKQuantityTypeIdentifier, since: Date, offset: Int) async throws -> [String: Double] {
        let type = HKQuantityType(id)
        let unit: HKUnit = switch id {
        case .oxygenSaturation: .percent()
        default: .count().unitDivided(by: .minute())
        }
        let anchor = Calendar.current.startOfDay(for: since)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: anchor, end: nil)),
            options: .discreteAverage, anchorDate: anchor, intervalComponents: DateComponents(day: 1)
        )
        var out: [String: Double] = [:]
        try await query.result(for: store).enumerateStatistics(from: anchor, to: .now) { s, _ in
            if let v = s.averageQuantity()?.doubleValue(for: unit) { out[CivilDayFormat.key(s.startDate, offset: offset)] = v }
        }
        return out
    }

    private func dailySums(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, offset: Int) async throws -> [String: Double] {
        let anchor = Calendar.current.startOfDay(for: since)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: anchor, end: nil)),
            options: .cumulativeSum, anchorDate: anchor, intervalComponents: DateComponents(day: 1)
        )
        var out: [String: Double] = [:]
        try await query.result(for: store).enumerateStatistics(from: anchor, to: .now) { s, _ in
            if let v = s.sumQuantity()?.doubleValue(for: unit) { out[CivilDayFormat.key(s.startDate, offset: offset)] = v }
        }
        return out
    }

    private func fetchWorkouts(since: Date) async throws -> [WorkoutValue] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: since, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store).map {
            WorkoutValue(uuid: $0.uuid.uuidString, start: $0.startDate, end: $0.endDate, type: $0.workoutActivityType.name,
                         kcal: $0.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                         distance: $0.totalDistance?.doubleValue(for: .meter()), mirror: Self.isMirror($0))
        }
    }

    private func fetchSleep(since: Date) async throws -> [SleepValue] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis),
                                         predicate: HKQuery.predicateForSamples(withStart: since.addingTimeInterval(-86400), end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store).compactMap { sample in
            let stage: String
            switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
            case .asleepDeep: stage = "deep"
            case .asleepREM: stage = "rem"
            case .asleepCore: stage = "light"
            case .asleepUnspecified: stage = "asleep"
            case .awake: stage = "awake"
            default: return nil // inBed is a container, not a stage
            }
            return SleepValue(uuid: sample.uuid.uuidString, start: sample.startDate, end: sample.endDate, stage: stage)
        }
    }
}

/// Writes Apple Health data on a background ModelActor. Precedence vs. Google is resolved later, at compute time.
@ModelActor
actor HealthKitImporter {
    private func state() -> SyncState {
        let key = HealthKitReader.stateKey
        if let s = try? modelContext.fetch(FetchDescriptor<SyncState>(predicate: #Predicate { $0.dataType == key })).first { return s }
        let s = SyncState(dataType: key)
        modelContext.insert(s)
        return s
    }

    /// Since the last import minus 48 h (late writes), or `defaultDays` back on the first run.
    func importStart(defaultDays: Int) -> Date {
        state().syncedThrough.map { $0.addingTimeInterval(-48 * 3600) } ?? Date().addingTimeInterval(-Double(defaultDays) * 86400)
    }

    func recordError(_ message: String) {
        let s = state()
        s.lastAttemptAt = .now
        s.lastError = message
        s.consecutiveFailures += 1
        try? modelContext.save()
    }

    func apply(_ batch: HealthKitReader.Batch, until: Date) {
        let offset = TimeZone.current.secondsFromGMT()
        var n = 0

        // Per-minute heart rate and steps (upsert by source + minute).
        for (minute, avg, lo, hi) in batch.hrMinutes {
            modelContext.insert(MinuteHeartRate(minute: minute, avg: avg, min: Int(lo.rounded()), max: Int(hi.rounded()), source: .healthKit))
            n += 1
            if n % 5000 == 0 { try? modelContext.save() }
        }
        for (minute, count) in batch.stepMinutes {
            modelContext.insert(MinuteSteps(minute: minute, count: count, utcOffset: offset, source: .healthKit))
            n += 1
            if n % 5000 == 0 { try? modelContext.save() }
        }
        try? modelContext.save()

        // Daily values only fill fields that are still empty - the Google sync overwrites them when it has data.
        for (day, v) in batch.daily {
            let existing = try? modelContext.fetch(FetchDescriptor<DailyVitals>(predicate: #Predicate { $0.day == day })).first
            let row = existing ?? DailyVitals(day: day)
            if existing == nil { modelContext.insert(row) }
            if row.restingHR == nil, let r = v.restingHR { row.restingHR = Int(r.rounded()); row.restingHRMethod = "HEALTHKIT" }
            if row.spo2Avg == nil, let s = v.spo2 { row.spo2Avg = s }
            if row.respRate == nil, let r = v.respRate { row.respRate = r }
            if row.steps == nil, let s = v.steps { row.steps = Int(s.rounded()) }
            if let e = v.activeEnergy { row.activeEnergyKcal = e }
        }

        // Workouts (Fitbit copies included - suppressed at compute time when Google has the same session).
        for w in batch.workouts {
            let uid = "healthkit|\(w.uuid)"
            if (try? modelContext.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == uid })).first) != nil { continue }
            let workout = Workout(uid: uid, start: w.start, end: w.end, utcOffset: offset, exerciseType: w.type,
                                  name: w.type.capitalized, activeSeconds: Int(w.end.timeIntervalSince(w.start)), source: .healthKit)
            workout.kcal = w.kcal
            workout.distanceMeters = w.distance
            modelContext.insert(workout)
        }

        // Sleep: group stage samples into nights (a gap > 2 h starts a new one); the longest night per wake day is main.
        var nights: [[HealthKitReader.SleepValue]] = []
        for s in batch.sleep.sorted(by: { $0.start < $1.start }) {
            if let last = nights.last?.last, s.start.timeIntervalSince(last.end) < 7200 {
                nights[nights.count - 1].append(s)
            } else {
                nights.append([s])
            }
        }
        var touchedDays = Set<String>()
        for night in nights {
            guard let first = night.first, let end = night.map(\.end).max() else { continue }
            let uid = "healthkit|\(first.uuid)"
            for old in (try? modelContext.fetch(FetchDescriptor<SleepSession>(predicate: #Predicate { $0.uid == uid }))) ?? [] {
                modelContext.delete(old)
            }
            func minutes(_ kinds: Set<String>) -> Int {
                // Merge overlapping samples of the same kinds so time is counted once (several sources can overlap).
                let spans = night.filter { kinds.contains($0.stage) }.map { ($0.start, $0.end) }.sorted { $0.0 < $1.0 }
                var total = 0.0, curStart: Date?, curEnd: Date?
                for (s, e) in spans {
                    if let ce = curEnd, s <= ce { curEnd = max(ce, e) } else {
                        if let cs = curStart, let ce = curEnd { total += ce.timeIntervalSince(cs) }
                        curStart = s; curEnd = e
                    }
                }
                if let cs = curStart, let ce = curEnd { total += ce.timeIntervalSince(cs) }
                return Int(total / 60)
            }
            let wakeDay = CivilDayFormat.key(end, offset: offset)
            let asleep = minutes(["deep", "rem", "light", "asleep"])
            guard asleep > 0 else { continue }
            let hasStages = night.contains { ["deep", "rem", "light"].contains($0.stage) }
            let session = SleepSession(
                uid: uid, start: first.start, end: end, startUtcOffset: offset, endUtcOffset: offset, wakeDay: wakeDay,
                isMain: false, stagesType: hasStages ? "STAGES" : "CLASSIC",
                minutesAsleep: asleep, minutesInBed: Int(end.timeIntervalSince(first.start) / 60),
                minutesAwake: minutes(["awake"]), minutesToFallAsleep: 0,
                deepMinutes: hasStages ? minutes(["deep"]) : nil, remMinutes: hasStages ? minutes(["rem"]) : nil,
                lightMinutes: hasStages ? minutes(["light"]) : nil,
                awakenings: night.filter { $0.stage == "awake" }.count, source: .healthKit
            )
            modelContext.insert(session)
            for s in night {
                let stage = SleepStage(start: s.start, end: s.end, kind: s.stage)
                modelContext.insert(stage)
                stage.session = session
            }
            touchedDays.insert(wakeDay)
        }
        try? modelContext.save()
        // Main sleep per wake day among Apple Health sessions (Google's own flag handles Google sessions).
        let hk = DataSourceKind.healthKit.rawValue
        for day in touchedDays {
            let sessions = (try? modelContext.fetch(FetchDescriptor<SleepSession>(predicate: #Predicate { $0.wakeDay == day && $0.source == hk }))) ?? []
            let main = sessions.max { $0.minutesInBed < $1.minutesInBed }
            for s in sessions { s.isMain = (s === main) }
        }

        let s = state()
        s.syncedThrough = until
        s.lastSuccessAt = .now
        s.lastAttemptAt = .now
        s.lastError = nil
        s.consecutiveFailures = 0
        s.lastItemCount = batch.hrMinutes.count + batch.stepMinutes.count + batch.workouts.count + nights.count
        try? modelContext.save()
    }
}

private extension HKWorkoutActivityType {
    var name: String {
        switch self {
        case .running: "running"
        case .walking: "walking"
        case .cycling: "cycling"
        case .swimming: "swimming"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "strength"
        case .highIntensityIntervalTraining: "hiit"
        case .yoga: "yoga"
        case .hiking: "hiking"
        case .rowing: "rowing"
        default: "workout"
        }
    }
}
