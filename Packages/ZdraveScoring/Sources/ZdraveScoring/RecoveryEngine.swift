import Foundation

/// Overnight vitals for one wake day (the night that ENDED on that civil day).
public struct NightVitals: Codable, Sendable, Equatable {
    public var hrvMs: Double?
    public var restingHR: Double?
    public var respRate: Double?
    public var skinTempC: Double?
    public var spo2: Double?

    public init(hrvMs: Double? = nil, restingHR: Double? = nil, respRate: Double? = nil,
                skinTempC: Double? = nil, spo2: Double? = nil) {
        self.hrvMs = hrvMs
        self.restingHR = restingHR
        self.respRate = respRate
        self.skinTempC = skinTempC
        self.spo2 = spo2
    }
}

/// Recovery 1-100.
///
/// Each input is z-scored against the personal baseline (HRV as ln(RMSSD)). Resting HR, respiratory rate and
/// temperature are inverted (higher = worse); temperature only penalises elevation. The weighted mean of the
/// available z-scores (weights renormalised) goes through a logistic curve that puts the personal average at ~62:
///
///     S = Σ wᵢ·zᵢ / Σ wᵢ
///     Recovery = 1 + 99 / (1 + e^-(k·S + b))
public enum RecoveryEngine {
    public static let metric = "recovery"

    struct Input {
        let key: String
        let name: String
        let unit: String
        let value: Double?
        let transform: (Double) -> Double
        let direction: Direction
    }

    enum Direction { case higherIsBetter, lowerIsBetter, onlyElevationHurts }

    public static func score(day: CivilDay, history: [CivilDay: NightVitals], config: ScoringConfig) -> ScoreResult {
        let rc = config.recovery
        let bc = config.baseline
        let tonight = history[day] ?? NightVitals()

        let inputs: [Input] = [
            Input(key: "hrv", name: "Heart rate variability", unit: "ms", value: tonight.hrvMs,
                  transform: { log($0) }, direction: .higherIsBetter),
            Input(key: "rhr", name: "Resting heart rate", unit: "bpm", value: tonight.restingHR,
                  transform: { $0 }, direction: .lowerIsBetter),
            Input(key: "respRate", name: "Respiratory rate", unit: "br/min", value: tonight.respRate,
                  transform: { $0 }, direction: .lowerIsBetter),
            Input(key: "temperature", name: "Skin temperature", unit: "°C", value: tonight.skinTempC,
                  transform: { $0 }, direction: .onlyElevationHurts),
            Input(key: "spo2", name: "Blood oxygen (SpO₂)", unit: "%", value: tonight.spo2,
                  transform: { $0 }, direction: .higherIsBetter),
        ]

        // Calibration: how many earlier nights have HRV (the anchor input).
        let priorHRVNights = history.filter { $0.key < day && $0.value.hrvMs != nil }.count
        let calibration = min(Double(priorHRVNights) / Double(bc.minNightsForRecovery), 1)

        var terms: [Term] = []
        var present: [(weight: Double, z: Double, index: Int)] = []
        for input in inputs {
            let weight = rc.weights[input.key] ?? 0
            let series = history.compactMapValues { v -> Double? in
                guard let raw = Self.value(of: input.key, in: v), raw > 0 || input.key == "temperature" else { return nil }
                return input.transform(raw)
            }
            guard let raw = input.value else {
                terms.append(Term(key: input.key, name: input.name, value: nil, unit: input.unit, weight: weight, points: 0,
                                  inverted: input.direction != .higherIsBetter, missingReason: "No data for this night"))
                continue
            }
            guard let base = BaselineEngine.baseline(series: series, asOf: day, spanDays: bc.ewmaSpanDays,
                                                     sdWindowDays: bc.sdWindowDays,
                                                     sdFloor: bc.sdFloor[input.key] ?? 0.01,
                                                     minSamples: bc.minSamples) else {
                terms.append(Term(key: input.key, name: input.name, value: raw, unit: input.unit, weight: weight, points: 0,
                                  inverted: input.direction != .higherIsBetter,
                                  missingReason: "Baseline still calibrating (needs \(bc.minSamples) nights)"))
                continue
            }
            let rawZ = base.z(input.transform(raw), clampTo: bc.winsorizeZ)
            let z: Double = switch input.direction {
            case .higherIsBetter: rawZ
            case .lowerIsBetter: -rawZ
            case .onlyElevationHurts: -max(rawZ, 0)
            }
            // Report the baseline in display units (HRV back from ln-space).
            let displayBaseline = input.key == "hrv" ? exp(base.mean) : base.mean
            let displaySD = input.key == "hrv" ? exp(base.mean) * base.sd : base.sd
            present.append((weight, z, terms.count))
            terms.append(Term(key: input.key, name: input.name, value: raw, unit: input.unit, baseline: displayBaseline,
                              sd: displaySD, z: z, weight: weight, points: 0,
                              inverted: input.direction != .higherIsBetter))
        }

        let available = present.reduce(0) { $0 + $1.weight }
        let formula = "Recovery = 1 + 99 / (1 + e^-(\(fmt(rc.logisticK))·S + \(fmt(rc.logisticB)))),  S = Σ wᵢ·zᵢ / Σ wᵢ"

        if priorHRVNights < bc.minNightsForRecovery {
            return ScoreResult(metric: metric, value: nil, state: .calibrating, band: .neutral, formula: formula,
                               terms: terms, calibrationProgress: calibration,
                               notes: ["Recovery needs \(bc.minNightsForRecovery) nights of HRV before it can be personal. \(priorHRVNights) so far."])
        }
        guard available >= rc.minAvailableWeight else {
            return ScoreResult(metric: metric, value: nil, state: .insufficientData, band: .neutral, formula: formula,
                               terms: terms, calibrationProgress: calibration,
                               notes: ["Not enough overnight inputs (HRV is required). Inputs present cover \(Int(available * 100))% of the weight."])
        }

        let s = present.reduce(0) { $0 + $1.weight * $1.z } / available
        let value = logistic(s, k: rc.logisticK, b: rc.logisticB)
        let average = logistic(0, k: rc.logisticK, b: rc.logisticB)

        // Attribute (value − average) to inputs in proportion to wᵢ·zᵢ, so the points add up exactly.
        let contributions = present.map { $0.weight / available * $0.z }
        let total = contributions.reduce(0, +)
        for (i, item) in present.enumerated() {
            terms[item.index].weight = item.weight / available
            terms[item.index].points = abs(total) > 1e-6
                ? (value - average) * contributions[i] / total
                : contributions[i] * rc.logisticK * 99 * sigmoidSlope(rc.logisticB)
        }

        let band: ScoreResult.Band = value >= rc.bands.high ? .high : value >= rc.bands.medium ? .medium : .low
        return ScoreResult(metric: metric, value: value, state: .ok, band: band, formula: formula, terms: terms,
                           calibrationProgress: calibration,
                           notes: ["Your personal average maps to \(Int(average.rounded())). S = \(fmt(s))."])
    }

    static func value(of key: String, in v: NightVitals) -> Double? {
        switch key {
        case "hrv": v.hrvMs
        case "rhr": v.restingHR
        case "respRate": v.respRate
        case "temperature": v.skinTempC
        case "spo2": v.spo2
        default: nil
        }
    }

    public static func logistic(_ s: Double, k: Double, b: Double) -> Double {
        1 + 99 / (1 + exp(-(k * s + b)))
    }

    static func sigmoidSlope(_ x: Double) -> Double {
        let e = exp(-x)
        return e / ((1 + e) * (1 + e))
    }
}

func fmt(_ x: Double, _ digits: Int = 2) -> String {
    String(format: "%.\(digits)f", x)
}
