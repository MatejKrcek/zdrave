import Foundation
import SwiftData

/// Where a stored record came from. The Google Health API is primary; HealthKit only fills gaps.
public enum DataSourceKind: String, Codable, Sendable, CaseIterable {
    case googleHealth = "google"
    case healthKit = "healthkit"
}

// MARK: - Intraday

/// One minute of heart rate. Built from the API's `heart-rate:rollUp` (60 s windows), so 90 days is
/// ~130k rows instead of millions of raw 2 s samples.
@Model
public final class MinuteHeartRate {
    @Attribute(.unique) public var uid: String
    /// Start of the minute (a real UTC instant).
    public var minute: Date
    public var avg: Double
    public var min: Int
    public var max: Int
    public var source: String

    public init(minute: Date, avg: Double, min: Int, max: Int, source: DataSourceKind) {
        self.uid = Self.uid(source: source, minute: minute)
        self.minute = minute
        self.avg = avg
        self.min = min
        self.max = max
        self.source = source.rawValue
    }

    public static func uid(source: DataSourceKind, minute: Date) -> String {
        "\(source.rawValue)|\(Int(minute.timeIntervalSince1970 / 60))"
    }
}

/// One minute of steps (from the API's 1-minute `steps` intervals, `google-wearables` family only).
/// Used to mask movement out of Stress / Energy Bank, and for daily step totals.
@Model
public final class MinuteSteps {
    @Attribute(.unique) public var uid: String
    public var minute: Date
    public var count: Int
    public var utcOffset: Int
    public var source: String

    public init(minute: Date, count: Int, utcOffset: Int, source: DataSourceKind) {
        self.uid = MinuteHeartRate.uid(source: source, minute: minute)
        self.minute = minute
        self.count = count
        self.utcOffset = utcOffset
        self.source = source.rawValue
    }
}

/// 5-minute RMSSD measured during sleep (`heart-rate-variability`). HealthKit never has this:
/// Google Health does not write HRV to Apple Health.
@Model
public final class HRVSample {
    @Attribute(.unique) public var uid: String
    public var time: Date
    public var utcOffset: Int
    public var rmssdMs: Double
    public var lowFrequencyPower: Double?
    public var highFrequencyPower: Double?

    public init(time: Date, utcOffset: Int, rmssdMs: Double, lf: Double?, hf: Double?) {
        self.uid = "google|\(Int(time.timeIntervalSince1970))"
        self.time = time
        self.utcOffset = utcOffset
        self.rmssdMs = rmssdMs
        self.lowFrequencyPower = lf
        self.highFrequencyPower = hf
    }
}

// MARK: - Sleep

@Model
public final class SleepSession {
    @Attribute(.unique) public var uid: String
    public var start: Date
    public var end: Date
    public var startUtcOffset: Int
    public var endUtcOffset: Int
    /// Civil date of waking up ("2026-11-08"). A night belongs to the morning it ends.
    public var wakeDay: String
    public var isMain: Bool
    /// "STAGES" or "CLASSIC".
    public var stagesType: String
    public var minutesAsleep: Int
    public var minutesInBed: Int
    public var minutesAwake: Int
    public var minutesToFallAsleep: Int
    public var deepMinutes: Int?
    public var remMinutes: Int?
    public var lightMinutes: Int?
    /// Short awakenings + AWAKE stage segments: the continuity input of the Sleep score.
    public var awakenings: Int
    public var source: String
    @Relationship(deleteRule: .cascade, inverse: \SleepStage.session)
    public var stages: [SleepStage] = []

    public var isNap: Bool { !isMain }

    public init(uid: String, start: Date, end: Date, startUtcOffset: Int, endUtcOffset: Int, wakeDay: String,
                isMain: Bool, stagesType: String, minutesAsleep: Int, minutesInBed: Int, minutesAwake: Int,
                minutesToFallAsleep: Int, deepMinutes: Int?, remMinutes: Int?, lightMinutes: Int?,
                awakenings: Int, source: DataSourceKind) {
        self.uid = uid
        self.start = start
        self.end = end
        self.startUtcOffset = startUtcOffset
        self.endUtcOffset = endUtcOffset
        self.wakeDay = wakeDay
        self.isMain = isMain
        self.stagesType = stagesType
        self.minutesAsleep = minutesAsleep
        self.minutesInBed = minutesInBed
        self.minutesAwake = minutesAwake
        self.minutesToFallAsleep = minutesToFallAsleep
        self.deepMinutes = deepMinutes
        self.remMinutes = remMinutes
        self.lightMinutes = lightMinutes
        self.awakenings = awakenings
        self.source = source.rawValue
    }
}

@Model
public final class SleepStage {
    public var start: Date
    public var end: Date
    /// awake / light / deep / rem / asleep / restless
    public var kind: String
    public var session: SleepSession?

    public init(start: Date, end: Date, kind: String) {
        self.start = start
        self.end = end
        self.kind = kind
    }
}

// MARK: - Daily

/// One row per civil day with the overnight / daily vitals the API computes.
@Model
public final class DailyVitals {
    @Attribute(.unique) public var day: String
    public var restingHR: Int?
    /// WITH_SLEEP / ONLY_WITH_AWAKE_DATA
    public var restingHRMethod: String?
    public var hrvAvgMs: Double?
    public var hrvDeepMs: Double?
    public var nonRemHR: Int?
    public var hrvEntropy: Double?
    public var spo2Avg: Double?
    public var spo2Low: Double?
    public var spo2High: Double?
    public var respRate: Double?
    public var respRateDeep: Double?
    public var nightlyTempC: Double?
    public var fitbitTempBaselineC: Double?
    /// Fitbit's own zone bounds (JSON array of {type,min,max}); prefills the "custom" zone method.
    public var fitbitZones: Data?
    public var steps: Int?
    /// From HealthKit (Google Health doesn't expose a simple daily active-energy list).
    public var activeEnergyKcal: Double?
    public var updatedAt: Date

    public init(day: String) {
        self.day = day
        self.updatedAt = .now
    }
}

@Model
public final class Workout {
    @Attribute(.unique) public var uid: String
    public var start: Date
    public var end: Date
    public var utcOffset: Int
    public var exerciseType: String
    public var name: String
    public var activeSeconds: Int
    public var avgHR: Int?
    public var kcal: Double?
    public var steps: Int?
    public var distanceMeters: Double?
    public var zoneLightSec: Int
    public var zoneModerateSec: Int
    public var zoneVigorousSec: Int
    public var zonePeakSec: Int
    public var source: String
    /// Raw 2 s heart rate from end-5 min to end+3 min, packed as [Int32 secondsFromEnd, UInt8 bpm].
    /// Feeds Heart Rate Recovery (peak HR minus HR 2 min after the end).
    public var hrTail: Data?

    public init(uid: String, start: Date, end: Date, utcOffset: Int, exerciseType: String, name: String,
                activeSeconds: Int, source: DataSourceKind) {
        self.uid = uid
        self.start = start
        self.end = end
        self.utcOffset = utcOffset
        self.exerciseType = exerciseType
        self.name = name
        self.activeSeconds = activeSeconds
        self.zoneLightSec = 0
        self.zoneModerateSec = 0
        self.zoneVigorousSec = 0
        self.zonePeakSec = 0
        self.source = source.rawValue
    }
}

// MARK: - Computed

/// Everything the engines computed for a day. Breakdowns are encoded `ScoreResult`s, so explain screens and
/// widgets read them directly without recomputing.
@Model
public final class DailyScores {
    @Attribute(.unique) public var day: String
    public var engineVersion: Int
    public var computedAt: Date

    public var recovery: Double?
    public var recoveryState: String?
    public var recoveryBreakdown: Data?

    public var sleepScore: Double?
    public var sleepBreakdown: Data?
    public var sleepNeedMinutes: Double?
    /// Sleep debt in minutes PER NIGHT (average shortfall over the last 14 nights); engine version 4 and later.
    public var sleepDebtMinutes: Double?
    public var sleepBankMinutes: Double?
    public var bedtime: Date?

    public var strain: Double?
    public var strainActive: Double?
    public var strainPassive: Double?
    public var targetStrainLow: Double?
    public var targetStrainHigh: Double?
    public var strainBreakdown: Data?

    public var stressAverage: Double?
    /// 288 x 5-minute values (0...100, 255 = masked/no data).
    public var stressCurve: Data?
    public var energyCurve: Data?
    public var energyStart: Double?
    public var energyEnd: Double?

    public var heartRateRecovery: Data?
    public var virtualAge: Double?
    public var virtualAgeBreakdown: Data?

    public init(day: String, engineVersion: Int) {
        self.day = day
        self.engineVersion = engineVersion
        self.computedAt = .now
    }
}

/// Personal baseline for one metric as of one day (EWMA mean + rolling SD). Drives z-scores and the
/// baseline band on trend charts.
@Model
public final class Baseline {
    @Attribute(.unique) public var uid: String
    public var metric: String
    public var day: String
    public var mean: Double
    public var sd: Double
    public var sampleCount: Int
    public var calibrationProgress: Double

    public init(metric: String, day: String, mean: Double, sd: Double, sampleCount: Int, calibrationProgress: Double) {
        self.uid = "\(metric)|\(day)"
        self.metric = metric
        self.day = day
        self.mean = mean
        self.sd = sd
        self.sampleCount = sampleCount
        self.calibrationProgress = calibrationProgress
    }
}

/// Incremental-sync cursor per API data type.
@Model
public final class SyncState {
    @Attribute(.unique) public var dataType: String
    /// Everything before this instant has been fetched at least once.
    public var syncedThrough: Date?
    /// Oldest instant the backfill has reached (goes back to now - 90 days).
    public var backfilledFrom: Date?
    public var lastSuccessAt: Date?
    public var lastAttemptAt: Date?
    public var lastError: String?
    public var consecutiveFailures: Int
    public var lastItemCount: Int

    public init(dataType: String) {
        self.dataType = dataType
        self.consecutiveFailures = 0
        self.lastItemCount = 0
    }
}
