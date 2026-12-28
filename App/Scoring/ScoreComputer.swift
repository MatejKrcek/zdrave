import Foundation
import SwiftData
import ZdraveCore
import ZdraveScoring

/// Turns stored SwiftData records into engine inputs, runs every pure engine for each day in the window and saves
/// `DailyScores` + `Baseline` rows. Runs after every sync and when settings change. Everything is recomputed
/// (90 days takes a second or two), so changing the HR-zone method recalculates all history.
///
/// Order matters: Recovery → Strain (needs Recovery for its target) → Sleep Need → Sleep score
/// → Virtual Age → Stress → Energy Bank (needs Stress, Recovery, yesterday's Energy).
@ModelActor
actor ScoreComputer {
    /// 3: Sleep Need rebuilt (2026-11-15). 4: sleep debt is per night (2026-12-28). Every sync recomputes all stored days.
    static let engineVersion = 4
    /// Sleep scores, need and debt are computed this far back (matches the sleep backfill).
    static let sleepDays = 365
    /// Same rule as the widget: Fitbit logs generic strength work as WORKOUT / "Workout".
    static func isStrength(_ text: String) -> Bool {
        let t = text.lowercased()
        return ["weight", "strength", "crossfit", "pilates", "yoga", "functional", "workout"].contains { t.contains($0) }
    }

    struct Prepared {
        var vitals: [CivilDay: NightVitals] = [:]
        var nights: [CivilDay: SleepNight] = [:]
        var zones: [CivilDay: ZoneMinutes] = [:]
        var tempDelta: [CivilDay: Double] = [:]
        var sleepHR: [CivilDay: Double] = [:]
        var daytimeHR: [CivilDay: Double] = [:]
        var awakenings: [CivilDay: Int] = [:]
        var sleepMidpoint: [CivilDay: Double] = [:]
        var strengthMinutes: [CivilDay: Double] = [:]
        var steps: [CivilDay: Double] = [:]
        var fitbitZones: [CivilDay: [ZoneBound]] = [:]
        var sessions: [SleepSession] = []
        var mains: [CivilDay: SleepSession] = [:]
        var hr: [MinuteHeartRate] = []
        var hrByMinute: [Int: MinuteHeartRate] = [:]
        var stepsByMinute: [Int: Int] = [:]
        var hrv: [(Date, Double)] = []
        var workouts: [Workout] = []
        var resolver: OffsetResolver?
    }

    func recompute(days: Int = 90, now: Date = .now) throws {
        let config = ScoringConfig.bundled
        let settings = UserSettings.load()
        let p = try prepare()
        let today = CivilDay(now, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: now))
        let age = settings.birthDate.flatMap(CivilDay.init).map { Double($0.days(to: today)) / 365.2425 }
        let maxHR = settings.maxHR.map(Double.init) ?? HRZones.estimatedMaxHR(age: age ?? 30)
        let encoder = JSONEncoder()
        let dayList = stride(from: days, through: 0, by: -1).map { today.adding(days: -$0) }

        var existing: [String: DailyScores] = [:]
        for s in try modelContext.fetch(FetchDescriptor<DailyScores>()) { existing[s.day] = s }
        func row(_ day: CivilDay) -> DailyScores {
            if let r = existing[day.description] { return r }
            let created = DailyScores(day: day.description, engineVersion: Self.engineVersion)
            modelContext.insert(created)
            existing[day.description] = created
            return created
        }

        // A) Recovery
        var recoveries: [CivilDay: Double] = [:]
        for day in dayList {
            let r = RecoveryEngine.score(day: day, history: p.vitals, config: config)
            recoveries[day] = r.value
            let out = row(day)
            out.engineVersion = Self.engineVersion
            out.computedAt = .now
            out.recovery = r.value
            out.recoveryState = r.state.rawValue
            out.recoveryBreakdown = try? encoder.encode(r)
        }

        // B) Strain + HR zones + heart-rate recovery
        var strains: [CivilDay: Double] = [:]
        var zonesByDay: [CivilDay: HRZones] = [:]
        for day in dayList {
            let (start, end) = window(day, p)
            let rhrBase = BaselineEngine.baseline(series: p.vitals.compactMapValues(\.restingHR), asOf: day, spanDays: 30,
                                                  sdWindowDays: 60, sdFloor: 0, minSamples: 4)?.mean
            let zones = HRZones.make(
                method: ZoneMethod(rawValue: settings.zoneMethod.rawValue) ?? .heartRateReserve, maxHR: maxHR,
                restingHR: rhrBase ?? p.vitals[day]?.restingHR, lactateThresholdHR: settings.lactateThresholdHR.map(Double.init),
                customLowerBounds: settings.customZoneLowerBounds?.map(Double.init) ?? Self.fitbitPrefill(p.fitbitZones[day])
            )
            zonesByDay[day] = zones
            let minutes = p.hr.slice(from: start, to: end).map { MinuteHR(time: $0.minute, avg: $0.avg, max: Double($0.max)) }
            let workouts = p.workouts.filter { $0.start < end && $0.end > start }
                .map { WorkoutWindow(id: $0.uid, name: $0.name, start: $0.start, end: $0.end) }
            let baseline = BaselineEngine.baseline(series: strains, asOf: day, spanDays: 30, sdWindowDays: 60, sdFloor: 0, minSamples: 4)?.mean
            let recent = (1...3).compactMap { recoveries[day.adding(days: -$0)] }
            let result = StrainEngine.compute(minutes: minutes, workouts: workouts, zones: zones, strainBaseline: baseline,
                                              recoveryToday: recoveries[day], recentRecovery: recent, config: config)
            if result.breakdown.state == .ok { strains[day] = result.strain }

            var hrr: [HRRResult] = []
            for w in p.workouts where w.start >= start && w.start < end {
                guard let tail = w.hrTail else { continue }
                let maxZone = result.workouts.first { $0.id == w.uid }?.maxZone ?? 0
                if let h = HeartRateRecoveryEngine.compute(workout: .init(id: w.uid, name: w.name, start: w.start, end: w.end),
                                                           tail: Self.unpack(tail), maxZoneReached: maxZone) { hrr.append(h) }
            }

            let out = row(day)
            out.strain = result.breakdown.state == .ok ? result.strain : nil
            out.strainActive = result.activeStrain
            out.strainPassive = result.passiveStrain
            out.targetStrainLow = result.targetLow
            out.targetStrainHigh = result.targetHigh
            out.strainBreakdown = try? encoder.encode(result)
            out.heartRateRecovery = hrr.isEmpty ? nil : try? encoder.encode(hrr)
        }

        // C) Sleep need, sleep score, virtual age. Sleep only needs sleep sessions, so it covers a full year
        //    (the Sleep tab's 1Y view); Virtual Age stays on the shorter window.
        // From the first stored night (max one year back), so no rows are made for days before any data.
        let firstNight = p.nights.keys.min().map { max($0.days(to: today), 0) } ?? 0
        let sleepBack = max(days, min(firstNight, Self.sleepDays))
        let sleepDayList = stride(from: sleepBack, through: 0, by: -1).map { today.adding(days: -$0) }
        let shortWindow = Set(dayList)
        for day in sleepDayList {
            let input = SleepNeedInputs(
                today: day, nights: p.nights, skinTempDelta: p.tempDelta, ageYears: age,
                sleepGoalHours: settings.sleepGoalMinutes.map { Double($0) / 60 },
                wakeTimeMinutes: settings.wakeTimeMinutes,
                catchUpMaxHours: settings.sleepCatchUpMinutes.map { Double($0) / 60 }
            )
            let need = SleepNeedEngine.compute(input, config: config)
            let night = p.nights[day]
            let needForNight = need.needByDay[day.adding(days: -1).description].map { $0 * 60 }
            let baseNeedForNight = need.baseNeedByDay[day.adding(days: -1).description].map { $0 * 60 }
            let sleep = SleepScoreEngine.score(night.map {
                SleepScoreInputs(asleepMin: $0.asleepMin, inBedMin: $0.inBedMin, remMin: $0.remMin, deepMin: $0.deepMin,
                                 awakenings: p.awakenings[day] ?? 0, needMin: needForNight,
                                 sleepingHR: p.sleepHR[day], daytimeHR: p.daytimeHR[day])
            }, config: config)

            let out = row(day)
            out.engineVersion = Self.engineVersion   // sleep goes back further than the other scores
            out.sleepScore = sleep.value
            out.sleepBreakdown = try? encoder.encode(SleepBundle(score: sleep, need: need))
            out.sleepNeedMinutes = need.needTonightHours * 60
            out.sleepDebtMinutes = need.debtPerNightHours * 60
            out.sleepBankMinutes = zip(night?.asleepMin, baseNeedForNight).map { $0.0 - $0.1 }
            out.bedtime = Self.bedtime(for: day, minuteOfDay: need.bedtime.bedMinuteOfDay)

            if let age, shortWindow.contains(day) {
                let va = VirtualAgeEngine.compute(.init(
                    today: day, ageYears: age, isFemale: settings.sex == .female, heightCm: settings.heightCm,
                    sleepMinutes: p.nights.mapValues(\.asleepMin), sleepMidpoint: p.sleepMidpoint, steps: p.steps,
                    zoneModerate: p.zones.mapValues(\.moderate), zoneVigorous: p.zones.mapValues { $0.vigorous + $0.peak },
                    strengthMinutes: p.strengthMinutes, restingHR: p.vitals.compactMapValues(\.restingHR),
                    vo2max: settings.vo2maxManual, leanMassManualKg: settings.leanMassManualKg
                ), config: config)
                out.virtualAge = va.virtualAge
                out.virtualAgeBreakdown = try? encoder.encode(va)
            }
        }

        // D) Stress + Energy Bank (sequential: energy carries over from the previous day)
        let hrvBaseline = Self.sleepHRVBaseline(p.hrv)
        var stillAwakeByDay: [CivilDay: [Double]] = [:]
        var energyCarry: Double?
        for day in dayList {
            let (start, _) = window(day, p)
            let zones = zonesByDay[day]!
            let minutes = dayMinutes(start: start, p: p, zones: zones, config: config, hrvBaseline: hrvBaseline)
            stillAwakeByDay[day] = minutes.compactMap { m in
                m.state == .awake && !StressEngine.isMasked(m, c: config.stress) && m.stepsAround == 0 ? m.hr : nil
            }
            let history = (1...14).flatMap { stillAwakeByDay[day.adding(days: -$0)] ?? [] }
            let historyDays = (1...30).filter { !(stillAwakeByDay[day.adding(days: -$0)]?.isEmpty ?? true) }.count
            let calm = StressEngine.calmHR(from: history, percentile: config.stress.calmPercentile)
            let stress = StressEngine.compute(day: minutes, calmHR: calm, maxHR: maxHR, historyDays: historyDays, config: config)
            let perMinute = StressEngine.minuteValues(day: minutes, calmHR: calm, maxHR: maxHR, config: config)

            let wakeIndex = p.mains[day].map { Int($0.end.timeIntervalSince(start) / 60) }.flatMap { (0..<1440).contains($0) ? $0 : nil }
            let energy = EnergyEngine.compute(day: minutes, stressPerMinute: perMinute, startLevel: energyCarry,
                                              recovery: recoveries[day], wakeMinuteIndex: wakeIndex, config: config)
            energyCarry = energy.end ?? energyCarry

            let out = row(day)
            out.stressAverage = stress.average
            out.stressCurve = try? encoder.encode(stress)
            out.energyCurve = try? encoder.encode(energy)
            out.energyStart = energy.wake ?? energy.start
            out.energyEnd = energy.end
        }

        try saveBaselines(prepared: p, today: today, days: days, config: config)
        try modelContext.save()
    }

    // MARK: Day assembly

    /// The civil day's real-time window, using the wearer's UTC offset at noon that day.
    private func window(_ day: CivilDay, _ p: Prepared) -> (Date, Date) {
        let noonUTC = day.utcMidnight.addingTimeInterval(12 * 3600)
        let offset = p.resolver?.offset(at: noonUTC) ?? TimeZone.current.secondsFromGMT(for: noonUTC)
        let start = day.start(utcOffsetSeconds: offset)
        return (start, start.addingTimeInterval(86400))
    }

    private func dayMinutes(start: Date, p: Prepared, zones: HRZones, config: ScoringConfig,
                            hrvBaseline: (mean: Double, sd: Double)?) -> [DayMinute] {
        let end = start.addingTimeInterval(86400)
        let sleeps = p.sessions.filter { $0.start < end && $0.end > start }
        let workouts = p.workouts.filter { $0.start < end && $0.end.addingTimeInterval(1800) > start }
        let hrvInDay = p.hrv.filter { $0.0 >= start.addingTimeInterval(-600) && $0.0 < end }
        let startMinute = Int(start.timeIntervalSince1970 / 60)
        let weights = config.strain.zoneWeights
        return (0..<1440).map { i in
            let t = start.addingTimeInterval(Double(i) * 60)
            let key = startMinute + i
            let hr = p.hrByMinute[key]?.avg
            let asleep = sleeps.contains { $0.start <= t && t < $0.end }
            let stepsAround = Double((-2...2).reduce(0) { $0 + (p.stepsByMinute[key + $1] ?? 0) })
            let inWorkout = workouts.contains { $0.start <= t && t < $0.end }
            let since = workouts.filter { $0.end <= t }.map { t.timeIntervalSince($0.end) / 60 }.min()
            var hrvZ: Double?
            if asleep, let base = hrvBaseline,
               let sample = hrvInDay.min(by: { abs($0.0.timeIntervalSince(t)) < abs($1.0.timeIntervalSince(t)) }),
               abs(sample.0.timeIntervalSince(t)) <= 300, sample.1 > 0 {
                hrvZ = (log(sample.1) - base.mean) / base.sd
            }
            let state: DayMinute.State = asleep ? .asleep : (hr != nil ? .awake : .noData)
            return DayMinute(time: t, hr: hr, state: state, stepsAround: stepsAround, inWorkout: inWorkout,
                             minutesSinceWorkout: since, loadWeight: hr.map { weights[zones.zone(for: $0)] } ?? 0,
                             sleepHRVZ: hrvZ)
        }
    }

    /// Personal sleep-HRV baseline in ln-space (all stored 5-min samples, ~90 nights).
    static func sleepHRVBaseline(_ samples: [(Date, Double)]) -> (mean: Double, sd: Double)? {
        let logs = samples.map(\.1).filter { $0 > 0 }.map { log($0) }
        guard logs.count >= 50 else { return nil }
        let mean = logs.reduce(0, +) / Double(logs.count)
        return (mean, max(BaselineEngine.sampleSD(logs), 0.05))
    }

    /// Custom zones prefilled from Fitbit's own bounds: Z2 = MODERATE, Z4 = VIGOROUS, Z5 = PEAK.
    static func fitbitPrefill(_ zones: [ZoneBound]?) -> [Double]? {
        guard let zones,
              let mod = zones.first(where: { $0.heartRateZoneType == "MODERATE" })?.minBeatsPerMinute,
              let vig = zones.first(where: { $0.heartRateZoneType == "VIGOROUS" })?.minBeatsPerMinute,
              let peak = zones.first(where: { $0.heartRateZoneType == "PEAK" })?.minBeatsPerMinute else { return nil }
        let z2 = Double(mod), z4 = Double(vig), z3 = (z2 + z4) / 2
        return [z2 - (z3 - z2), z2, z3, z4, Double(peak)]
    }

    /// `Workout.hrTail` -> [(seconds from end, bpm)]
    static func unpack(_ data: Data) -> [(Int, Double)] {
        guard data.count >= 5 else { return [] }
        return stride(from: 0, through: data.count - 5, by: 5).map { i in
            let offset = data[(data.startIndex + i)..<(data.startIndex + i + 4)].withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
            return (Int(offset), Double(data[data.startIndex + i + 4]))
        }
    }

    /// Bedtime "tonight" for `day`: the evening of `day` if the minute is after noon, otherwise just past midnight.
    static func bedtime(for day: CivilDay, minuteOfDay: Double) -> Date {
        let start = day.start(utcOffsetSeconds: TimeZone.current.secondsFromGMT())
        return start.addingTimeInterval(minuteOfDay * 60 + (minuteOfDay < 12 * 60 ? 86400 : 0))
    }

    // MARK: Input preparation

    private func prepare() throws -> Prepared {
        var p = Prepared()
        for v in try modelContext.fetch(FetchDescriptor<DailyVitals>()) {
            guard let day = CivilDay(v.day) else { continue }
            p.vitals[day] = NightVitals(hrvMs: v.hrvAvgMs, restingHR: v.restingHR.map(Double.init), respRate: v.respRate,
                                        skinTempC: v.nightlyTempC, spo2: v.spo2Avg)
            if let n = v.nightlyTempC, let b = v.fitbitTempBaselineC { p.tempDelta[day] = n - b }
            if let steps = v.steps { p.steps[day] = Double(steps) }
            if let data = v.fitbitZones, let zones = try? JSONDecoder().decode([ZoneBound].self, from: data) {
                p.fitbitZones[day] = zones
            }
        }

        // Sleep: Google wins per wake day; Apple Health sessions only count for nights Google doesn't have.
        let googleKey = DataSourceKind.googleHealth.rawValue
        let allSessions = try modelContext.fetch(FetchDescriptor<SleepSession>(sortBy: [SortDescriptor(\.start)]))
        let googleNights = Set(allSessions.filter { $0.source == googleKey }.map(\.wakeDay))
        p.sessions = allSessions.filter { $0.source == googleKey || !googleNights.contains($0.wakeDay) }
        for s in p.sessions where s.isMain { if let day = CivilDay(s.wakeDay) { p.mains[day] = s } }
        for (day, main) in p.mains {
            // Naps = sleep that starts after the main sleep ended. A fragment of a split night (it ends on the same wake
            // day, before the main sleep) is not a nap and must not cut tonight's need.
            let naps = p.sessions.filter { !$0.isMain && $0.wakeDay == main.wakeDay && $0.start >= main.end }
                .reduce(0) { $0 + $1.minutesAsleep }
            let wake = Self.localMinutes(main.end, main.endUtcOffset)
            p.nights[day] = SleepNight(
                asleepMin: Double(main.minutesAsleep), inBedMin: Double(main.minutesInBed),
                deepMin: main.deepMinutes.map(Double.init), remMin: main.remMinutes.map(Double.init),
                hasStages: main.stagesType == "STAGES" && (main.deepMinutes != nil || main.remMinutes != nil),
                wakeMinuteOfDay: Int(wake), napMin: Double(naps)
            )
            p.awakenings[day] = main.awakenings
            let sm = Self.localMinutes(main.start, main.startUtcOffset)
            let em = wake < sm ? wake + 1440 : wake
            p.sleepMidpoint[day] = ((sm + em) / 2).truncatingRemainder(dividingBy: 1440)
        }

        // Workouts: an Apple Health workout overlapping a Google one is the same session (or a copy of it).
        let allWorkouts = try modelContext.fetch(FetchDescriptor<Workout>(sortBy: [SortDescriptor(\.start)]))
        let googleWorkouts = allWorkouts.filter { $0.source == googleKey }
        p.workouts = allWorkouts.filter { w in
            w.source == googleKey || !googleWorkouts.contains { $0.start < w.end && w.start < $0.end }
        }
        for w in p.workouts {
            let day = CivilDay(w.start, utcOffsetSeconds: w.utcOffset)
            var minutes = p.strengthMinutes[day] ?? 0
            if Self.isStrength("\(w.exerciseType) \(w.name)") { minutes += min(Double(w.activeSeconds) / 60, 240) }
            p.strengthMinutes[day] = minutes
        }

        // Steps: per day, Google (Fitbit only) if it has that day; otherwise Apple Health. Never mixed within a day,
        // because Google only stores minutes with steps (a missing minute means 0, not "unknown").
        let stepRows = try modelContext.fetch(FetchDescriptor<MinuteSteps>())
        let googleStepDays = Set(stepRows.filter { $0.source == googleKey }.map { CivilDayFormat.key($0.minute, offset: $0.utcOffset) })
        for s in stepRows where s.source == googleKey || !googleStepDays.contains(CivilDayFormat.key(s.minute, offset: s.utcOffset)) {
            p.stepsByMinute[Int(s.minute.timeIntervalSince1970 / 60)] = s.count
        }
        p.hrv = try modelContext.fetch(FetchDescriptor<HRVSample>(sortBy: [SortDescriptor(\.time)])).map { ($0.time, $0.rmssdMs) }

        let resolver = try OffsetResolver(context: modelContext, sessions: p.sessions)
        p.resolver = resolver
        // Heart rate: per minute, Google wins; Apple Health fills minutes Google doesn't have.
        for m in try modelContext.fetch(FetchDescriptor<MinuteHeartRate>()) {
            let key = Int(m.minute.timeIntervalSince1970 / 60)
            if m.source == googleKey || p.hrByMinute[key] == nil { p.hrByMinute[key] = m }
        }
        p.hr = p.hrByMinute.values.sorted { $0.minute < $1.minute }
        var zoneTotals: [CivilDay: ZoneMinutes] = [:]
        for m in p.hr {
            let day = CivilDay(m.minute, utcOffsetSeconds: resolver.offset(at: m.minute))
            guard let zones = p.fitbitZones[day] ?? p.fitbitZones[day.adding(days: -1)] else { continue }
            var z = zoneTotals[day] ?? ZoneMinutes()
            switch zones.first(where: { Double($0.minBeatsPerMinute) <= m.avg && m.avg <= Double($0.maxBeatsPerMinute) + 0.999 })?.heartRateZoneType {
            case "MODERATE": z.moderate += 1
            case "VIGOROUS": z.vigorous += 1
            case "PEAK": z.peak += 1
            default: break
            }
            zoneTotals[day] = z
        }
        p.zones = zoneTotals

        let sortedMains = p.mains.sorted { $0.key < $1.key }
        for (i, (day, main)) in sortedMains.enumerated() {
            let asleep = p.hr.slice(from: main.start, to: main.end)
            if !asleep.isEmpty { p.sleepHR[day] = asleep.map(\.avg).reduce(0, +) / Double(asleep.count) }
            let dayStart = i > 0 ? sortedMains[i - 1].value.end : main.start.addingTimeInterval(-16 * 3600)
            let awake = p.hr.slice(from: max(dayStart, main.start.addingTimeInterval(-20 * 3600)), to: main.start)
            if awake.count > 240 { p.daytimeHR[day] = awake.map(\.avg).reduce(0, +) / Double(awake.count) }
        }
        return p
    }

    static func localMinutes(_ d: Date, _ offset: Int) -> Double {
        let c = CivilDay.utcCalendar.dateComponents([.hour, .minute], from: d.addingTimeInterval(TimeInterval(offset)))
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    private func saveBaselines(prepared: Prepared, today: CivilDay, days: Int, config: ScoringConfig) throws {
        var existing: [String: ZdraveCore.Baseline] = [:]
        for b in try modelContext.fetch(FetchDescriptor<ZdraveCore.Baseline>()) { existing[b.uid] = b }
        let metrics: [(String, (NightVitals) -> Double?)] = [
            ("hrv", \.hrvMs), ("rhr", \.restingHR), ("respRate", \.respRate), ("temperature", \.skinTempC), ("spo2", \.spo2),
        ]
        let bc = config.baseline
        for (metric, path) in metrics {
            let series = prepared.vitals.compactMapValues(path)
            for offset in stride(from: days, through: 0, by: -1) {
                let day = today.adding(days: -offset)
                guard let stat = BaselineEngine.baseline(series: series, asOf: day, spanDays: bc.ewmaSpanDays,
                                                         sdWindowDays: bc.sdWindowDays, sdFloor: 0,
                                                         minSamples: bc.minSamples) else { continue }
                let uid = "\(metric)|\(day)"
                let progress = min(Double(stat.count) / Double(bc.fullPersonalisationDays), 1)
                if let row = existing[uid] {
                    row.mean = stat.mean; row.sd = stat.sd; row.sampleCount = stat.count; row.calibrationProgress = progress
                } else {
                    modelContext.insert(ZdraveCore.Baseline(metric: metric, day: day.description, mean: stat.mean, sd: stat.sd,
                                                            sampleCount: stat.count, calibrationProgress: progress))
                }
            }
        }
    }
}

struct ZoneBound: Codable, Sendable {
    let heartRateZoneType: String
    let minBeatsPerMinute: Int
    let maxBeatsPerMinute: Int
}

/// `heart-rate` rollups carry no UTC offset, so the wearer's offset at any instant is taken from the nearest
/// earlier observation that has one (step minutes, sleep sessions); the phone's zone is the fallback.
struct OffsetResolver: Sendable {
    private let times: [Date]
    private let offsets: [Int]

    init(context: ModelContext, sessions: [SleepSession]) throws {
        var pairs: [(Date, Int)] = sessions.map { ($0.end, $0.endUtcOffset) }
        let steps = try context.fetch(FetchDescriptor<MinuteSteps>(sortBy: [SortDescriptor(\.minute)]))
        var lastHour = -1
        for s in steps {
            let hour = Int(s.minute.timeIntervalSince1970 / 3600)
            if hour != lastHour { pairs.append((s.minute, s.utcOffset)); lastHour = hour }
        }
        pairs.sort { $0.0 < $1.0 }
        times = pairs.map(\.0)
        offsets = pairs.map(\.1)
    }

    func offset(at date: Date) -> Int {
        var lo = 0, hi = times.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if times[mid] <= date { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        if found >= 0 { return offsets[found] }
        return offsets.first ?? TimeZone.current.secondsFromGMT(for: date)
    }
}

private extension Array where Element == MinuteHeartRate {
    /// Elements with `from <= minute < to`, assuming the array is sorted by minute.
    func slice(from: Date, to: Date) -> ArraySlice<MinuteHeartRate> {
        func lowerBound(_ d: Date) -> Int {
            var lo = 0, hi = count
            while lo < hi { let mid = (lo + hi) / 2; if self[mid].minute < d { lo = mid + 1 } else { hi = mid } }
            return lo
        }
        let a = lowerBound(from), b = lowerBound(to)
        return a < b ? self[a..<b] : []
    }
}

private func zip(_ a: Double?, _ b: Double?) -> (Double, Double)? {
    guard let a, let b else { return nil }
    return (a, b)
}
