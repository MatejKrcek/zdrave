import Foundation

/// The single shape every engine returns. The "How it's calculated" screen, the widgets and the optional
/// OpenAI explainer all render from this, so a score can never be shown without its reasoning.
public struct ScoreResult: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        /// A real number, computed from enough inputs.
        case ok
        /// Not enough personal history yet (e.g. Recovery before 4 nights). Shown gray, never as a fake number.
        case calibrating
        /// Inputs for this day are missing or too sparse to score.
        case insufficientData
    }

    public enum Band: String, Codable, Sendable {
        case high, medium, low, neutral
    }

    public var metric: String
    public var value: Double?
    public var state: State
    public var band: Band
    /// Human-readable formula, e.g. "Recovery = 1 + 99 / (1 + e^-(1.25·S + 0.47))".
    public var formula: String
    public var terms: [Term]
    /// 0...1 while calibrating (e.g. 2 of 4 nights = 0.5); 1 when fully personalised.
    public var calibrationProgress: Double
    public var notes: [String]

    public init(metric: String, value: Double?, state: State, band: Band, formula: String,
                terms: [Term], calibrationProgress: Double = 1, notes: [String] = []) {
        self.metric = metric
        self.value = value
        self.state = state
        self.band = band
        self.formula = formula
        self.terms = terms
        self.calibrationProgress = calibrationProgress
        self.notes = notes
    }

    /// Inputs that contributed vs. inputs that were missing, for the "used / missing" line on every score screen.
    public var usedInputs: [String] { terms.filter { $0.missingReason == nil }.map(\.name) }
    public var missingInputs: [String] { terms.filter { $0.missingReason != nil }.map(\.name) }
}

/// One variable in a score's formula, with everything needed to explain its effect in plain language.
public struct Term: Codable, Sendable, Equatable {
    public var key: String
    public var name: String
    public var value: Double?
    public var unit: String
    public var baseline: Double?
    public var sd: Double?
    public var z: Double?
    /// Weight after renormalising over the inputs that were present.
    public var weight: Double
    /// Signed effect on the final score, in the score's own units (e.g. +6.2 Recovery points).
    public var points: Double
    /// True when a higher raw value is worse (resting HR, respiratory rate, temperature).
    public var inverted: Bool
    public var missingReason: String?

    public init(key: String, name: String, value: Double?, unit: String, baseline: Double? = nil,
                sd: Double? = nil, z: Double? = nil, weight: Double, points: Double,
                inverted: Bool = false, missingReason: String? = nil) {
        self.key = key
        self.name = name
        self.value = value
        self.unit = unit
        self.baseline = baseline
        self.sd = sd
        self.z = z
        self.weight = weight
        self.points = points
        self.inverted = inverted
        self.missingReason = missingReason
    }
}
