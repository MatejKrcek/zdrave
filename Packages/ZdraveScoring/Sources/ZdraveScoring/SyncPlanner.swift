import Foundation

/// Which Google data types a sync on app open (or in the background) downloads, so a sync only asks for what is
/// missing or may have changed instead of all 12 types every time.
///
/// Zdrave's own choices, not published numbers:
/// - a type that succeeded less than `minInterval` ago is skipped (opening the app twice in a row costs nothing);
/// - a once-a-day value (resting HR, HRV, SpO2, breathing, skin temperature, HR zones) that is already stored for
///   today is refreshed at most every `todayRefresh`, because Fitbit can still revise it;
/// - everything else (sleep, workouts, steps, minute heart rate, overnight HRV) only has the `minInterval` floor.
///   Sleep is deliberately not on the longer rule: a tracker can upload half a night first.
/// - A type that failed or has nothing for today yet is always tried (after the floor).
/// "Sync now" (`force`) downloads everything.
public enum SyncPlanner {
    public static let minInterval: TimeInterval = 15 * 60
    public static let todayRefresh: TimeInterval = 3 * 3600

    /// - Parameters:
    ///   - lastSuccess: when this type last synced without an error; nil = never.
    ///   - hasToday: for once-a-day types, whether today's value is stored; nil for the other types.
    ///   - bypassFloor: fetch even inside `minInterval` (the morning check always asks for sleep).
    public static func shouldFetch(lastSuccess: Date?, hasToday: Bool?, now: Date,
                                   force: Bool = false, bypassFloor: Bool = false) -> Bool {
        if force { return true }
        guard let lastSuccess else { return true }
        let age = now.timeIntervalSince(lastSuccess)
        if age < minInterval { return bypassFloor }
        if hasToday == true { return age >= todayRefresh }
        return true
    }
}
