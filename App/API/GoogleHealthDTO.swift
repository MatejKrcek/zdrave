import Foundation

// Typed shapes for Google Health API v4 responses, verified live on 2026-11-08.
// int64 fields arrive as JSON strings ("67"), doubles as numbers - `FlexInt` accepts both.

struct FlexInt: Decodable, Sendable {
    let value: Int
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i; return }
        if let d = try? c.decode(Double.self) { value = Int(d.rounded()); return }
        let s = try c.decode(String.self)
        guard let i = Int(s) ?? Double(s).map({ Int($0.rounded()) }) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not an integer: \(s)")
        }
        value = i
    }
}

/// Doubles normally arrive as JSON numbers, but Google sends "NaN" (a string) when a value is undefined -
/// e.g. `baselineTemperatureCelsius` before 30 nights exist. Non-finite -> nil.
struct FlexDouble: Decodable, Sendable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d.isFinite ? d : nil; return }
        if let s = try? c.decode(String.self), let d = Double(s), d.isFinite { value = d; return }
        value = nil
    }
}

/// "3600s" / "1620s" / "0.5s" durations.
struct Duration: Decodable, Sendable {
    let seconds: Double
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        seconds = Double(raw.hasSuffix("s") ? String(raw.dropLast()) : raw) ?? 0
    }
}

struct CivilDate: Decodable, Sendable, Hashable {
    let year: Int
    let month: Int
    let day: Int
    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

struct SampleTime: Decodable, Sendable {
    let physicalTime: Date
    let utcOffset: Duration?
    var offsetSeconds: Int { Int(utcOffset?.seconds ?? 0) }
}

struct APIInterval: Decodable, Sendable {
    let startTime: Date
    let endTime: Date
    let startUtcOffset: Duration?
    let endUtcOffset: Duration?
}

struct DataSourceDTO: Decodable, Sendable {
    let platform: String?
    let recordingMethod: String?
}

/// One element of `dataPoints[]`. Exactly one payload field is set, named after the data type in camelCase.
struct DataPointDTO: Decodable, Sendable {
    let name: String?
    let dataPointName: String?
    let dataSource: DataSourceDTO?

    let heartRate: HeartRateDTO?
    let heartRateVariability: HRVDTO?
    let dailyHeartRateVariability: DailyHRVDTO?
    let dailyRestingHeartRate: DailyRHRDTO?
    let dailyHeartRateZones: DailyZonesDTO?
    let dailyOxygenSaturation: DailySpO2DTO?
    let dailyRespiratoryRate: DailyRespDTO?
    let respiratoryRateSleepSummary: RespSummaryDTO?
    let dailySleepTemperatureDerivations: SleepTempDTO?
    let sleep: SleepDTO?
    let steps: StepsDTO?
    let exercise: ExerciseDTO?

    var id: String? { name ?? dataPointName }
}

struct HeartRateDTO: Decodable, Sendable {
    let sampleTime: SampleTime
    let beatsPerMinute: FlexInt
}

struct HRVDTO: Decodable, Sendable {
    struct Meta: Decodable, Sendable { let highFrequencyPower: FlexDouble?; let lowFrequencyPower: FlexDouble? }
    let sampleTime: SampleTime
    let rootMeanSquareOfSuccessiveDifferencesMilliseconds: FlexDouble?
    let metadata: Meta?
}

struct DailyHRVDTO: Decodable, Sendable {
    let date: CivilDate
    let averageHeartRateVariabilityMilliseconds: FlexDouble?
    let deepSleepRootMeanSquareOfSuccessiveDifferencesMilliseconds: FlexDouble?
    let nonRemHeartRateBeatsPerMinute: FlexInt?
    let entropy: FlexDouble?
}

struct DailyRHRDTO: Decodable, Sendable {
    struct Meta: Decodable, Sendable { let calculationMethod: String? }
    let date: CivilDate
    let beatsPerMinute: FlexInt?
    let dailyRestingHeartRateMetadata: Meta?
}

struct DailyZonesDTO: Decodable, Sendable {
    struct Zone: Codable, Sendable {
        let heartRateZoneType: String
        let minBeatsPerMinute: Int
        let maxBeatsPerMinute: Int
        enum CodingKeys: String, CodingKey { case heartRateZoneType, minBeatsPerMinute, maxBeatsPerMinute }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            heartRateZoneType = try c.decode(String.self, forKey: .heartRateZoneType)
            minBeatsPerMinute = try c.decode(FlexInt.self, forKey: .minBeatsPerMinute).value
            maxBeatsPerMinute = try c.decode(FlexInt.self, forKey: .maxBeatsPerMinute).value
        }
    }
    let date: CivilDate
    let heartRateZones: [Zone]?
}

struct DailySpO2DTO: Decodable, Sendable {
    let date: CivilDate
    let averagePercentage: FlexDouble?
    let lowerBoundPercentage: FlexDouble?
    let upperBoundPercentage: FlexDouble?
}

struct DailyRespDTO: Decodable, Sendable {
    let date: CivilDate
    let breathsPerMinute: FlexDouble?
}

struct RespSummaryDTO: Decodable, Sendable {
    struct Stats: Decodable, Sendable { let breathsPerMinute: FlexDouble? }
    let sampleTime: SampleTime
    let fullSleepStats: Stats?
    let deepSleepStats: Stats?
}

struct SleepTempDTO: Decodable, Sendable {
    let date: CivilDate
    let nightlyTemperatureCelsius: FlexDouble?
    let baselineTemperatureCelsius: FlexDouble?
}

struct SleepDTO: Decodable, Sendable {
    struct Stage: Decodable, Sendable {
        let startTime: Date
        let endTime: Date
        let type: String
    }
    struct StageSummary: Decodable, Sendable {
        let type: String
        let minutes: FlexInt?
        let count: FlexInt?
    }
    struct Summary: Decodable, Sendable {
        let minutesInSleepPeriod: FlexInt?
        let minutesAsleep: FlexInt?
        let minutesAwake: FlexInt?
        let minutesToFallAsleep: FlexInt?
        let stagesSummary: [StageSummary]?
    }
    struct Metadata: Decodable, Sendable {
        let mainSleep: Bool?
        let nap: Bool?
    }
    struct ShortAwakening: Decodable, Sendable { let startTime: Date? }

    let interval: APIInterval
    let type: String?
    let stages: [Stage]?
    let summary: Summary?
    let metadata: Metadata?
    let shortAwakenings: [ShortAwakening]?
}

struct StepsDTO: Decodable, Sendable {
    let interval: APIInterval
    let count: FlexInt
}

struct ExerciseDTO: Decodable, Sendable {
    struct Zones: Decodable, Sendable {
        let lightTime: Duration?
        let moderateTime: Duration?
        let vigorousTime: Duration?
        let peakTime: Duration?
    }
    struct Metrics: Decodable, Sendable {
        let caloriesKcal: FlexDouble?
        let distanceMillimeters: FlexDouble?
        let steps: FlexInt?
        let averageHeartRateBeatsPerMinute: FlexInt?
        let heartRateZoneDurations: Zones?
    }
    let interval: APIInterval
    let exerciseType: String?
    let displayName: String?
    let activeDuration: Duration?
    let metricsSummary: Metrics?
}

struct ListResponse: Decodable, Sendable {
    let dataPoints: [DataPointDTO]?
    let nextPageToken: String?
}

struct RollupResponse: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        struct HR: Decodable, Sendable {
            let beatsPerMinuteAvg: FlexDouble?
            let beatsPerMinuteMax: FlexDouble?
            let beatsPerMinuteMin: FlexDouble?
        }
        let startTime: Date
        let endTime: Date
        let heartRate: HR?
    }
    let rollupDataPoints: [Point]?
    let nextPageToken: String?
}

struct IdentityResponse: Decodable, Sendable {
    let healthUserId: String?
    let legacyUserId: String?
}

struct APIErrorResponse: Decodable, Sendable {
    struct Body: Decodable, Sendable { let code: Int?; let message: String?; let status: String? }
    let error: Body
}
