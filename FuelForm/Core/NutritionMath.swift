import Foundation

/// Calorie and macro math: BMR, TDEE, daily targets, adaptive target
/// adjustments, and recipe scaling. All pure functions.
public enum NutritionMath {

    // MARK: - BMR / TDEE

    /// Mifflin-St Jeor basal metabolic rate (kcal/day).
    /// Male:   10*kg + 6.25*cm - 5*age + 5
    /// Female: 10*kg + 6.25*cm - 5*age - 161
    public static func bmr(sex: SexType, weightKg: Double, heightCm: Double, age: Int) -> Double {
        let base = 10 * weightKg + 6.25 * heightCm - 5 * Double(age)
        switch sex {
        case .male:
            return base + 5
        case .female:
            return base - 161
        }
    }

    /// Standard activity multipliers applied to BMR.
    public static func activityMultiplier(_ level: ActivityLevel) -> Double {
        switch level {
        case .sedentary: return 1.2
        case .light: return 1.375
        case .moderate: return 1.55
        case .active: return 1.725
        case .athlete: return 1.9
        }
    }

    /// Total daily energy expenditure (kcal/day).
    public static func tdee(bmr: Double, level: ActivityLevel) -> Double {
        return bmr * activityMultiplier(level)
    }

    // MARK: - Daily targets

    /// Daily calorie and macro targets for a goal.
    ///
    /// - Calorie change: `rateKgPerWeek * 7700 / 7` kcal/day, subtracted for
    ///   losing, added for gaining, zero for maintain and recomp.
    /// - Protein: 2.2 g/kg for lose/recomp, 1.8 for maintain, 2.0 for gain.
    /// - Fat: 25% of target calories. Carbs: whatever calories remain.
    /// - Calories are never set below 1200.
    public static func dailyTargets(
        tdee: Double,
        goal: GoalType,
        rateKgPerWeek: Double,
        weightKg: Double
    ) -> (calories: Double, protein: Double, carbs: Double, fat: Double) {
        let rate = abs(rateKgPerWeek)
        let dailyDelta = rate * 7700 / 7

        var calories: Double
        switch goal {
        case .lose:
            calories = tdee - dailyDelta
        case .gain:
            calories = tdee + dailyDelta
        case .maintain, .recomp:
            calories = tdee
        }
        calories = max(1200, calories)

        let proteinPerKg: Double
        switch goal {
        case .lose, .recomp:
            proteinPerKg = 2.2
        case .maintain:
            proteinPerKg = 1.8
        case .gain:
            proteinPerKg = 2.0
        }
        let protein = proteinPerKg * weightKg

        let fat = (0.25 * calories) / 9
        let carbCalories = calories - protein * 4 - fat * 9
        let carbs = max(0, carbCalories / 4)

        return (calories: calories, protein: protein, carbs: carbs, fat: fat)
    }

    // MARK: - Adaptive adjustment

    /// MacroFactor-style adaptive target update.
    ///
    /// Energy balance says intake - TDEE = stored change, so the estimated
    /// true TDEE is `avgDailyIntake - observedWeightChangeKgPerWeek * 1100`
    /// (7700 kcal per kg, spread over 7 days). The new target is that TDEE
    /// shifted toward the goal rate, but it may move at most 150 kcal from
    /// the current target in one week and never below 1200 kcal.
    ///
    /// - Parameter unit: the user's weight unit. The math is unchanged;
    ///   only the explanation is worded in this unit, with the observed
    ///   change converted from kg per week.
    public static func adaptiveAdjustment(
        currentTarget: Double,
        avgDailyIntake: Double,
        observedWeightChangeKgPerWeek: Double,
        goal: GoalType,
        rateKgPerWeek: Double,
        unit: WeightUnit
    ) -> (newTarget: Double, explanation: String) {
        // Non-finite inputs must never reach the Int() conversion in
        // formatWholeNumber (Int(NaN) traps). Treat them as "no
        // reliable data" and leave the target unchanged.
        guard currentTarget.isFinite, avgDailyIntake.isFinite,
              observedWeightChangeKgPerWeek.isFinite, rateKgPerWeek.isFinite else {
            let safeTarget = currentTarget.isFinite ? currentTarget : 1200
            return (newTarget: safeTarget,
                    explanation: "Not enough reliable data to adjust your target yet, so it stays at \(formatWholeNumber(safeTarget)).")
        }
        let estimatedTDEE = avgDailyIntake - observedWeightChangeKgPerWeek * 1100

        let rate = abs(rateKgPerWeek)
        var desired: Double
        switch goal {
        case .lose:
            desired = estimatedTDEE - rate * 1100
        case .gain:
            desired = estimatedTDEE + rate * 1100
        case .maintain, .recomp:
            desired = estimatedTDEE
        }

        var change = desired - currentTarget
        change = min(150, max(-150, change))
        let newTarget = max(1200, currentTarget + change)

        let changeText = formatRate(WeightUnit.display(fromKg: observedWeightChangeKgPerWeek, unit: unit))
        let explanation = "Your weight changed \(changeText) \(unit == .lb ? "lb" : "kg") per week on about "
            + "\(formatWholeNumber(avgDailyIntake)) calories a day, so your target moves to "
            + "\(formatWholeNumber(newTarget))."
        return (newTarget: newTarget, explanation: explanation)
    }

    // MARK: - Recipes

    /// Nutrients per serving for a recipe: sum the ingredients, then divide
    /// by the number of servings. A serving count of 0 or less counts as 1.
    public static func recipePerServing(ingredients: [NutrientSet], servings: Double) -> NutrientSet {
        var total = NutrientSet()
        for ingredient in ingredients {
            total.calories += ingredient.calories
            total.protein += ingredient.protein
            total.carbs += ingredient.carbs
            total.fat += ingredient.fat
            total.fiber += ingredient.fiber
            total.sugar += ingredient.sugar
            total.sodium += ingredient.sodium
            total.waterML += ingredient.waterML
        }
        let divisor = servings > 0 ? servings : 1
        return NutrientSet(
            calories: total.calories / divisor,
            protein: total.protein / divisor,
            carbs: total.carbs / divisor,
            fat: total.fat / divisor,
            fiber: total.fiber / divisor,
            sugar: total.sugar / divisor,
            sodium: total.sodium / divisor,
            waterML: total.waterML / divisor
        )
    }

    // MARK: - Formatting

    /// Formats a per-week rate with up to two decimals and no trailing
    /// zeros, the same trimmed style the views use for paces: 1.5
    /// renders "1.5", 0.25 renders "0.25", -0.44 renders "-0.44". A
    /// value that rounds to zero never renders as "-0".
    private static func formatRate(_ value: Double) -> String {
        var s = String(format: "%.2f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        if s == "-0" { s = "0" }
        return s
    }

    /// Formats a number rounded to a whole value with thousands separators,
    /// e.g. 2400 -> "2,400". Done by hand so it does not depend on locale.
    private static func formatWholeNumber(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        let sign = rounded < 0 ? "-" : ""
        var digits = String(abs(rounded))
        var grouped = ""
        while digits.count > 3 {
            let cut = digits.index(digits.endIndex, offsetBy: -3)
            grouped = "," + String(digits[cut...]) + grouped
            digits = String(digits[..<cut])
        }
        return sign + digits + grouped
    }
}
