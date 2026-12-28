import Foundation

/// A personal baseline for one metric as of one day, computed only from days strictly BEFORE that day.
public struct BaselineStat: Codable, Sendable, Equatable {
    /// Exponentially weighted mean (calendar-aware, span ~30 days).
    public var mean: Double
    /// Sample SD over the last 60 days, floored.
    public var sd: Double
    /// Number of observations in the SD window.
    public var count: Int

    public init(mean: Double, sd: Double, count: Int) {
        self.mean = mean
        self.sd = sd
        self.count = count
    }

    /// Winsorised z-score.
    public func z(_ value: Double, clampTo limit: Double) -> Double {
        guard sd > 0 else { return 0 }
        return min(max((value - mean) / sd, -limit), limit)
    }
}

/// Shared baseline maths for every score.
///
/// mean = Σ wᵢ·xᵢ / Σ wᵢ with wᵢ = (1 − α)^(age in days), α = 2 / (span + 1)
/// sd   = sample SD of xᵢ in the last `sdWindowDays`, never below the metric's floor
public enum BaselineEngine {
    public static func baseline(
        series: [CivilDay: Double],
        asOf day: CivilDay,
        spanDays: Double,
        sdWindowDays: Int,
        sdFloor: Double,
        minSamples: Int
    ) -> BaselineStat? {
        let alpha = 2.0 / (spanDays + 1.0)
        let decay = 1.0 - alpha
        var weightSum = 0.0
        var weighted = 0.0
        var window: [Double] = []
        // Sorted, so the floating-point sum (and every score built on it) is identical on every run;
        // Dictionary order changes per process.
        for (d, x) in series.sorted(by: { $0.key < $1.key }) where d < day && x.isFinite {
            let age = d.days(to: day)
            guard age <= 365 else { continue }
            let w = pow(decay, Double(age))
            weightSum += w
            weighted += w * x
            if age <= sdWindowDays { window.append(x) }
        }
        guard window.count >= minSamples, weightSum > 0 else { return nil }
        let mean = weighted / weightSum
        return BaselineStat(mean: mean, sd: max(sampleSD(window), sdFloor), count: window.count)
    }

    public static func sampleSD(_ xs: [Double]) -> Double {
        guard xs.count > 1 else { return 0 }
        let m = xs.reduce(0, +) / Double(xs.count)
        let v = xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(xs.count - 1)
        return v.squareRoot()
    }

    public static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        let m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }

    /// Linear map of `x` from [lo, hi] to [0, 100], clamped. `lo > hi` inverts the direction.
    public static func scale(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
        guard hi != lo else { return 0 }
        return min(max((x - lo) / (hi - lo), 0), 1) * 100
    }
}
