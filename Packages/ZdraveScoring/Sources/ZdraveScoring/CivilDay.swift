import Foundation

/// A calendar date as the wearer lived it ("2026-11-08"), independent of the phone's current time zone.
///
/// Days are derived from each data point's own UTC offset, not from `TimeZone.current`, so travelling
/// Prague <-> London or crossing a DST change never shifts a night or a workout onto the wrong day.
public struct CivilDay: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The civil date of `instant` as seen at `utcOffsetSeconds` east of UTC.
    public init(_ instant: Date, utcOffsetSeconds: Int) {
        let comps = CivilDay.utcCalendar.dateComponents(
            [.year, .month, .day],
            from: instant.addingTimeInterval(TimeInterval(utcOffsetSeconds))
        )
        self.init(year: comps.year!, month: comps.month!, day: comps.day!)
    }

    /// Parses "yyyy-MM-dd". Returns nil for anything else.
    public init?(_ string: String) {
        let parts = string.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Midnight UTC of this civil day. Only meaningful for date arithmetic, not as a real instant.
    public var utcMidnight: Date {
        CivilDay.utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// The real instant this civil day starts at, given the wearer's offset that day.
    public func start(utcOffsetSeconds: Int) -> Date {
        utcMidnight.addingTimeInterval(TimeInterval(-utcOffsetSeconds))
    }

    public func adding(days: Int) -> CivilDay {
        let shifted = CivilDay.utcCalendar.date(byAdding: .day, value: days, to: utcMidnight)!
        return CivilDay(shifted, utcOffsetSeconds: 0)
    }

    /// Whole days from `self` to `other` (positive when `other` is later).
    public func days(to other: CivilDay) -> Int {
        CivilDay.utcCalendar.dateComponents([.day], from: utcMidnight, to: other.utcMidnight).day!
    }

    /// 1 = Sunday ... 7 = Saturday (Gregorian), matching JS `getDay() + 1`.
    public var weekday: Int { CivilDay.utcCalendar.component(.weekday, from: utcMidnight) }
    public var isWeekend: Bool { weekday == 1 || weekday == 7 }

    public static func < (lhs: CivilDay, rhs: CivilDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public static let utcCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    // Codable as the plain "yyyy-MM-dd" string.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let parsed = CivilDay(raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad civil day \(raw)"))
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(description)
    }
}
