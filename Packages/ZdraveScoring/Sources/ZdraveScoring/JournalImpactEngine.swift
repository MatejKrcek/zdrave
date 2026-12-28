import Foundation

public struct JournalImpact: Codable, Sendable, Equatable {
    public var tagName: String
    public var outcome: String
    /// "bool" -> Cohen's d (with vs. without); "quantity" -> Spearman ρ.
    public var kind: String
    public var effect: Double
    public var meanWith: Double?
    public var meanWithout: Double?
    public var nWith: Int
    public var nWithout: Int
    public var n: Int
    /// "large" / "medium" / "small" / "none"
    public var strength: String
}

/// Which journal tags go together with next-day Recovery / Sleep. Association only - never causation.
///
///     yes/no tag:  Cohen's d = (mean next-day with − mean without) / pooled SD   (≥ 5 days in each group)
///     quantity:    Spearman ρ between the amount and the next-day value           (≥ 10 days)
public enum JournalImpactEngine {
    public static let minDaysOfJournal = 30

    public static func boolImpact(tag: String, outcome: String, entries: [CivilDay: Bool], next: [CivilDay: Double]) -> JournalImpact? {
        var with: [Double] = [], without: [Double] = []
        for (day, flag) in entries {
            guard let v = next[day.adding(days: 1)] else { continue }
            if flag { with.append(v) } else { without.append(v) }
        }
        guard with.count >= 5, without.count >= 5 else { return nil }
        let m1 = with.reduce(0, +) / Double(with.count), m0 = without.reduce(0, +) / Double(without.count)
        let s1 = BaselineEngine.sampleSD(with), s0 = BaselineEngine.sampleSD(without)
        let pooled = (((Double(with.count) - 1) * s1 * s1 + (Double(without.count) - 1) * s0 * s0)
                      / Double(with.count + without.count - 2)).squareRoot()
        let d = pooled > 0 ? (m1 - m0) / pooled : 0
        return JournalImpact(tagName: tag, outcome: outcome, kind: "bool", effect: d, meanWith: m1, meanWithout: m0,
                             nWith: with.count, nWithout: without.count, n: with.count + without.count,
                             strength: label(abs(d), [0.8, 0.5, 0.2]))
    }

    public static func quantityImpact(tag: String, outcome: String, entries: [CivilDay: Double], next: [CivilDay: Double]) -> JournalImpact? {
        let pairs = entries.compactMap { day, q in next[day.adding(days: 1)].map { (q, $0) } }
        guard pairs.count >= 10 else { return nil }
        let rho = pearson(ranks(pairs.map(\.0)), ranks(pairs.map(\.1)))
        return JournalImpact(tagName: tag, outcome: outcome, kind: "quantity", effect: rho, meanWith: nil, meanWithout: nil,
                             nWith: 0, nWithout: 0, n: pairs.count, strength: label(abs(rho), [0.5, 0.3, 0.1]))
    }

    static func label(_ x: Double, _ t: [Double]) -> String {
        x >= t[0] ? "large" : x >= t[1] ? "medium" : x >= t[2] ? "small" : "none"
    }

    static func ranks(_ xs: [Double]) -> [Double] {
        let sorted = xs.enumerated().sorted { $0.element < $1.element }
        var r = [Double](repeating: 0, count: xs.count)
        var i = 0
        while i < sorted.count {
            var j = i
            while j + 1 < sorted.count && sorted[j + 1].element == sorted[i].element { j += 1 }
            let avg = Double(i + j) / 2 + 1
            for k in i...j { r[sorted[k].offset] = avg }
            i = j + 1
        }
        return r
    }

    static func pearson(_ a: [Double], _ b: [Double]) -> Double {
        let n = Double(a.count)
        let ma = a.reduce(0, +) / n, mb = b.reduce(0, +) / n
        var num = 0.0, da = 0.0, db = 0.0
        for i in a.indices { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) * (a[i] - ma); db += (b[i] - mb) * (b[i] - mb) }
        return da > 0 && db > 0 ? num / (da * db).squareRoot() : 0
    }
}
