import Foundation


/// Which device (or blend) is trusted for the day's burn.
public enum BurnSourceMode: String, CaseIterable, Codable {
    case whoop, watch, smartBlend
    public var displayName: String {
        switch self {
        case .whoop: return "WHOOP"
        case .watch: return "Apple Watch"
        case .smartBlend: return "Smart Blend"
        }
    }
}

/// Everything reconciliation needs for one day. All values are kcal.
public struct BurnInputs: Equatable {
    /// WHOOP cycle day total (already converted from kJ). Nil when WHOOP
    /// has no data for the day.
    public var whoopTotalKcal: Double? = nil
    /// 0...1, how much of the day WHOOP was worn.
    public var whoopCoverageFraction: Double = 0
    /// HealthKit active energy total across ALL sources (including WHOOP).
    public var watchActiveKcal: Double = 0
    /// HealthKit basal energy total across ALL sources (including WHOOP).
    public var watchRestingKcal: Double = 0
    public var healthWhoopActiveKcal: Double = 0
    /// Portion of `watchRestingKcal` sourced from WHOOP.
    public var healthWhoopRestingKcal: Double = 0
    /// Estimated burn of manual workouts with NO whoop/watch match.
    public var manualUnmatchedKcal: Double = 0
    /// BMR-based estimate, used to split WHOOP totals into active/resting.
    public var estimatedRestingKcal: Double = 0

    public init(whoopTotalKcal: Double? = nil,
                whoopCoverageFraction: Double = 0,
                watchActiveKcal: Double = 0,
                watchRestingKcal: Double = 0,
                healthWhoopActiveKcal: Double = 0,
                healthWhoopRestingKcal: Double = 0,
                manualUnmatchedKcal: Double = 0,
                estimatedRestingKcal: Double = 0) {
        self.whoopTotalKcal = whoopTotalKcal
        self.whoopCoverageFraction = whoopCoverageFraction
        self.watchActiveKcal = watchActiveKcal
        self.watchRestingKcal = watchRestingKcal
        self.healthWhoopActiveKcal = healthWhoopActiveKcal
        self.healthWhoopRestingKcal = healthWhoopRestingKcal
        self.manualUnmatchedKcal = manualUnmatchedKcal
        self.estimatedRestingKcal = estimatedRestingKcal
    }
}

/// One line of the "where did this number come from" breakdown shown in
/// the UI. The lines of a result always sum to its `totalKcal`.
public struct BurnBreakdownLine: Equatable {
    public var label: String
    public var kcal: Double
    public init(label: String, kcal: Double) {
        self.label = label
        self.kcal = kcal
    }
}

/// The reconciled burn for one day.
public struct BurnResult: Equatable {
    public var totalKcal: Double
    public var activeKcal: Double
    public var restingKcal: Double
    /// Human-readable provenance, e.g. "Smart Blend · WHOOP + Watch".
    public var sourceLabel: String
    public var breakdown: [BurnBreakdownLine]

    public init(totalKcal: Double, activeKcal: Double, restingKcal: Double,
                sourceLabel: String, breakdown: [BurnBreakdownLine]) {
        self.totalKcal = totalKcal
        self.activeKcal = activeKcal
        self.restingKcal = restingKcal
        self.sourceLabel = sourceLabel
        self.breakdown = breakdown
    }
}

public enum Reconciliation {

    /// WHOOP reports energy in kilojoules; 1 kcal = 4.184 kJ exactly.
    public static func kilojoulesToKcal(_ kj: Double) -> Double {
        guard kj.isFinite else { return 0 }
        return kj / 4.184
    }

    public static func dailyBurn(_ inputs: BurnInputs, mode: BurnSourceMode,
                                 conservativeFraction: Double) -> BurnResult {
        // Net Watch values first: WHOOP-sourced HealthKit samples are
        // never counted on top of WHOOP's own numbers.
        let netActive = max(0, clean(inputs.watchActiveKcal) - clean(inputs.healthWhoopActiveKcal))
        let netResting = max(0, clean(inputs.watchRestingKcal) - clean(inputs.healthWhoopRestingKcal))
        let manual = clean(inputs.manualUnmatchedKcal)
        let estimatedResting = clean(inputs.estimatedRestingKcal)
        let coverage = inputs.whoopCoverageFraction.isFinite
            ? min(1, max(0, inputs.whoopCoverageFraction)) : 0
        let whoopTotal = inputs.whoopTotalKcal.map { clean($0) }
        let fraction = clampedFraction(conservativeFraction)

        var resting: Double = 0
        var active: Double = 0
        var sourceLabel = ""
        var breakdown: [BurnBreakdownLine] = []

        // Plain Watch math, shared by .watch mode and by the fallbacks
        // used when WHOOP data is missing.
        func useWatchMath(_ label: String) {
            resting = netResting
            active = netActive + manual
            sourceLabel = label
            breakdown = [
                BurnBreakdownLine(label: "Apple Watch active", kcal: netActive),
                BurnBreakdownLine(label: "Apple Watch resting", kcal: netResting),
            ]
            if manual > 0 {
                breakdown.append(BurnBreakdownLine(label: "Manual workouts (unmatched)", kcal: manual))
            }
        }

        func useWhoopTotal(_ total: Double, label: String) {
            let includeManual = coverage < 0.5
            let combined = total + (includeManual ? manual : 0)
            resting = min(estimatedResting, combined)
            active = combined - resting
            sourceLabel = label
            breakdown = [BurnBreakdownLine(label: "WHOOP total", kcal: total)]
            if includeManual && manual > 0 {
                breakdown.append(BurnBreakdownLine(label: "Manual workouts (unmatched)", kcal: manual))
            }
        }

        switch mode {
        case .watch:
            useWatchMath("Apple Watch")

        case .whoop:
            if let total = whoopTotal, coverage > 0 {
                useWhoopTotal(total, label: "WHOOP")
            } else {
                // No WHOOP data at all — or a total reported with
                // zero coverage, which is a stale cycle (D4, Dec 3,
                // 2026; audit A32): treat it as missing, exactly as
                // Smart Blend does, and fall back to the Watch rather
                // than trusting it over a full Watch day or reporting
                // a zero-burn day.
                useWatchMath("Apple Watch (WHOOP unavailable)")
            }

        case .smartBlend:
            if let total = whoopTotal, coverage >= 0.9 {
                // Worn essentially all day: trust WHOOP alone. The
                // Watch numbers describe the same day and are ignored.
                useWhoopTotal(total, label: "Smart Blend · WHOOP")
            } else if let total = whoopTotal, coverage > 0 {
                let gap = 1 - coverage
                let watchGap = (netActive + netResting) * gap
                let manualGap = manual * gap
                let combined = total + watchGap + manualGap
                // Resting split: the BMR estimate prorated to the worn
                // share, plus the Watch's resting burn for the gap.
                resting = min(combined, estimatedResting * coverage + netResting * gap)
                active = combined - resting
                sourceLabel = "Smart Blend · WHOOP + Watch"
                breakdown = [BurnBreakdownLine(label: "WHOOP total", kcal: total)]
                if watchGap > 0 {
                    breakdown.append(BurnBreakdownLine(label: "Apple Watch gap fill", kcal: watchGap))
                }
                if manualGap > 0 {
                    breakdown.append(BurnBreakdownLine(label: "Manual workouts (gap share)", kcal: manualGap))
                }
            } else {
                useWatchMath("Smart Blend · Apple Watch")
            }
        }

        // Conservative adjustment, applied AFTER source selection and
        // to the active portion only.
        var total = resting + active
        if fraction < 1 {
            let adjustedActive = active * fraction
            breakdown.append(BurnBreakdownLine(label: "Conservative adjustment",
                                               kcal: adjustedActive - active))
            active = adjustedActive
            total = resting + active
        }

        // Final safety: no negative or non-finite output, ever.
        return BurnResult(totalKcal: nonNegative(total),
                          activeKcal: nonNegative(active),
                          restingKcal: nonNegative(resting),
                          sourceLabel: sourceLabel,
                          breakdown: breakdown)
    }

    // MARK: - Helpers

    /// Negative or non-finite inputs are treated as "no data" (0).
    private static func clean(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    private static func nonNegative(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    /// Clamps to (0, 1]. A non-finite fraction means "off" (1).
    private static func clampedFraction(_ raw: Double) -> Double {
        guard raw.isFinite else { return 1 }
        return min(1, max(raw, 0.0001))
    }
}
