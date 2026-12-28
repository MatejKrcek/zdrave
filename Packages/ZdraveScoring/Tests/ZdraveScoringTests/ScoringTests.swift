import Foundation
import Testing
@testable import ZdraveScoring

private let config = ScoringConfig.bundled
private func day(_ s: String) -> CivilDay { CivilDay(s)! }

// MARK: - Civil days, time zones, DST

@Suite struct CivilDayTests {
    @Test func civilDateUsesTheDataPointsOwnOffset() {
        // 23:30 UTC on 7 Nov is still 7 Nov in London (+0) but already 8 Nov in Prague (+1h).
        let instant = ISO8601DateFormatter().date(from: "2026-11-07T23:30:00Z")!
        #expect(CivilDay(instant, utcOffsetSeconds: 0).description == "2026-11-07")
        #expect(CivilDay(instant, utcOffsetSeconds: 3600).description == "2026-11-08")
    }

    @Test func dstChangeDoesNotSkipOrRepeatDays() {
        // Europe DST ended 25 Oct 2026: offsets +2h -> +1h. Day arithmetic must stay 1 day per step.
        let before = day("2026-10-24")
        #expect(before.adding(days: 1).description == "2026-10-25")
        #expect(before.adding(days: 2).description == "2026-10-26")
        #expect(before.days(to: day("2026-10-26")) == 2)
    }

    @Test func weekendMatchesJavaScriptGetDay() {
        #expect(day("2026-11-07").isWeekend) // Saturday
        #expect(day("2026-11-08").isWeekend) // Sunday
        #expect(!day("2026-11-09").isWeekend) // Monday
    }

    @Test func codableRoundTripsAsPlainString() throws {
        let data = try JSONEncoder().encode([day("2026-01-05")])
        #expect(String(data: data, encoding: .utf8) == "[\"2026-01-05\"]")
    }
}

// MARK: - Baseline

@Suite struct BaselineTests {
    @Test func usesOnlyDaysBeforeAsOf() {
        let series: [CivilDay: Double] = [day("2026-11-01"): 50, day("2026-11-02"): 50, day("2026-11-03"): 50,
                                          day("2026-11-04"): 50, day("2026-11-05"): 500]
        let b = BaselineEngine.baseline(series: series, asOf: day("2026-11-05"), spanDays: 30, sdWindowDays: 60,
                                        sdFloor: 1, minSamples: 4)!
        #expect(abs(b.mean - 50) < 1e-9)
        #expect(b.sd == 1) // SD 0 floored
        #expect(b.count == 4)
    }

    @Test func needsMinimumSamples() {
        let series: [CivilDay: Double] = [day("2026-11-01"): 50, day("2026-11-02"): 52]
        #expect(BaselineEngine.baseline(series: series, asOf: day("2026-11-05"), spanDays: 30, sdWindowDays: 60,
                                        sdFloor: 1, minSamples: 4) == nil)
    }

    @Test func recentDaysWeighMore() {
        var series: [CivilDay: Double] = [:]
        for i in 1...30 { series[day("2026-11-01").adding(days: -i)] = 40 }
        for i in 0..<3 { series[day("2026-11-01").adding(days: i)] = 60 }
        let b = BaselineEngine.baseline(series: series, asOf: day("2026-11-04"), spanDays: 30, sdWindowDays: 60,
                                        sdFloor: 0.1, minSamples: 4)!
        let plainMean = (40.0 * 30 + 60 * 3) / 33
        #expect(b.mean > plainMean)
    }

    @Test func zIsWinsorised() {
        let b = BaselineStat(mean: 50, sd: 2, count: 30)
        #expect(b.z(80, clampTo: 3) == 3)
        #expect(b.z(20, clampTo: 3) == -3)
    }
}

// MARK: - Recovery

@Suite struct RecoveryTests {
    /// 40 nights of a stable person with small noise, then `tonight`.
    static func history(tonight: NightVitals, nights: Int = 40) -> [CivilDay: NightVitals] {
        var h: [CivilDay: NightVitals] = [:]
        let today = day("2026-11-08")
        for i in 1...nights {
            let wobble = Double(i % 5) - 2 // -2...2
            h[today.adding(days: -i)] = NightVitals(hrvMs: 45 + wobble, restingHR: 60 + wobble * 0.5,
                                                    respRate: 14.5 + wobble * 0.1, skinTempC: 34.2 + wobble * 0.05,
                                                    spo2: 96.5 + wobble * 0.1)
        }
        h[today] = tonight
        return h
    }

    @Test func averageNightScoresAroundSixtyTwo() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: 45, restingHR: 60, respRate: 14.5,
                                                                                skinTempC: 34.2, spo2: 96.5)),
                                     config: config)
        #expect(r.state == .ok)
        #expect(abs(r.value! - 62) < 4)
        #expect(r.band == .medium)
    }

    @Test func highHRVAndLowRHRIsGreen() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: 60, restingHR: 56, respRate: 14.3,
                                                                                skinTempC: 34.2, spo2: 96.7)),
                                     config: config)
        #expect(r.value! >= 67)
        #expect(r.band == .high)
    }

    @Test func pointsAddUpToTheDistanceFromAverage() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: 35, restingHR: 64, respRate: 15,
                                                                                skinTempC: 34.6, spo2: 96)),
                                     config: config)
        let average = RecoveryEngine.logistic(0, k: config.recovery.logisticK, b: config.recovery.logisticB)
        let sum = r.terms.reduce(0) { $0 + $1.points }
        #expect(abs(sum - (r.value! - average)) < 0.001)
        #expect(r.band == .low || r.band == .medium)
    }

    @Test func missingHRVIsInsufficientDataNotAFakeNumber() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: nil, restingHR: 60, respRate: 14.5,
                                                                                skinTempC: 34.2, spo2: 96.5)),
                                     config: config)
        #expect(r.state == .insufficientData)
        #expect(r.value == nil)
        #expect(r.missingInputs.contains("Heart rate variability"))
    }

    @Test func missingMinorInputsReweights() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: 50, restingHR: 59)),
                                     config: config)
        #expect(r.state == .ok)
        let used = r.terms.filter { $0.missingReason == nil }
        #expect(abs(used.reduce(0) { $0 + $1.weight } - 1) < 1e-9)
        #expect(r.missingInputs.count == 3)
    }

    @Test func firstNightsAreCalibrating() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: 45, restingHR: 60), nights: 2),
                                     config: config)
        #expect(r.state == .calibrating)
        #expect(r.value == nil)
        #expect(r.calibrationProgress == 0.5)
    }

    @Test func coolerSkinTemperatureEarnsNoBonus() {
        let cool = RecoveryEngine.score(day: day("2026-11-08"),
                                        history: Self.history(tonight: NightVitals(hrvMs: 45, restingHR: 60, skinTempC: 33.0)),
                                        config: config)
        let temp = cool.terms.first { $0.key == "temperature" }!
        #expect(temp.z == 0)
        let warm = RecoveryEngine.score(day: day("2026-11-08"),
                                        history: Self.history(tonight: NightVitals(hrvMs: 45, restingHR: 60, skinTempC: 35.5)),
                                        config: config)
        #expect(warm.terms.first { $0.key == "temperature" }!.z! < -1)
    }

    @Test func outlierIsClampedNotExplosive() {
        let r = RecoveryEngine.score(day: day("2026-11-08"),
                                     history: Self.history(tonight: NightVitals(hrvMs: 400, restingHR: 60)),
                                     config: config)
        #expect(r.terms.first { $0.key == "hrv" }!.z == 3)
        #expect(r.value! <= 100)
    }
}

// MARK: - Sleep need

@Suite struct SleepNeedTests {
    static func nights(asleepH: Double, count: Int = 40, today: CivilDay = day("2026-11-08")) -> [CivilDay: SleepNight] {
        var n: [CivilDay: SleepNight] = [:]
        for i in 0..<count {
            n[today.adding(days: -i)] = SleepNight(asleepMin: asleepH * 60, inBedMin: asleepH * 60 / 0.9,
                                                   deepMin: asleepH * 60 * 0.15, remMin: asleepH * 60 * 0.22,
                                                   hasStages: true, wakeMinuteOfDay: 7 * 60)
        }
        return n
    }

    @Test func sleepingExactlyTheBaselineGivesNoDebt() {
        // The bug this model replaces: someone sleeping exactly 8 h a night was told to sleep 8.7-9.7 h.
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 8.0), ageYears: 23),
                                        config: config)
        #expect(r.debtPerNightHours == 0)
        #expect(r.needTonightHours == 8.0)
        #expect(r.fulfillment?.percent == 100)
        #expect(!r.calibrating)
    }

    @Test func recommendedBaselineFollowsTheNSFRanges() {
        #expect(SleepNeedEngine.recommendedHours(age: 16) == 9.0)
        #expect(SleepNeedEngine.recommendedHours(age: 23) == 8.0)
        #expect(SleepNeedEngine.recommendedHours(age: 64) == 8.0)
        #expect(SleepNeedEngine.recommendedHours(age: 70) == 7.5)
        #expect(SleepNeedEngine.recommendedHours(age: nil) == 8.0)
    }

    @Test func debtIsTheAverageNightlyShortfall() {
        // 7 h against an 8 h goal every night = 1 h a night short (Kitamura's potential sleep debt), not 14 h.
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 7.0), ageYears: 23,
                                              sleepGoalHours: 8.0), config: config)
        #expect(abs(r.debtPerNightHours - 1) < 1e-9)
        #expect(r.debtNights == 14)
        #expect(abs(r.debtTermHours - 0.5) < 1e-9)          // default catch-up limit 30 min
        #expect(abs(r.needTonightHours - 8.5) < 1e-9)
        #expect((r.fulfillment?.percent ?? 0) == 82)          // 7 h of 8.5 h
    }

    @Test func steadySleeperInsideTheRecommendedRangeHasNoMultiHourDebt() {
        // The bug this replaces: 7 h 25 min every night (inside the NSF 7-9 h range) showed 8 h 10 min of debt
        // (14 × 35 min) that never went away.
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 7 + 25.0 / 60),
                                              ageYears: 23), config: config)
        #expect(abs(r.debtPerNightHours * 60 - 35) < 1e-6)
        #expect(r.debtPerNightHours < RecommendationEngine.largeDebtPerNightHours)
    }

    @Test func extraSleepOffsetsShortNightsInTheAverage() {
        var nights = Self.nights(asleepH: 8.0)
        nights[day("2026-11-06")]!.asleepMin = 6 * 60          // 2 h short
        nights[day("2026-11-07")]!.asleepMin = 9 * 60          // 1 h extra
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: nights, ageYears: 23), config: config)
        #expect(abs(r.debtPerNightHours - 1.0 / 14) < 1e-9)  // (2 − 1) h over 14 nights
    }

    @Test func longNightsLowerTheDebt() {
        var nights = Self.nights(asleepH: 7.0)
        nights[day("2026-11-07")]!.asleepMin = 9 * 60
        nights[day("2026-11-08")]!.asleepMin = 9 * 60
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: nights, ageYears: 23), config: config)
        #expect(abs(r.debtPerNightHours - 10.0 / 14) < 1e-9)  // 12 nights 1 h short, 2 nights 1 h over
    }

    @Test func missingNightsAreSkippedNotCountedAsNoSleep() {
        // Only every other night has data; the gaps are not zero-hour nights.
        let all = Self.nights(asleepH: 8.0)
        let nights = all.filter { $0.key.days(to: day("2026-11-08")) % 2 == 0 }
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: nights, ageYears: 23), config: config)
        #expect(r.debtPerNightHours == 0)
        #expect(r.debtNights == 7)
    }

    @Test func debtNeverGoesNegative() {
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 9.5), ageYears: 23),
                                        config: config)
        #expect(r.debtPerNightHours == 0)
        #expect(r.needTonightHours == 8.0)
    }

    @Test func catchUpLimitIsTheUsersSetting() {
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 6.0), ageYears: 23,
                                              catchUpMaxHours: 1.0), config: config)
        #expect(abs(r.debtTermHours - 1.0) < 1e-9)
        #expect(abs(r.needTonightHours - 9.0) < 1e-9)
        let none = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 6.0), ageYears: 23,
                                                 catchUpMaxHours: 0), config: config)
        #expect(none.needTonightHours == 8.0)
    }

    @Test func sleepGoalOverridesTheBaseline() {
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 8.2), ageYears: 23,
                                              sleepGoalHours: 7.0),
                                        config: config)
        #expect(r.baseline.fromGoal)
        #expect(abs(r.baseline.hours - 7.0) < 1e-9)
    }

    @Test func napsCountAsSleep() {
        var nights = Self.nights(asleepH: 8.0)
        nights[day("2026-11-08")]!.napMin = 60
        let withNap = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: nights, ageYears: 23), config: config)
        #expect(abs(withNap.needTonightHours - 7.0) < 1e-9)
        // A nap before a 7 h night fills the gap: no debt.
        var napNights = Self.nights(asleepH: 8.0)
        napNights[day("2026-11-06")]!.napMin = 60
        napNights[day("2026-11-07")]!.asleepMin = 7 * 60
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: napNights, ageYears: 23), config: config)
        #expect(r.debtPerNightHours == 0)
    }

    @Test func elevatedTemperatureIsAHintNotExtraMinutes() {
        let sick = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 8.0),
                                                 skinTempDelta: [day("2026-11-08"): 0.7], ageYears: 23), config: config)
        #expect(sick.illnessHint == true)
        #expect(sick.needTonightHours == 8.0)
    }

    @Test func bedtimeIsWakeMinusTimeInBedMinusLatency() {
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 8.0), ageYears: 23,
                                              wakeTimeMinutes: 7 * 60), config: config)
        // 07:00 − 8 h ÷ 0.90 (8 h 53 min in bed) − 15 min = 21:52, rounded to 5 min = 21:50
        #expect(r.bedtime.bedMinuteOfDay == 21 * 60 + 50)
    }

    @Test func bedtimeWrapsAroundMidnight() {
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 8.0), ageYears: 23,
                                              wakeTimeMinutes: 30), config: config)
        // 00:30 − 8 h 53 min − 15 min ≈ 15:20 the previous afternoon, not a negative minute
        #expect(r.bedtime.bedMinuteOfDay >= 0 && r.bedtime.bedMinuteOfDay < 1440)
    }

    @Test func fewNightsIsCalibrating() {
        let r = SleepNeedEngine.compute(.init(today: day("2026-11-08"), nights: Self.nights(asleepH: 8, count: 5), ageYears: 23),
                                        config: config)
        #expect(r.calibrating)
    }

    @Test func jsRoundMatchesMathRound() {
        #expect(jsRound(2.5) == 3)
        #expect(jsRound(-2.5) == -2)
        #expect(jsRound(84.4999) == 84)
    }
}

// MARK: - Sleep score

@Suite struct SleepScoreTests {
    @Test func greatNightScoresHigh() {
        let r = SleepScoreEngine.score(.init(asleepMin: 480, inBedMin: 510, remMin: 110, deepMin: 80, awakenings: 4,
                                             needMin: 470, sleepingHR: 52, daytimeHR: 68), config: config)
        #expect(r.value! > 85)
        #expect(r.band == .high)
    }

    @Test func classicSleepWithoutStagesReweights() {
        let r = SleepScoreEngine.score(.init(asleepMin: 420, inBedMin: 470, remMin: nil, deepMin: nil, awakenings: 10,
                                             needMin: 480, sleepingHR: nil, daytimeHR: nil), config: config)
        #expect(r.state == .ok)
        #expect(r.missingInputs.count == 3)
        let used = r.terms.filter { $0.missingReason == nil }
        #expect(abs(used.reduce(0) { $0 + $1.weight } - 1) < 1e-9)
    }

    @Test func noSleepIsInsufficientData() {
        #expect(SleepScoreEngine.score(nil, config: config).state == .insufficientData)
    }
}

// MARK: - Virtual Age (port of widget-age.js)

@Suite struct VirtualAgeTests {
    static func inputs(sleepMin: Double = 450, steps: Double = 8000, rhr: Double = 60, moderate: Double = 150.0 / 7,
                       vigorous: Double = 75.0 / 7, strength: Double = 60.0 / 7, days: Int = 180) -> VirtualAgeInputs {
        let today = day("2026-11-08")
        var s: [CivilDay: Double] = [:], mid: [CivilDay: Double] = [:], st: [CivilDay: Double] = [:]
        var mod: [CivilDay: Double] = [:], vig: [CivilDay: Double] = [:], str: [CivilDay: Double] = [:], r: [CivilDay: Double] = [:]
        for i in 0..<days {
            let d = today.adding(days: -i)
            s[d] = sleepMin; mid[d] = 180 + Double(i % 3 - 1) * 60; st[d] = steps
            mod[d] = moderate; vig[d] = vigorous; str[d] = strength; r[d] = rhr
        }
        return VirtualAgeInputs(today: today, ageYears: 30, isFemale: false, heightCm: 185, sleepMinutes: s, sleepMidpoint: mid,
                                steps: st, zoneModerate: mod, zoneVigorous: vig, strengthMinutes: str, restingHR: r)
    }

    @Test func referenceHabitsGiveRoughlyChronologicalAge() {
        let r = VirtualAgeEngine.compute(Self.inputs(), config: config)
        // At every reference: sleep bonus −0.25, everything else ≈ 0.
        #expect(abs(r.delta - (-0.25)) < 0.15)
        #expect(r.paceDirection == "stable")
        #expect(!r.calibrating)
    }

    @Test func poorHabitsAddYearsWithinCaps() {
        let r = VirtualAgeEngine.compute(Self.inputs(sleepMin: 360, steps: 3000, rhr: 75, moderate: 0, vigorous: 0, strength: 0),
                                         config: config)
        let row = { (k: String) in r.rows.first { $0.key == k }! }
        #expect(abs(row("rhr").years - 1.5) < 1e-9)          // (75−60)/10
        #expect(abs(row("steps").years - 1.5) < 1e-9)        // (8000−3000)/2000·0.6
        #expect(abs(row("sleepDuration").years - 0.75) < 1e-9) // (420−360)/60·0.75
        #expect(row("zones13").years == 1.5 && row("zones45").years == 1.5 && row("strength").years == 1)
        #expect(r.virtualAge > 37)
        #expect(!r.recommendations.isEmpty)
    }

    @Test func missingMetricsAreNeutralNotPenalised() {
        let r = VirtualAgeEngine.compute(Self.inputs(), config: config)
        let vo2 = r.rows.first { $0.key == "vo2max" }!
        #expect(vo2.source == "neutral" && vo2.years == 0)
        #expect(r.metricsUsed == 7)
    }

    @Test func vo2OverlapScalesRHRAndZones() {
        var input = Self.inputs(rhr: 70)
        input.vo2max = 50
        let r = VirtualAgeEngine.compute(input, config: config)
        #expect(abs(r.rows.first { $0.key == "rhr" }!.years - 0.7) < 1e-9)
    }

    @Test func weeklyRateCountsEmptyDaysAsZero() {
        // 60 min of strength once a week over 180 days = 60 min/wk -> 0 years, not 7x that.
        var input = Self.inputs()
        input.strengthMinutes = [:]
        for i in 0..<180 { input.strengthMinutes[day("2026-11-08").adding(days: -i)] = i % 7 == 0 ? 60 : 0 }
        let r = VirtualAgeEngine.compute(input, config: config)
        #expect(abs(r.rows.first { $0.key == "strength" }!.years) < 0.05)
    }
}

// MARK: - Zones, Strain, HRR

@Suite struct StrainTests {
    static let zones = HRZones.make(method: .heartRateReserve, maxHR: 190, restingHR: 60, lactateThresholdHR: nil, customLowerBounds: nil)
    static func minutes(_ hr: Double, count: Int, from start: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> [MinuteHR] {
        (0..<count).map { MinuteHR(time: start.addingTimeInterval(Double($0) * 60), avg: hr, max: hr + 3) }
    }

    @Test func zoneMethods() {
        #expect(Self.zones.lowerBounds.first! == 125)            // 60 + 0.5·130
        #expect(Self.zones.zone(for: 70) == 0)
        #expect(Self.zones.zone(for: 180) == 5)
        let pmax = HRZones.make(method: .percentMaxHR, maxHR: 200, restingHR: nil, lactateThresholdHR: nil, customLowerBounds: nil)
        #expect(pmax.zone(for: 150) == 3)
        let custom = HRZones.make(method: .custom, maxHR: 200, restingHR: nil, lactateThresholdHR: nil, customLowerBounds: [100, 120, 140, 160, 180])
        #expect(custom.zone(for: 165) == 4)
        #expect(abs(HRZones.estimatedMaxHR(age: 23) - 191.9) < 1e-9)
    }

    @Test func restingDayIsLowAndHardDayIsHigh() {
        let rest = StrainEngine.compute(minutes: Self.minutes(65, count: 900), workouts: [], zones: Self.zones,
                                        strainBaseline: nil, recoveryToday: nil, recentRecovery: [], config: config)
        #expect(rest.strain == 0)
        let hard = StrainEngine.compute(minutes: Self.minutes(65, count: 800) + Self.minutes(165, count: 120, from: Date(timeIntervalSince1970: 1_800_100_000)),
                                        workouts: [], zones: Self.zones, strainBaseline: nil, recoveryToday: nil,
                                        recentRecovery: [], config: config)
        #expect(hard.strain > 60)
    }

    @Test func diminishingReturns() {
        let c = config.strain
        let a = StrainEngine.strain(load: 200, c: c), b = StrainEngine.strain(load: 400, c: c)
        #expect(b < 2 * a)
        #expect(abs(StrainEngine.strain(load: c.referenceLoad, c: c) - 100) < 1e-9)
        #expect(StrainEngine.strain(load: c.referenceLoad * 2, c: c) > 100)
    }

    @Test func workoutLoadIsActiveAndSplitsProportionally() {
        let start = Date(timeIntervalSince1970: 1_800_100_000)
        let w = WorkoutWindow(id: "w1", name: "Run", start: start, end: start.addingTimeInterval(3600))
        let r = StrainEngine.compute(minutes: Self.minutes(70, count: 600) + Self.minutes(155, count: 60, from: start),
                                     workouts: [w], zones: Self.zones, strainBaseline: 40, recoveryToday: 80,
                                     recentRecovery: [70, 75, 80], config: config)
        #expect(r.activeLoad == 180)          // 60 min in zone 3
        #expect(abs(r.activeStrain + r.passiveStrain - r.strain) < 1e-9)
        #expect(r.workouts.first?.maxZone == 3)
        #expect(r.targetHigh! > 40)          // good recovery pushes the target up
    }

    @Test func tooFewMinutesIsInsufficient() {
        let r = StrainEngine.compute(minutes: Self.minutes(80, count: 30), workouts: [], zones: Self.zones,
                                     strainBaseline: nil, recoveryToday: nil, recentRecovery: [], config: config)
        #expect(r.breakdown.state == .insufficientData)
    }

    @Test func hrrSkipsWorkoutsBelowZone4() {
        let w = WorkoutWindow(id: "w", name: "Walk", start: .now, end: .now)
        let tail: [(Int, Double)] = [(-10, 170), (0, 172), (118, 140), (122, 138)]
        #expect(HeartRateRecoveryEngine.compute(workout: w, tail: tail, maxZoneReached: 3) == nil)
        let r = HeartRateRecoveryEngine.compute(workout: w, tail: tail, maxZoneReached: 4)!
        #expect(r.peakHR == 172 && r.hrAfter2Min == 139 && r.drop == 33)
    }
}

// MARK: - Stress & Energy

@Suite struct StressEnergyTests {
    static func day(hr: Double, state: DayMinute.State = .awake, steps: Double = 0) -> [DayMinute] {
        (0..<1440).map { DayMinute(time: Date(timeIntervalSince1970: Double($0) * 60), hr: hr, state: state, stepsAround: steps) }
    }

    @Test func calmHeartRateIsLowStress() {
        let r = StressEngine.compute(day: Self.day(hr: 62), calmHR: 62, maxHR: 190, historyDays: 30, config: config)
        #expect(r.average == 0)
        #expect(r.curve.count == 288)
    }

    @Test func elevatedStillHeartRateIsStress() {
        let r = StressEngine.compute(day: Self.day(hr: 85), calmHR: 62, maxHR: 190, historyDays: 30, config: config)
        #expect(r.average! > 50)
    }

    @Test func movementIsMaskedNotCountedAsStress() {
        let r = StressEngine.compute(day: Self.day(hr: 110, steps: 80), calmHR: 62, maxHR: 190, historyDays: 30, config: config)
        #expect(r.average == nil)
        #expect(r.minutesMasked == 1440)
        #expect(r.curve.allSatisfy { $0 == -1 })
    }

    @Test func noCalmBaselineIsCalibrating() {
        let r = StressEngine.compute(day: Self.day(hr: 70), calmHR: nil, maxHR: 190, historyDays: 2, config: config)
        #expect(r.breakdown.state == .calibrating)
    }

    @Test func calmHRNeedsEnoughMinutes() {
        #expect(StressEngine.calmHR(from: [60, 61], percentile: 0.1) == nil)
        #expect(StressEngine.calmHR(from: (0..<200).map { 60 + Double($0 % 20) }, percentile: 0.1) == 61)
    }

    @Test func energyDrainsAwakeAndRechargesAsleep() {
        var day = Self.day(hr: 60, state: .asleep)
        for i in 420..<1440 { day[i].state = .awake; day[i].hr = 75 }
        let stress = StressEngine.compute(day: day, calmHR: 62, maxHR: 190, historyDays: 30, config: config)
        let perMinute: [Double?] = day.map { $0.state == .asleep ? 0 : 20 }
        let r = EnergyEngine.compute(day: day, stressPerMinute: perMinute, startLevel: 30, recovery: 80, wakeMinuteIndex: 420, config: config)
        #expect(r.wake! > 30)                 // slept + recovery anchor
        #expect(r.end! < r.wake!)             // drained during the day
        #expect(r.end! > config.energy.minLevel)
        #expect(stress.curve.count == 288)
    }

    @Test func energyLeavesLongHeartRateGapsEmpty() {
        // Tracker off the wrist 9:00-17:00 (the 27 Dec case): the curve is empty there, not a drain nobody measured.
        var day = Self.day(hr: 60, state: .asleep)
        for i in 420..<1440 { day[i].state = .awake; day[i].hr = 75 }
        for i in 540..<1020 { day[i].state = .noData; day[i].hr = nil }
        for i in 1200..<1210 { day[i].state = .noData; day[i].hr = nil }      // a 10-minute gap stays drawn
        let perMinute: [Double?] = day.map { $0.state == .asleep ? 0 : 20 }
        let r = EnergyEngine.compute(day: day, stressPerMinute: perMinute, startLevel: 30, recovery: 80, wakeMinuteIndex: 420, config: config)
        #expect(r.curve[540 / 5] == nil && r.curve[1015 / 5] == nil)
        #expect(r.curve[535 / 5] != nil && r.curve[1020 / 5] != nil)
        #expect(r.curve[1205 / 5] != nil)
        #expect(r.end != nil)
    }

    @Test func energyIsHarderToDrainAtTheBottom() {
        let awake = Self.day(hr: 80)
        let stress: [Double?] = Array(repeating: 100, count: 1440)
        let low = EnergyEngine.compute(day: awake, stressPerMinute: stress, startLevel: 10, recovery: nil, wakeMinuteIndex: nil, config: config)
        let high = EnergyEngine.compute(day: awake, stressPerMinute: stress, startLevel: 90, recovery: nil, wakeMinuteIndex: nil, config: config)
        #expect((10 - low.end!) < (90 - high.end!))
    }
}

// MARK: - Journal

@Suite struct JournalTests {
    @Test func cohensDDetectsAClearDifference() {
        var entries: [CivilDay: Bool] = [:], next: [CivilDay: Double] = [:]
        for i in 0..<40 {
            let d = day("2026-09-01").adding(days: i)
            entries[d] = i % 2 == 0
            next[d.adding(days: 1)] = (i % 2 == 0 ? 45 : 70) + Double(i % 5)
        }
        let r = JournalImpactEngine.boolImpact(tag: "Alcohol", outcome: "Recovery", entries: entries, next: next)!
        #expect(r.effect < -2 && r.strength == "large")
        #expect(r.nWith == 20 && r.nWithout == 20)
    }

    @Test func needsFiveDaysPerGroup() {
        let entries: [CivilDay: Bool] = [day("2026-09-01"): true, day("2026-09-02"): false]
        #expect(JournalImpactEngine.boolImpact(tag: "x", outcome: "y", entries: entries, next: [:]) == nil)
    }

    @Test func spearmanHandlesTiesAndMonotonicity() {
        var entries: [CivilDay: Double] = [:], next: [CivilDay: Double] = [:]
        for i in 0..<12 {
            let d = day("2026-09-01").adding(days: i)
            entries[d] = Double(i / 2)
            next[d.adding(days: 1)] = 80 - Double(i)
        }
        let r = JournalImpactEngine.quantityImpact(tag: "Caffeine", outcome: "Sleep", entries: entries, next: next)!
        #expect(r.effect < -0.9)
    }
}


// MARK: - Recommendations

@Suite struct RecommendationTests {
    static let today = day("2026-11-12")
    static func wakes(_ m: Double, jitter: [Double] = [0]) -> [CivilDay: Double] {
        var w: [CivilDay: Double] = [:]
        for i in 0..<14 { w[today.adding(days: -i)] = m + jitter[i % jitter.count] }
        return w
    }

    @Test func wakeWindowIsPlannedWakePlusMinusFifteen() {
        let r = RecommendationEngine.compute(.init(today: Self.today, wakeMinutes: Self.wakes(430), plannedWakeMinute: 430))
        #expect(r.first { $0.kind == .wake }?.title == "Wake up between 6:55 and 7:25")
    }

    @Test func irregularWakeTimesAreCalledOut() {
        let r = RecommendationEngine.compute(.init(today: Self.today, wakeMinutes: Self.wakes(430, jitter: [0, 90, -60, 45, 0]),
                                                   plannedWakeMinute: 430))
        #expect(r.first { $0.kind == .wake }?.detail.contains("varied by about") == true)
    }

    @Test func caffeineCutoffIsNineHoursBeforeBedRoundedDown() {
        let r = RecommendationEngine.compute(.init(today: Self.today, bedtimeMinute: 22 * 60 + 35, plannedWakeMinute: 420, sleepNeedHours: 8))
        #expect(r.first { $0.kind == .caffeine }?.title == "Last coffee by 13:30")
        let late = RecommendationEngine.compute(.init(today: Self.today, bedtimeMinute: 30, plannedWakeMinute: 480, sleepNeedHours: 7))
        #expect(late.first { $0.kind == .caffeine }?.title == "Last coffee by 15:30")
    }

    @Test func trainingFollowsRecoveryAndEndsAnHourBeforeBed() {
        let high = RecommendationEngine.compute(.init(today: Self.today, bedtimeMinute: 22 * 60 + 30, recovery: 80))
        let t = high.first { $0.kind == .training }!
        #expect(t.title == "Good day for a hard workout")
        #expect(t.detail.contains("16:00-20:00"))
        #expect(t.detail.contains("by 21:30"))
        let low = RecommendationEngine.compute(.init(today: Self.today, bedtimeMinute: 22 * 60 + 30, recovery: 25))
        #expect(low.first { $0.kind == .training }?.title == "Keep it easy or rest today")
        #expect(low.contains { $0.kind == .alcohol })
        #expect(!high.contains { $0.kind == .alcohol })
    }

    @Test func illnessNeedsTemperatureAndAHeartSign() {
        let tempOnly = RecommendationEngine.compute(.init(today: Self.today, skinTempDelta: 0.7))
        #expect(!tempOnly.contains { $0.kind == .health })
        let both = RecommendationEngine.compute(.init(today: Self.today, rhrZ: 1.4, skinTempDelta: 0.7))
        #expect(both.first?.kind == .health)
    }
}
