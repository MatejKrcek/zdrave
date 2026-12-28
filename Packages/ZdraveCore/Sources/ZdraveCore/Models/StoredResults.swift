import Foundation
import ZdraveScoring

/// Sleep score + sleep need stored together in `DailyScores.sleepBreakdown` (read by the app and the widgets).
public struct SleepBundle: Codable, Sendable {
    public var score: ScoreResult
    public var need: SleepNeedResult

    public init(score: ScoreResult, need: SleepNeedResult) {
        self.score = score
        self.need = need
    }
}

public extension DailyScores {
    var decodedRecovery: ScoreResult? {
        recoveryBreakdown.flatMap { try? JSONDecoder().decode(ScoreResult.self, from: $0) }
    }

    var decodedVirtualAge: VirtualAgeResult? {
        virtualAgeBreakdown.flatMap { try? JSONDecoder().decode(VirtualAgeResult.self, from: $0) }
    }

    var decodedStrain: StrainResult? {
        strainBreakdown.flatMap { try? JSONDecoder().decode(StrainResult.self, from: $0) }
    }

    var decodedStress: StressResult? {
        stressCurve.flatMap { try? JSONDecoder().decode(StressResult.self, from: $0) }
    }

    var decodedEnergy: EnergyResult? {
        energyCurve.flatMap { try? JSONDecoder().decode(EnergyResult.self, from: $0) }
    }

    var decodedSleep: SleepBundle? {
        sleepBreakdown.flatMap { try? JSONDecoder().decode(SleepBundle.self, from: $0) }
    }
}
