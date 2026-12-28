import Foundation
import ZdraveScoring

enum CivilDayFormat {
    /// Civil "yyyy-MM-dd" of an instant at a given UTC offset (the wearer's local date for that data point).
    static func key(_ date: Date, offset: Int) -> String {
        CivilDay(date, utcOffsetSeconds: offset).description
    }

    static func utc(_ date: Date) -> String { key(date, offset: 0) }
}
