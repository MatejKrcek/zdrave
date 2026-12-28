import Foundation
import SwiftData
import ZdraveCore
import ZdraveScoring

/// Pulls Google Health data into SwiftData. Incremental per data type: each fetch starts at
/// `SyncState.syncedThrough - 48 h` (Fitbit revises recent data), and upserts by timestamp + source.
///
/// First login: `sync(window: .recent)` loads the last 14 days so the UI is usable fast, then
/// `sync(window: .backfill)` walks back to 90 days (sleep: 365) in the background.
@ModelActor
actor SyncEngine {
    enum Window: Sendable {
        /// From the last sync point (or 14 days ago on first run) to now.
        case recent
        /// From 90 days ago up to where the recent window started.
        case backfill
    }

    struct Report: Sendable {
        var counts: [String: Int] = [:]
        var errors: [String: String] = [:]
        /// Types `SyncPlanner` found up to date, so they cost no request.
        var skipped: [String] = []
        /// API requests made by this run.
        var requests = 0
    }

    static let backfillDays = 90
    /// Sleep sessions are small (25 per page) and feed the Sleep tab's 1Y view, so they go back a full year.
    /// Everything else (minute heart rate above all) stays at 90 days.
    static func backfillDays(for type: String) -> Int { type == "sleep" ? 365 : backfillDays }
    static let firstRecentDays = 14
    static let overlap: TimeInterval = 48 * 3600

    private var client: GoogleHealthClient { .shared }

    // MARK: Entry point

    /// Human-readable name of an API data type, for progress UI.
    static func title(_ type: String) -> String {
        [
            "daily-resting-heart-rate": "Resting heart rate", "daily-heart-rate-variability": "HRV",
            "daily-oxygen-saturation": "Blood oxygen", "daily-respiratory-rate": "Breathing rate",
            "daily-sleep-temperature-derivations": "Skin temperature", "daily-heart-rate-zones": "Heart-rate zones",
            "respiratory-rate-sleep-summary": "Breathing during sleep", "heart-rate-variability": "Overnight HRV",
            "sleep": "Sleep", "exercise": "Workouts", "steps": "Steps", "heart-rate": "Heart rate (minute by minute)",
        ][type] ?? type
    }

    /// - Parameters:
    ///   - force: download every type ("Sync now"); otherwise `SyncPlanner` skips types that are up to date.
    ///   - alwaysFetch: types fetched even if they synced minutes ago (the morning check asks for sleep).
    func sync(window: Window, now: Date = .now, force: Bool = false, alwaysFetch: Set<String> = [],
              progress: (@Sendable (_ step: String, _ index: Int, _ total: Int) -> Void)? = nil) async -> Report {
        var report = Report()
        let requestsBefore = await client.requestCount
        // Last night and the overnight values first: they feed the morning scores and the sleep report, so a short
        // or interrupted sync still gets them. Minute heart rate (the biggest download) goes last.
        let order = [
            "sleep", "daily-resting-heart-rate", "daily-heart-rate-variability", "heart-rate-variability",
            "daily-sleep-temperature-derivations", "daily-oxygen-saturation", "daily-respiratory-rate",
            "respiratory-rate-sleep-summary", "daily-heart-rate-zones", "exercise", "steps", "heart-rate",
        ]
        var failed: [String] = []
        var anySucceeded = false
        loop: for (index, type) in order.enumerated() {
            progress?(Self.title(type), index, order.count)
            let state = syncState(type)
            if window == .recent, !SyncPlanner.shouldFetch(lastSuccess: state.lastSuccessAt, hasToday: hasToday(type, now: now),
                                                           now: now, force: force, bypassFloor: alwaysFetch.contains(type)) {
                report.skipped.append(type)
                continue
            }
            switch await run(type, state: state, window: window, now: now, report: &report) {
            case .ok: anySucceeded = true
            case .failed: failed.append(type)
            case .stop: break loop
            case .skipped: continue
            }
        }
        // One more try for types that failed while others worked (a hiccup, not an outage).
        if anySucceeded, !Task.isCancelled {
            for type in failed {
                if case .stop = await run(type, state: syncState(type), window: window, now: now, report: &report) { break }
            }
        }
        try? await linkWorkoutTails()
        try? recomputeDailySteps(since: now.addingTimeInterval(-Double(Self.backfillDays + 1) * 86400))
        try? modelContext.save()
        report.requests = await client.requestCount - requestsBefore
        return report
    }

    private enum Outcome { case ok, failed, stop, skipped }

    /// Downloads one type and saves it. A failed save counts as a failure, so the type's cursor doesn't move past
    /// data that never got stored. Network outages, cancellation and expired sign-in stop the whole run.
    private func run(_ type: String, state: SyncState, window: Window, now: Date, report: inout Report) async -> Outcome {
        guard let job = job(type), let range = range(for: state, type: type, window: window, now: now) else { return .skipped }
        state.lastAttemptAt = now
        do {
            let count = try await job(range.lowerBound, range.upperBound)
            state.lastItemCount = count
            state.lastSuccessAt = .now
            state.lastError = nil
            state.consecutiveFailures = 0
            switch window {
            case .recent:
                state.syncedThrough = now
                if state.backfilledFrom == nil { state.backfilledFrom = range.lowerBound }
            case .backfill:
                state.backfilledFrom = range.lowerBound
            }
            try modelContext.save()
            report.counts[type] = count
            report.errors[type] = nil
            return .ok
        } catch {
            modelContext.rollback()
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return .stop }
            let state = syncState(type)
            state.lastAttemptAt = now
            state.lastError = error.localizedDescription
            state.consecutiveFailures += 1
            try? modelContext.save()
            report.errors[type] = error.localizedDescription
            if case GoogleAuthError.reconnectRequired = error { return .stop }
            // No network (after the client's own retries): the other types would fail the same way.
            if error is URLError { return .stop }
            return .failed
        }
    }

    private func job(_ type: String) -> ((Date, Date) async throws -> Int)? {
        switch type {
        case "respiratory-rate-sleep-summary": { try await self.syncRespSummary(from: $0, to: $1) }
        case "heart-rate-variability": { try await self.syncHRV(from: $0, to: $1) }
        case "sleep": { try await self.syncSleep(from: $0, to: $1) }
        case "exercise": { try await self.syncExercise(from: $0, to: $1) }
        case "steps": { try await self.syncSteps(from: $0, to: $1) }
        case "heart-rate": { try await self.syncHeartRate(from: $0, to: $1) }
        case let t where t.hasPrefix("daily-"): { try await self.syncDailyType(t, from: $0, to: $1) }
        default: nil
        }
    }

    /// For once-a-day types: is today's value already stored? nil for the other types.
    private func hasToday(_ type: String, now: Date) -> Bool? {
        let field: ((DailyVitals) -> Bool)? = switch type {
        case "daily-resting-heart-rate": { $0.restingHR != nil }
        case "daily-heart-rate-variability": { $0.hrvAvgMs != nil }
        case "daily-oxygen-saturation": { $0.spo2Avg != nil }
        case "daily-respiratory-rate": { $0.respRate != nil }
        case "daily-sleep-temperature-derivations": { $0.nightlyTempC != nil }
        case "daily-heart-rate-zones": { $0.fitbitZones != nil }
        case "respiratory-rate-sleep-summary": { $0.respRateDeep != nil }
        default: nil
        }
        guard let field else { return nil }
        let today = CivilDayFormat.key(now, offset: TimeZone.current.secondsFromGMT(for: now))
        guard let vitals = try? modelContext.fetch(FetchDescriptor<DailyVitals>(predicate: #Predicate { $0.day == today })).first
        else { return false }
        return field(vitals)
    }

    private func range(for state: SyncState, type: String, window: Window, now: Date) -> Range<Date>? {
        let oldest = now.addingTimeInterval(-Double(Self.backfillDays(for: type)) * 86400)
        switch window {
        case .recent:
            let start = state.syncedThrough.map { $0.addingTimeInterval(-Self.overlap) }
                ?? now.addingTimeInterval(-Double(Self.firstRecentDays) * 86400)
            return max(start, oldest)..<now
        case .backfill:
            let end = state.backfilledFrom ?? now
            guard end > oldest.addingTimeInterval(3600) else { return nil }
            return oldest..<end
        }
    }

    private func syncState(_ type: String) -> SyncState {
        let descriptor = FetchDescriptor<SyncState>(predicate: #Predicate { $0.dataType == type })
        if let existing = try? modelContext.fetch(descriptor).first { return existing }
        let state = SyncState(dataType: type)
        modelContext.insert(state)
        return state
    }

    // MARK: Daily types -> DailyVitals

    private func syncDailyType(_ type: String, from: Date, to: Date) async throws -> Int {
        let field = type.replacingOccurrences(of: "-", with: "_")
        let since = GoogleHealthClient.civilDate(from.addingTimeInterval(-86400))
        let points = try await client.list(type, filter: "\(field).date >= \"\(since)\"", pageSize: 1000)
        var cache: [String: DailyVitals] = [:]
        for p in points {
            if let d = p.dailyRestingHeartRate {
                let v = vitals(d.date.key, &cache)
                v.restingHR = d.beatsPerMinute?.value
                v.restingHRMethod = d.dailyRestingHeartRateMetadata?.calculationMethod
            } else if let d = p.dailyHeartRateVariability {
                let v = vitals(d.date.key, &cache)
                v.hrvAvgMs = d.averageHeartRateVariabilityMilliseconds?.value
                v.hrvDeepMs = d.deepSleepRootMeanSquareOfSuccessiveDifferencesMilliseconds?.value
                v.nonRemHR = d.nonRemHeartRateBeatsPerMinute?.value
                v.hrvEntropy = d.entropy?.value
            } else if let d = p.dailyOxygenSaturation {
                let v = vitals(d.date.key, &cache)
                v.spo2Avg = d.averagePercentage?.value
                v.spo2Low = d.lowerBoundPercentage?.value
                v.spo2High = d.upperBoundPercentage?.value
            } else if let d = p.dailyRespiratoryRate {
                vitals(d.date.key, &cache).respRate = d.breathsPerMinute?.value
            } else if let d = p.dailySleepTemperatureDerivations {
                let v = vitals(d.date.key, &cache)
                v.nightlyTempC = d.nightlyTemperatureCelsius?.value
                v.fitbitTempBaselineC = d.baselineTemperatureCelsius?.value
            } else if let d = p.dailyHeartRateZones, let zones = d.heartRateZones {
                vitals(d.date.key, &cache).fitbitZones = try? JSONEncoder().encode(zones)
            }
        }
        cache.values.forEach { $0.updatedAt = .now }
        return points.count
    }

    private func vitals(_ day: String, _ cache: inout [String: DailyVitals]) -> DailyVitals {
        if let v = cache[day] { return v }
        let descriptor = FetchDescriptor<DailyVitals>(predicate: #Predicate { $0.day == day })
        let v = (try? modelContext.fetch(descriptor).first) ?? {
            let created = DailyVitals(day: day)
            modelContext.insert(created)
            return created
        }()
        cache[day] = v
        return v
    }

    // MARK: Respiratory summary (per-stage breathing during the main sleep)

    private func syncRespSummary(from: Date, to: Date) async throws -> Int {
        let points = try await client.list(
            "respiratory-rate-sleep-summary",
            filter: "respiratory_rate_sleep_summary.sample_time.physical_time >= \"\(GoogleHealthClient.iso(from))\"",
            pageSize: 1000
        )
        var cache: [String: DailyVitals] = [:]
        for p in points {
            guard let s = p.respiratoryRateSleepSummary else { continue }
            let day = CivilDayFormat.key(s.sampleTime.physicalTime, offset: s.sampleTime.offsetSeconds)
            let v = vitals(day, &cache)
            v.respRateDeep = s.deepSleepStats?.breathsPerMinute?.value
            if v.respRate == nil { v.respRate = s.fullSleepStats?.breathsPerMinute?.value }
        }
        return points.count
    }

    // MARK: HRV (5-min RMSSD during sleep)

    private func syncHRV(from: Date, to: Date) async throws -> Int {
        let points = try await client.list(
            "heart-rate-variability",
            filter: "heart_rate_variability.sample_time.physical_time >= \"\(GoogleHealthClient.iso(from))\" AND heart_rate_variability.sample_time.physical_time < \"\(GoogleHealthClient.iso(to))\"",
            pageSize: 10000
        )
        var n = 0
        for p in points {
            guard let h = p.heartRateVariability, let rmssd = h.rootMeanSquareOfSuccessiveDifferencesMilliseconds?.value else { continue }
            modelContext.insert(HRVSample(time: h.sampleTime.physicalTime, utcOffset: h.sampleTime.offsetSeconds,
                                          rmssdMs: rmssd, lf: h.metadata?.lowFrequencyPower?.value, hf: h.metadata?.highFrequencyPower?.value))
            n += 1
        }
        return n
    }

    // MARK: Sleep (via :reconcile, Fitbit only)

    private func syncSleep(from: Date, to: Date) async throws -> Int {
        let points = try await client.list(
            "sleep",
            filter: "sleep.interval.end_time >= \"\(GoogleHealthClient.iso(from))\"",
            pageSize: 25, family: GoogleHealthClient.wearablesFamily, reconcile: true
        )
        var touchedDays = Set<String>()
        for p in points {
            guard let s = p.sleep else { continue }
            let startOffset = Int(s.interval.startUtcOffset?.seconds ?? 0)
            let endOffset = Int(s.interval.endUtcOffset?.seconds ?? 0)
            let uid = p.id ?? "sleep|\(Int(s.interval.startTime.timeIntervalSince1970))"

            // Replace any previous version (cascade-deletes its stages).
            let existing = FetchDescriptor<SleepSession>(predicate: #Predicate { $0.uid == uid })
            for old in (try? modelContext.fetch(existing)) ?? [] { modelContext.delete(old) }

            let summary = s.summary
            func stageMinutes(_ type: String) -> Int? {
                summary?.stagesSummary?.first { $0.type == type }?.minutes?.value
            }
            let awakeSegments = summary?.stagesSummary?.first { $0.type == "AWAKE" }?.count?.value ?? 0
            let wakeDay = CivilDayFormat.key(s.interval.endTime, offset: endOffset)
            let session = SleepSession(
                uid: uid, start: s.interval.startTime, end: s.interval.endTime,
                startUtcOffset: startOffset, endUtcOffset: endOffset, wakeDay: wakeDay,
                isMain: s.metadata?.mainSleep ?? false,
                stagesType: s.type ?? "STAGES",
                minutesAsleep: summary?.minutesAsleep?.value ?? 0,
                minutesInBed: summary?.minutesInSleepPeriod?.value
                    ?? Int(s.interval.endTime.timeIntervalSince(s.interval.startTime) / 60),
                minutesAwake: summary?.minutesAwake?.value ?? 0,
                minutesToFallAsleep: summary?.minutesToFallAsleep?.value ?? 0,
                deepMinutes: stageMinutes("DEEP"), remMinutes: stageMinutes("REM"), lightMinutes: stageMinutes("LIGHT"),
                awakenings: awakeSegments + (s.shortAwakenings?.count ?? 0),
                source: .googleHealth
            )
            modelContext.insert(session)
            for stage in s.stages ?? [] {
                let st = SleepStage(start: stage.startTime, end: stage.endTime, kind: stage.type.lowercased())
                modelContext.insert(st)
                st.session = session
            }
            touchedDays.insert(wakeDay)
        }
        try modelContext.save()
        try ensureOneMainSleep(days: touchedDays)
        return points.count
    }

    /// Exactly one main sleep per wake day: the API's `mainSleep` flag when present, otherwise the longest
    /// in-bed session (the widget rule). Everything else that day is a nap.
    private func ensureOneMainSleep(days: Set<String>) throws {
        for day in days {
            let google = DataSourceKind.googleHealth.rawValue
            let sessions = try modelContext.fetch(FetchDescriptor<SleepSession>(predicate: #Predicate { $0.wakeDay == day && $0.source == google }))
            guard !sessions.isEmpty else { continue }
            let flagged = sessions.filter(\.isMain)
            let main = flagged.max { $0.minutesInBed < $1.minutesInBed }
                ?? sessions.max { $0.minutesInBed < $1.minutesInBed }!
            for s in sessions { s.isMain = (s === main) }
        }
    }

    // MARK: Exercise

    private func syncExercise(from: Date, to: Date) async throws -> Int {
        let since = GoogleHealthClient.civilDate(from.addingTimeInterval(-86400))
        let points = try await client.list(
            "exercise", filter: "exercise.interval.civil_start_time >= \"\(since)\"", pageSize: 25
        )
        for p in points {
            guard let e = p.exercise else { continue }
            let uid = p.id ?? "exercise|\(Int(e.interval.startTime.timeIntervalSince1970))"
            let existing = try? modelContext.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == uid })).first
            let w = existing ?? Workout(
                uid: uid, start: e.interval.startTime, end: e.interval.endTime,
                utcOffset: Int(e.interval.startUtcOffset?.seconds ?? 0),
                exerciseType: e.exerciseType ?? "UNKNOWN", name: e.displayName ?? (e.exerciseType ?? "Workout"),
                activeSeconds: Int(e.activeDuration?.seconds ?? e.interval.endTime.timeIntervalSince(e.interval.startTime)),
                source: .googleHealth
            )
            if existing == nil { modelContext.insert(w) }
            w.start = e.interval.startTime
            w.end = e.interval.endTime
            let m = e.metricsSummary
            w.avgHR = m?.averageHeartRateBeatsPerMinute?.value
            w.kcal = m?.caloriesKcal?.value
            w.steps = m?.steps?.value
            w.distanceMeters = m?.distanceMillimeters?.value.map { $0 / 1000 }
            w.zoneLightSec = Int(m?.heartRateZoneDurations?.lightTime?.seconds ?? 0)
            w.zoneModerateSec = Int(m?.heartRateZoneDurations?.moderateTime?.seconds ?? 0)
            w.zoneVigorousSec = Int(m?.heartRateZoneDurations?.vigorousTime?.seconds ?? 0)
            w.zonePeakSec = Int(m?.heartRateZoneDurations?.peakTime?.seconds ?? 0)
        }
        return points.count
    }

    /// Raw 2 s HR around the end of hard workouts, for Heart Rate Recovery. Only workouts that touched
    /// Fitbit's vigorous/peak zones are candidates; the engine still applies our own zone-4 rule.
    private func linkWorkoutTails() async throws {
        let candidates = try modelContext.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.hrTail == nil && ($0.zoneVigorousSec > 0 || $0.zonePeakSec > 0) }
        ))
        for w in candidates where w.end < Date().addingTimeInterval(-600) {
            let from = w.end.addingTimeInterval(-300), to = w.end.addingTimeInterval(180)
            let points = try await client.list(
                "heart-rate",
                filter: "heart_rate.sample_time.physical_time >= \"\(GoogleHealthClient.iso(from))\" AND heart_rate.sample_time.physical_time < \"\(GoogleHealthClient.iso(to))\"",
                pageSize: 1000
            )
            var packed = Data()
            for p in points.reversed() {
                guard let hr = p.heartRate else { continue }
                var offset = Int32(hr.sampleTime.physicalTime.timeIntervalSince(w.end))
                let bpm = UInt8(clamping: hr.beatsPerMinute.value)
                withUnsafeBytes(of: &offset) { packed.append(contentsOf: $0) }
                packed.append(bpm)
            }
            w.hrTail = packed
        }
    }

    // MARK: Steps (1-minute intervals, Fitbit only)

    private func syncSteps(from: Date, to: Date) async throws -> Int {
        let points = try await client.list(
            "steps",
            filter: "steps.interval.start_time >= \"\(GoogleHealthClient.iso(from))\" AND steps.interval.start_time < \"\(GoogleHealthClient.iso(to))\"",
            pageSize: 10000, family: GoogleHealthClient.wearablesFamily
        )
        var n = 0
        for p in points {
            guard let s = p.steps, p.dataSource?.platform ?? "FITBIT" == "FITBIT" else { continue }
            modelContext.insert(MinuteSteps(minute: s.interval.startTime, count: s.count.value,
                                            utcOffset: Int(s.interval.startUtcOffset?.seconds ?? 0), source: .googleHealth))
            n += 1
            if n % 5000 == 0 { try modelContext.save() }
        }
        return n
    }

    private func recomputeDailySteps(since: Date) throws {
        let google = DataSourceKind.googleHealth.rawValue
        let rows = try modelContext.fetch(FetchDescriptor<MinuteSteps>(
            predicate: #Predicate { $0.minute >= since && $0.source == google }
        ))
        var totals: [String: Int] = [:]
        for r in rows { totals[CivilDayFormat.key(r.minute, offset: r.utcOffset), default: 0] += r.count }
        var cache: [String: DailyVitals] = [:]
        for (day, total) in totals { vitals(day, &cache).steps = total }
    }

    // MARK: Heart rate (per-minute rollups, 14-day chunks)

    private func syncHeartRate(from: Date, to: Date) async throws -> Int {
        var n = 0
        var chunkEnd = to
        while chunkEnd > from {
            let chunkStart = max(from, chunkEnd.addingTimeInterval(-14 * 86400))
            let minutes = try await client.heartRateMinutes(from: chunkStart, to: chunkEnd)
            for m in minutes {
                guard let hr = m.heartRate, let avg = hr.beatsPerMinuteAvg?.value else { continue }
                modelContext.insert(MinuteHeartRate(
                    minute: m.startTime, avg: avg,
                    min: Int(hr.beatsPerMinuteMin?.value ?? avg), max: Int(hr.beatsPerMinuteMax?.value ?? avg),
                    source: .googleHealth
                ))
                n += 1
                if n % 5000 == 0 { try modelContext.save() }
            }
            try modelContext.save()
            chunkEnd = chunkStart
        }
        return n
    }
}
