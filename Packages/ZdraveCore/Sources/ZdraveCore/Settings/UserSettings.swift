import Foundation
import ZdraveScoring

/// User settings, stored as one JSON blob in the App Group's UserDefaults so the widgets can read units etc.
public struct UserSettings: Codable, Sendable, Equatable {
    public enum ZoneMethod: String, Codable, Sendable, CaseIterable {
        case percentMaxHR, heartRateReserve, lactateThreshold, custom
    }
    public enum Sex: String, Codable, Sendable { case male = "M", female = "F" }
    public enum Units: String, Codable, Sendable { case metric, imperial }

    public var zoneMethod: ZoneMethod = .heartRateReserve
    public var maxHR: Int?
    public var lactateThresholdHR: Int?
    /// Lower bounds of zones 1-5 (bpm) for the custom method. Prefilled from Fitbit's own zones.
    public var customZoneLowerBounds: [Int]?
    /// Nightly sleep goal; nil = the National Sleep Foundation's recommended midpoint for the age (8 h for adults).
    public var sleepGoalMinutes: Int?
    /// Most sleep debt to add to one night's need; nil = the default (30 min). Optional so older saved settings decode.
    public var sleepCatchUpMinutes: Int?
    /// Planned wake time as minutes after midnight; nil = median of recent weekday wakes.
    public var wakeTimeMinutes: Int?
    public var units: Units = .metric
    public var birthDate: String?
    public var sex: Sex?
    public var heightCm: Double?
    public var useHealthKit: Bool = true
    /// The user chose to use Zdrave without Google for now (Apple Health only).
    public var appleHealthOnly: Bool = false
    /// Fitbit Air doesn't measure VO2max; enter a lab / watch value to unlock that Virtual Age metric.
    public var vo2maxManual: Double?
    public var leanMassManualKg: Double?
    public var openAIModel: String = "gpt-5-mini"
    /// Which notifications to send and when; nil = the defaults. Optional so older saved settings decode.
    public var notifications: NotificationSettings?

    /// `notifications` with the defaults filled in.
    public var notify: NotificationSettings {
        get { notifications ?? NotificationSettings() }
        set { notifications = newValue }
    }

    public init() {}

    static let key = "zdrave.settings.v1"

    public static func load(from defaults: UserDefaults = ZdraveDefaults.shared) -> UserSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(UserSettings.self, from: data) else { return UserSettings() }
        return decoded
    }

    public func save(to defaults: UserDefaults = ZdraveDefaults.shared) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

public enum ZdraveDefaults {
    /// App Group defaults, so the app and widgets see the same settings.
    public static var shared: UserDefaults {
        UserDefaults(suiteName: ZdraveStore.appGroupID) ?? .standard
    }
}
