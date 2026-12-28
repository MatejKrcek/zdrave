import Foundation
import SwiftData

/// Builds the one ModelContainer shared by the app (read/write) and the widgets (read-only), stored in the
/// App Group container. Two configurations:
/// - `health`: everything re-downloadable from Google / HealthKit. Local only, unique keys for upserts.
/// - `user`: journal. CloudKit-ready (no unique constraints); CloudKit stays off until switched on.
public enum ZdraveStore {
    public static let healthModels: [any PersistentModel.Type] = [
        MinuteHeartRate.self, MinuteSteps.self, HRVSample.self,
        SleepSession.self, SleepStage.self, DailyVitals.self, Workout.self,
        DailyScores.self, Baseline.self, SyncState.self,
    ]
    public static let userModels: [any PersistentModel.Type] = [JournalTag.self, JournalEntry.self]

    public static let fallbackAppGroupID = "group.com.matejkrcek.Zdrave"

    /// App Group ID from Info.plist (`ZDAppGroupID`, set from Config/Shared.xcconfig).
    public static var appGroupID: String {
        (Bundle.main.object(forInfoDictionaryKey: "ZDAppGroupID") as? String) ?? fallbackAppGroupID
    }

    /// `<App Group>/Library/Application Support/Zdrave`, or the app's own Application Support when the
    /// group container is unavailable (unsigned builds, tests).
    public static func storeDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appending(path: "Library/Application Support", directoryHint: .isDirectory)
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appending(path: "Zdrave", directoryHint: .isDirectory)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// - Parameters:
    ///   - readOnly: widgets open the store with saving disabled; only the app writes.
    ///   - inMemory: tests and previews.
    public static func makeContainer(readOnly: Bool = false, inMemory: Bool = false) throws -> ModelContainer {
        let healthSchema = Schema(healthModels)
        let userSchema = Schema(userModels)
        let health: ModelConfiguration
        let user: ModelConfiguration
        if inMemory {
            health = ModelConfiguration("health", schema: healthSchema, isStoredInMemoryOnly: true,
                                        allowsSave: !readOnly, cloudKitDatabase: .none)
            user = ModelConfiguration("user", schema: userSchema, isStoredInMemoryOnly: true,
                                      allowsSave: !readOnly, cloudKitDatabase: .none)
        } else {
            let dir = storeDirectory()
            health = ModelConfiguration("health", schema: healthSchema, url: dir.appending(path: "health.store"),
                                        allowsSave: !readOnly, cloudKitDatabase: .none)
            user = ModelConfiguration("user", schema: userSchema, url: dir.appending(path: "user.store"),
                                      allowsSave: !readOnly, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: Schema(healthModels + userModels), configurations: health, user)
    }
}
