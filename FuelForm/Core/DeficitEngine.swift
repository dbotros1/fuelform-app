import Foundation

// MARK: - Deficit / surplus math
//
// Everything here works off reconciled burn numbers (see
// Reconciliation.swift) and logged intake. The engine is deliberately
// plain arithmetic: sums, one projection, and one "reality check" that
// compares what the trackers predicted against what the scale actually
// did, so a systematically optimistic wearable cannot quietly stall a
// cut for months.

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
    /// −(capped net) / 7700, so a deficit yields a NEGATIVE change (a
    /// loss). 7700 kcal ≈ 1 kg of body mass — an approximation, used
    /// for direction and rough magnitude only. The net feeding this
    /// estimate is sanity-capped per day (see
    /// DeficitEngine.maxPlausibleDailyNetKcal).
    public var estimatedWeightChangeKg: Double
    /// (capped net) / 3500 (positive when in deficit). 3500 kcal ≈
    /// 1 lb of fat is the classic rule of thumb; the UI labels this
    /// an estimate. Same per-day sanity cap as
    /// estimatedWeightChangeKg.
    public var estimatedFatLossLb: Double
}

/// The result of comparing tracked deficit against measured weight
/// change. Produced only when the trackers look meaningfully optimistic
/// during a sustained deficit (see `realityCheck`).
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

/// Balance zones for coloring a day or period. The names describe the
/// ENERGY BALANCE itself, not goal progress: `.deficit` always means
/// burned noticeably more than eaten, `.surplus` the reverse — even for
/// a gain goal, where a surplus is the aim. Keeping one meaning per
/// name lets the same colors be reused on every screen.
public enum DeficitZone: String, Equatable { case deficit, maintenance, surplus }

public enum DeficitEngine {

    /// Per-day sanity cap for the derived body-mass estimates: one
    /// day can contribute at most this much net (in either direction)
    /// to a fat/weight-change estimate. 2,000 kcal of net in a day is
    /// already an extreme outlier; anything beyond it is a data
    /// problem, not physiology.
    public static let maxPlausibleDailyNetKcal: Double = 2000

    /// Straightforward sums over the given days. Empty input yields an
    /// all-zero summary (no division by zero, no NaN).
    ///
    /// netKcal and averageDailyNet always report the true sums. The
    /// derived estimates (estimatedFatLossLb, estimatedWeightChangeKg)
    /// are computed from the net clamped to ±days ×
    /// maxPlausibleDailyNetKcal, so a short or partial period can
    /// never extrapolate to a physiologically impossible fat change.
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

    /// The body-fat equivalent of an energy balance, at the
    /// standard 3,500 kcal per pound of body fat. Sign follows the
    /// balance: a positive net (deficit) returns positive fat lost,
    /// a negative net (surplus) returns negative values — callers
    /// take the absolute value and word the direction themselves.
    /// Grams are the same quantity at 453.592 g per pound, so the
    /// two units can never disagree.
    public static func fatEquivalent(netKcal: Double) -> (pounds: Double, grams: Double) {
        let pounds = netKcal / 3500
        return (pounds, pounds * 453.592)
    }

    /// Projects the full-day burn: the burn already recorded plus
    /// a typical remainder for the part of the day still to come —
    /// `burnSoFar + typicalDailyBurn × (1 − fractionElapsed)`.
    ///
    /// This formula replaces the old extrapolate-then-cap one
    /// (audit fix, build 31). The old projection divided the burn
    /// so far by the elapsed fraction and capped the result at
    /// 1.5× the typical day; once the raw value passed the cap,
    /// the projection sat pinned at the cap and stopped responding
    /// to the real burn entirely — the build 30 check 08 recording
    /// shows "Projected day: +2334 kcal" unchanged while the mock
    /// WHOOP burn moved the deficit from 887 to 1510. The new
    /// projection moves one-for-one with the measured burn, which
    /// is what the label promises, and it can never project less
    /// than the burn already recorded.
    ///
    /// The D5 sanity concern (Dec 3, 2026; audit A34) still holds,
    /// with no cap needed: the additive form is self-bounding. The
    /// most it can ever project is the burn so far plus one full
    /// typical day, so the same 1,200 kcal at 5 AM that once
    /// extrapolated to 24,000 now projects to itself plus a typical
    /// remainder (≈3,670). A cap was tried first and removed the
    /// same day: on a genuinely huge day (burn already past twice
    /// the typical day) it dragged the projection back down to the
    /// burn so far, pretending the rest of the day would burn
    /// nothing. The fraction is clamped to 0.05...1; a zero burn
    /// so far projects zero. A non-positive or non-finite
    /// `typicalDailyBurn` means "no history to anchor to" and
    /// falls back to the raw extrapolation; the app always passes
    /// an anchor (trailing WHOOP average, TDEE estimate before any
    /// history).
    ///
    /// Because the remainder does not depend on `burnSoFar`, a
    /// WHOOP day-total change (for example 2,477 → 3,100 kcal)
    /// moves the projection by exactly the same delta. Non-finite
    /// or non-positive burns project 0; a non-finite result falls
    /// back to the burn already recorded so the day never
    /// projects less than what the tracker has already counted.
    public static func projectedEndOfDayBurn(burnSoFar: Double,
                                             typicalFractionElapsedByNow: Double,
                                             typicalDailyBurn: Double) -> Double {
        guard burnSoFar.isFinite, burnSoFar > 0 else { return 0 }
        let fraction = typicalFractionElapsedByNow.isFinite
            ? min(1, max(0.05, typicalFractionElapsedByNow)) : 1
        guard typicalDailyBurn.isFinite, typicalDailyBurn > 0 else {
            let raw = burnSoFar / fraction
            return raw.isFinite ? max(burnSoFar, raw) : burnSoFar
        }
        let projected = burnSoFar + typicalDailyBurn * (1 - fraction)
        guard projected.isFinite else { return burnSoFar }
        return max(burnSoFar, projected)
    }

    /// Compares the tracked deficit with the deficit implied by the
    /// (smoothed) scale trend. Returns nil unless there is something
    /// worth correcting:
    ///  - fewer than 14 days of data — too noisy to judge;
    ///  - no tracked deficit (predictedDeficit <= 0) — the correction
    ///    only addresses overestimated burn DURING a deficit;
    ///  - the gap between predicted and actual is at most 25% of the
    ///    predicted deficit — trackers and scale agree well enough.
    ///
    /// When it does fire, the whole divergence is attributed to burn
    /// overestimation (intake logging is the user's own record; burn is
    /// the device estimate), giving a scale factor for tracked burn and
    /// a calorie target lowered by the average daily divergence,
    /// floored at 1200 kcal and rounded to the nearest 10.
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

    /// Classifies a net balance for display. Thresholds: ±100 kcal for
    /// lose / recomp / gain, ±150 kcal for maintain (a wider "close
    /// enough" band, since maintenance is the goal itself there).
    /// Gain intentionally uses the same balance semantics as lose —
    /// see the note on `DeficitZone`.
    public static func deficitColor(net: Double, goal: GoalType) -> DeficitZone {
        let threshold: Double = goal == .maintain ? 150 : 100
        if net > threshold { return .deficit }
        if net < -threshold { return .surplus }
        return .maintenance
    }
}

// MARK: - Monthly averages

/// One calendar month of averages. Every average is per day that has
/// real data: macros over days with food logged, net over days in the
/// energy series (food logged, with measured or estimated burn).
public struct MonthAverages: Equatable, Identifiable {
    public var monthStart: Date
    public var id: Date { monthStart }
    public var foodDays: Int
    public var energyDays: Int
    /// burned − eaten per day. Positive = deficit. Nil without energy days.
    public var averageDailyNet: Double?
    public var averageCalories: Double
    public var averageProtein: Double
    public var averageCarbs: Double
    public var averageFat: Double
}

public extension DeficitEngine {
    /// Groups days by calendar month, newest month first. `food` is
    /// one (day, calories, protein, carbs, fat) row per logged food
    /// entry; days are bucketed by their day start.
    static func monthlyAverages(
        energy: [DayEnergy],
        food: [(day: Date, calories: Double, protein: Double, carbs: Double, fat: Double)],
        calendar: Calendar = .current) -> [MonthAverages] {
        func month(_ d: Date) -> Date {
            calendar.date(from: calendar.dateComponents([.year, .month], from: d)) ?? d
        }
        // Totals per day first, so a day with ten entries counts once.
        var perDay: [Date: (c: Double, p: Double, cb: Double, f: Double)] = [:]
        for row in food {
            let d = calendar.startOfDay(for: row.day)
            let cur = perDay[d] ?? (0, 0, 0, 0)
            perDay[d] = (cur.c + row.calories, cur.p + row.protein, cur.cb + row.carbs, cur.f + row.fat)
        }
        let foodByMonth = Dictionary(grouping: perDay, by: { month($0.key) })
        let energyByMonth = Dictionary(grouping: energy, by: { month($0.date) })
        let months = Set(foodByMonth.keys).union(energyByMonth.keys)
        return months.sorted(by: >).map { m in
            let days = foodByMonth[m]?.map(\.value) ?? []
            let n = Double(max(days.count, 1))
            let e = energyByMonth[m] ?? []
            return MonthAverages(
                monthStart: m,
                foodDays: days.count,
                energyDays: e.count,
                averageDailyNet: e.isEmpty ? nil : summarize(days: e).averageDailyNet,
                averageCalories: days.reduce(0) { $0 + $1.c } / n,
                averageProtein: days.reduce(0) { $0 + $1.p } / n,
                averageCarbs: days.reduce(0) { $0 + $1.cb } / n,
                averageFat: days.reduce(0) { $0 + $1.f } / n)
        }
    }
}
