import Foundation


/// One day's energy balance. `net` is positive in a deficit.
public struct DayEnergy: Equatable {
    public var date: Date
    public var burned: Double
    public var eaten: Double
    public init(date: Date, burned: Double, eaten: Double) {
        self.date = date
        self.burned = burned
        self.eaten = eaten
    }
    /// burned − eaten. Positive = deficit, negative = surplus.
    public var net: Double { burned - eaten }
}

/// Aggregated balance over a set of days.
public struct DeficitSummary: Equatable {
    public var days: Int
    public var totalBurned: Double
    public var totalEaten: Double
    /// Cumulative deficit (+) or surplus (−), in kcal.
    public var netKcal: Double
    public var averageDailyNet: Double
    public var estimatedWeightChangeKg: Double
    public var estimatedFatLossLb: Double
}

public struct RealityCheck: Equatable {
    /// Multiply tracked burn by this to match reality (e.g. 0.88).
    public var trackedBurnScaleFactor: Double
    /// How high the tracked burn appears, in whole percent (e.g. 12).
    public var overestimatePercent: Double
    /// Suggested new daily calorie target.
    public var adjustedDailyTarget: Double
    /// Plain one-sentence summary for the UI.
    public var message: String
}

public enum DeficitZone: String, Equatable { case deficit, maintenance, surplus }

public enum DeficitEngine {

    public static let maxPlausibleDailyNetKcal: Double = 2000

    public static func summarize(days: [DayEnergy]) -> DeficitSummary {
        let totalBurned = days.reduce(0) { $0 + $1.burned }
        let totalEaten = days.reduce(0) { $0 + $1.eaten }
        let net = totalBurned - totalEaten
        let count = days.count
        let estimateCap = Double(count) * maxPlausibleDailyNetKcal
        let estimateNet = min(estimateCap, max(-estimateCap, net))
        return DeficitSummary(
            days: count,
            totalBurned: totalBurned,
            totalEaten: totalEaten,
            netKcal: net,
            averageDailyNet: count > 0 ? net / Double(count) : 0,
            estimatedWeightChangeKg: -estimateNet / 7700,
            estimatedFatLossLb: estimateNet / 3500)
    }

    public static func fatEquivalent(netKcal: Double) -> (pounds: Double, grams: Double) {
        let pounds = netKcal / 3500
        return (pounds, pounds * 453.592)
    }

    public static func projectedEndOfDayBurn(burnSoFar: Double,
                                             typicalFractionElapsedByNow: Double,
                                             typicalDailyBurn: Double) -> Double {
        guard burnSoFar > 0 else { return 0 }
        let fraction = typicalFractionElapsedByNow.isFinite
            ? min(1, max(0.05, typicalFractionElapsedByNow)) : 1
        let raw = burnSoFar / fraction
        guard typicalDailyBurn.isFinite, typicalDailyBurn > 0 else { return raw }
        let cap = max(1.5 * typicalDailyBurn, burnSoFar)
        return min(raw, cap)
    }

    public static func realityCheck(days: [DayEnergy], smoothedWeightChangeKg: Double,
                                    currentCalorieTarget: Double) -> RealityCheck? {
        guard days.count >= 14 else { return nil }

        let predictedDeficit = days.reduce(0) { $0 + $1.net }
        guard predictedDeficit > 0 else { return nil }

        // Losing weight (negative change) means a real deficit happened.
        let actualDeficit = -smoothedWeightChangeKg * 7700
        let divergence = predictedDeficit - actualDeficit
        guard divergence > 0.25 * predictedDeficit else { return nil }

        let totalBurn = days.reduce(0) { $0 + $1.burned }
        guard totalBurn > 0 else { return nil }

        let scale = min(1, max(0.5, (totalBurn - divergence) / totalBurn))
        let overestimatePercent = ((1 - scale) * 100).rounded()
        let lowered = currentCalorieTarget - divergence / Double(days.count)
        let adjustedDailyTarget = (max(1200, lowered) / 10).rounded() * 10
        let message = "Your tracked burn appears ~\(Int(overestimatePercent))% high; "
            + "adjusted target: \(Int(adjustedDailyTarget)) kcal"
        return RealityCheck(trackedBurnScaleFactor: scale,
                            overestimatePercent: overestimatePercent,
                            adjustedDailyTarget: adjustedDailyTarget,
                            message: message)
    }

    public static func deficitColor(net: Double, goal: GoalType) -> DeficitZone {
        let threshold: Double = goal == .maintain ? 150 : 100
        if net > threshold { return .deficit }
        if net < -threshold { return .surplus }
        return .maintenance
    }
}
