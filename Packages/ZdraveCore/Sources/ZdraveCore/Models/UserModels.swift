import Foundation
import SwiftData

// User-authored data. Lives in its own store so it can later be synced with CloudKit (one switch), while the
// re-downloadable health data stays local. CloudKit rules apply here: no unique constraints, every property
// has a default or is optional.

@Model
public final class JournalTag {
    public var id: UUID = UUID()
    public var name: String = ""
    /// "bool" or "quantity"
    public var kind: String = "bool"
    public var unit: String?
    public var archived: Bool = false
    public var order: Int = 0

    public init(name: String, kind: String, unit: String? = nil, order: Int = 0) {
        self.name = name
        self.kind = kind
        self.unit = unit
        self.order = order
    }
}

@Model
public final class JournalEntry {
    public var id: UUID = UUID()
    /// Civil day the behaviour happened ("2026-11-08"); compared against the next day's Recovery / Sleep.
    public var day: String = ""
    public var tagId: UUID = UUID()
    public var boolValue: Bool?
    public var quantity: Double?
    public var updatedAt: Date = Date.now

    public init(day: String, tagId: UUID, boolValue: Bool? = nil, quantity: Double? = nil) {
        self.day = day
        self.tagId = tagId
        self.boolValue = boolValue
        self.quantity = quantity
    }
}
