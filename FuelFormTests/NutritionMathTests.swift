import XCTest
@testable import FuelForm

final class NutritionMathTests: XCTestCase {

    // MARK: - BMR (Mifflin-St Jeor)

    func testBMRMaleKnownValue() {
        // 10*80 + 6.25*180 - 5*30 + 5 = 800 + 1125 - 150 + 5 = 1780
        let value = NutritionMath.bmr(sex: .male, weightKg: 80, heightCm: 180, age: 30)
        XCTAssertEqual(value, 1780, accuracy: 0.01)
    }

    func testBMRFemaleKnownValue() {
        // 10*65 + 6.25*165 - 5*30 - 161 = 650 + 1031.25 - 150 - 161 = 1370.25
        let value = NutritionMath.bmr(sex: .female, weightKg: 65, heightCm: 165, age: 30)
        XCTAssertEqual(value, 1370.25, accuracy: 0.01)
    }

    // MARK: - Activity / TDEE

    func testActivityMultipliers() {
        XCTAssertEqual(NutritionMath.activityMultiplier(.sedentary), 1.2, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.activityMultiplier(.light), 1.375, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.activityMultiplier(.moderate), 1.55, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.activityMultiplier(.active), 1.725, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.activityMultiplier(.athlete), 1.9, accuracy: 0.0001)
    }

    func testTDEE() {
        // 1780 * 1.55 = 2759
        XCTAssertEqual(NutritionMath.tdee(bmr: 1780, level: .moderate), 2759, accuracy: 0.01)
        XCTAssertEqual(NutritionMath.tdee(bmr: 1780, level: .sedentary), 2136, accuracy: 0.01)
    }

    // MARK: - Daily targets

    func testDailyTargetsLose() {
        // Delta: 0.5 kg/week * 7700 / 7 = 550 kcal/day -> 2759 - 550 = 2209
        // Protein: 2.2 * 80 = 176 g
        // Fat: 25% of 2209 = 552.25 kcal / 9 = 61.36 g
        // Carbs: (2209 - 176*4 - 552.25) / 4 = 952.75 / 4 = 238.1875 g
        let targets = NutritionMath.dailyTargets(tdee: 2759, goal: .lose, rateKgPerWeek: 0.5, weightKg: 80)
        XCTAssertEqual(targets.calories, 2209, accuracy: 0.01)
        XCTAssertEqual(targets.protein, 176, accuracy: 0.01)
        XCTAssertEqual(targets.fat, 61.36, accuracy: 0.01)
        XCTAssertEqual(targets.carbs, 238.1875, accuracy: 0.01)
    }

    func testDailyTargetsMaintain() {
        // No delta; protein 1.8 * 80 = 144 g
        let targets = NutritionMath.dailyTargets(tdee: 2600, goal: .maintain, rateKgPerWeek: 0, weightKg: 80)
        XCTAssertEqual(targets.calories, 2600, accuracy: 0.01)
        XCTAssertEqual(targets.protein, 144, accuracy: 0.01)
    }

    func testDailyTargetsGain() {
        // Delta: 0.25 * 1100 = 275 -> 2600 + 275 = 2875; protein 2.0 * 80 = 160 g
        let targets = NutritionMath.dailyTargets(tdee: 2600, goal: .gain, rateKgPerWeek: 0.25, weightKg: 80)
        XCTAssertEqual(targets.calories, 2875, accuracy: 0.01)
        XCTAssertEqual(targets.protein, 160, accuracy: 0.01)
    }

    func testDailyTargetsRecomp() {
        // Recomp eats 10% below TDEE with high protein, and ignores
        // any pace: 2600 * 0.9 = 2340; protein 2.2 * 80 = 176 g.
        let targets = NutritionMath.dailyTargets(tdee: 2600, goal: .recomp, rateKgPerWeek: 0.5, weightKg: 80)
        XCTAssertEqual(targets.calories, 2340, accuracy: 0.01)
        XCTAssertEqual(targets.protein, 176, accuracy: 0.01)
    }

    // MARK: - Goal limits (Docs/GOAL-SCIENCE.md)

    func testLossPaceIsCappedAtOnePercentOfBodyWeight() {
        // 70 kg: cap 0.7 kg/week. Asking for 1.0 uses 0.7:
        // 0.7 * 1100 = 770 below TDEE.
        let t = NutritionMath.dailyTargets(tdee: 2800, goal: .lose, rateKgPerWeek: 1.0, weightKg: 70)
        XCTAssertEqual(t.calories, 2800 - 770, accuracy: 0.01)
        XCTAssertEqual(NutritionMath.maxRateKgPerWeek(goal: .lose, weightKg: 70), 0.7, accuracy: 0.0001)
    }

    func testGainPaceIsCappedAtHalfAPercentOfBodyWeight() {
        // 80 kg: cap 0.4 kg/week. Asking for 1.0 uses 0.4:
        // 0.4 * 1100 = 440 above TDEE.
        let t = NutritionMath.dailyTargets(tdee: 2600, goal: .gain, rateKgPerWeek: 1.0, weightKg: 80)
        XCTAssertEqual(t.calories, 2600 + 440, accuracy: 0.01)
        XCTAssertEqual(NutritionMath.maxRateKgPerWeek(goal: .gain, weightKg: 80), 0.4, accuracy: 0.0001)
    }

    func testPaceCapsWithoutAWeightUseTheGeneralCaps() {
        XCTAssertEqual(NutritionMath.maxRateKgPerWeek(goal: .lose, weightKg: nil), 1.0, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.maxRateKgPerWeek(goal: .gain, weightKg: nil), 0.5, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.maxRateKgPerWeek(goal: .recomp, weightKg: 80), 0, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.maxRateKgPerWeek(goal: .maintain, weightKg: 80), 0, accuracy: 0.0001)
    }

    func testCalorieFloorIsHigherForMen() {
        XCTAssertEqual(NutritionMath.calorieFloor(sex: .male), 1500, accuracy: 0.01)
        XCTAssertEqual(NutritionMath.calorieFloor(sex: .female), 1200, accuracy: 0.01)
        XCTAssertEqual(NutritionMath.calorieFloor(sex: nil), 1200, accuracy: 0.01)
        let man = NutritionMath.dailyTargets(tdee: 1900, goal: .lose, rateKgPerWeek: 1.0,
                                             weightKg: 100, sex: .male, heightCm: 180)
        XCTAssertEqual(man.calories, 1500, accuracy: 0.01)
        let woman = NutritionMath.dailyTargets(tdee: 1700, goal: .lose, rateKgPerWeek: 1.0,
                                               weightKg: 90, sex: .female, heightCm: 165)
        XCTAssertEqual(woman.calories, 1200, accuracy: 0.01)
    }

    func testProteinUsesTheWeightAtBMI30AboveIt() {
        // 180 cm: BMI 30 weight = 30 * 1.8^2 = 97.2 kg. A 130 kg
        // user losing fat gets 2.2 * 97.2 = 213.84 g, not 286 g.
        let heavy = NutritionMath.dailyTargets(tdee: 3200, goal: .lose, rateKgPerWeek: 0.5,
                                               weightKg: 130, sex: .male, heightCm: 180)
        XCTAssertEqual(heavy.protein, 213.84, accuracy: 0.01)
        // Below BMI 30 the body weight itself is used.
        XCTAssertEqual(NutritionMath.proteinReferenceWeightKg(weightKg: 80, heightCm: 180), 80, accuracy: 0.0001)
        XCTAssertEqual(NutritionMath.proteinReferenceWeightKg(weightKg: 80, heightCm: nil), 80, accuracy: 0.0001)
    }

    func testAdaptiveTargetRespectsTheCallersFloor() {
        let r = NutritionMath.adaptiveAdjustment(
            currentTarget: 1550, avgDailyIntake: 1400,
            observedWeightChangeKgPerWeek: 0.2, goal: .lose, rateKgPerWeek: 0.5,
            unit: .kg, minimumCalories: 1500)
        XCTAssertGreaterThanOrEqual(r.newTarget, 1500)
    }

    // MARK: - Profile goal storage (Dec 5, 2026 tester report)

    /// The onboarding goal step stores the choice as a raw string
    /// on the profile; the computed goal must round-trip for every
    /// option, so a stored "gain" can never silently read back as
    /// the Maintain default.
    func testProfileGoalRoundTripsForEveryOption() {
        let profile = UserProfile()
        for goal in GoalType.allCases {
            profile.goalRaw = goal.rawValue
            XCTAssertEqual(profile.goal, goal,
                           "stored raw value \(goal.rawValue) must read back as \(goal)")
        }
        // An unrecognized stored value falls back to Maintain.
        profile.goalRaw = "not-a-goal"
        XCTAssertEqual(profile.goal, .maintain)
    }

    /// The exact write-through the onboarding step performs per
    /// option (goal plus signed rate), fed through
    /// AppState.targets — the function Today and Profile actually
    /// use. Gain must land above the Maintain target, Lose below
    /// it, and Recomp 10% below it with higher protein.
    @MainActor
    func testTargetsFollowTheStoredGoalForEveryOption() {
        let profile = UserProfile()   // male, 30, 178 cm, moderate
        let weightKg = 80.0

        profile.goalRaw = GoalType.maintain.rawValue
        profile.rateKgPerWeek = 0
        let maintain = AppState.shared.targets(profile: profile, currentWeightKg: weightKg)

        profile.goalRaw = GoalType.gain.rawValue
        profile.rateKgPerWeek = 0.25
        let gain = AppState.shared.targets(profile: profile, currentWeightKg: weightKg)
        XCTAssertGreaterThan(gain.calories, maintain.calories,
                             "a stored Gain goal must raise the calorie target")
        XCTAssertEqual(gain.calories - maintain.calories, 275, accuracy: 0.01)

        profile.goalRaw = GoalType.lose.rawValue
        profile.rateKgPerWeek = -0.5
        let lose = AppState.shared.targets(profile: profile, currentWeightKg: weightKg)
        XCTAssertLessThan(lose.calories, maintain.calories,
                          "a stored Lose goal must lower the calorie target")
        XCTAssertEqual(maintain.calories - lose.calories, 550, accuracy: 0.01)

        profile.goalRaw = GoalType.recomp.rawValue
        profile.rateKgPerWeek = 0
        let recomp = AppState.shared.targets(profile: profile, currentWeightKg: weightKg)
        XCTAssertEqual(recomp.calories, maintain.calories * 0.9, accuracy: 0.01,
                       "Recomp eats a modest 10% below maintenance")
        XCTAssertGreaterThan(recomp.protein, maintain.protein,
                             "Recomp raises protein")
    }

    /// A custom calorie target must carry its own macro split, so
    /// protein, carbs, and fat always add up to the target shown.
    @MainActor
    func testCustomCalorieTargetMacrosAddUp() {
        let profile = UserProfile()
        profile.goalRaw = GoalType.maintain.rawValue
        profile.calorieTargetOverride = 2000
        let t = AppState.shared.targets(profile: profile, currentWeightKg: 80)
        XCTAssertEqual(t.calories, 2000, accuracy: 0.01)
        XCTAssertEqual(t.protein * 4 + t.carbs * 4 + t.fat * 9, 2000, accuracy: 1)
        XCTAssertEqual(t.fat * 9, 500, accuracy: 0.01)
    }

    func testDailyTargetsCalorieFloor() {
        // 1500 - 1.0*1100 = 400, clamped up to the 1200 floor.
        let targets = NutritionMath.dailyTargets(tdee: 1500, goal: .lose, rateKgPerWeek: 1.0, weightKg: 60)
        XCTAssertEqual(targets.calories, 1200, accuracy: 0.01)
    }

    func testDailyTargetsMacrosSumToCalories() {
        let targets = NutritionMath.dailyTargets(tdee: 2759, goal: .lose, rateKgPerWeek: 0.5, weightKg: 80)
        let macroCalories = targets.protein * 4 + targets.carbs * 4 + targets.fat * 9
        XCTAssertEqual(macroCalories, targets.calories, accuracy: 0.5)
    }

    // MARK: - Adaptive adjustment

    func testAdaptiveLoseMovesTargetDownByAtMost150() {
        // Estimated TDEE = 2400 - (-0.2 * 1100) = 2620.
        // Desired for losing 0.5/week = 2620 - 550 = 2070.
        // Change from 2500 is -430, clamped to -150 -> 2350.
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: 2500, avgDailyIntake: 2400,
            observedWeightChangeKgPerWeek: -0.2, goal: .lose, rateKgPerWeek: 0.5, unit: .kg
        )
        XCTAssertEqual(result.newTarget, 2350, accuracy: 0.01)
        XCTAssertTrue(result.explanation.contains("2,400"))
        XCTAssertTrue(result.explanation.contains("2,350"))
    }

    func testAdaptiveGainMovesTargetUpByAtMost150() {
        // Estimated TDEE = 3000 - (0.1 * 1100) = 2890.
        // Desired for gaining 0.25/week = 2890 + 275 = 3165.
        // Change from 2800 is +365, clamped to +150 -> 2950.
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: 2800, avgDailyIntake: 3000,
            observedWeightChangeKgPerWeek: 0.1, goal: .gain, rateKgPerWeek: 0.25, unit: .kg
        )
        XCTAssertEqual(result.newTarget, 2950, accuracy: 0.01)
        XCTAssertTrue(result.explanation.contains("2,950"))
    }

    func testAdaptiveSignForWeightGainWhileLosing() {
        // Gaining 0.3/week on 2400 kcal means TDEE is below intake:
        // estimated TDEE = 2400 - 330 = 2070, so a lose target must drop.
        // Desired = 2070 - 550 = 1520; change from 2000 is -480 -> clamp -150 -> 1850.
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: 2000, avgDailyIntake: 2400,
            observedWeightChangeKgPerWeek: 0.3, goal: .lose, rateKgPerWeek: 0.5, unit: .kg
        )
        XCTAssertEqual(result.newTarget, 1850, accuracy: 0.01)
        XCTAssertLessThan(result.newTarget, 2000)
    }

    func testAdaptiveMaintainStaysPutWhenOnTrack() {
        // Intake 2600, no weight change -> estimated TDEE 2600 = current target.
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: 2600, avgDailyIntake: 2600,
            observedWeightChangeKgPerWeek: 0, goal: .maintain, rateKgPerWeek: 0, unit: .kg
        )
        XCTAssertEqual(result.newTarget, 2600, accuracy: 0.01)
    }

    func testAdaptiveNeverGoesBelow1200() {
        // Estimated TDEE = 1500 - 0.5*1100 = 950; desired = 950 - 550 = 400.
        // Change from 1250 clamps to -150 -> 1100, then the floor lifts it to 1200.
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: 1250, avgDailyIntake: 1500,
            observedWeightChangeKgPerWeek: 0.5, goal: .lose, rateKgPerWeek: 0.5, unit: .kg
        )
        XCTAssertEqual(result.newTarget, 1200, accuracy: 0.01)
    }

    func testAdaptiveSmallChangeIsNotClamped() {
        // Estimated TDEE = 2500 - 0 = 2500; desired (lose 0.25) = 2500 - 275 = 2225.
        // Change from 2300 is -75, inside the +-150 band -> 2225 exactly.
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: 2300, avgDailyIntake: 2500,
            observedWeightChangeKgPerWeek: 0, goal: .lose, rateKgPerWeek: 0.25, unit: .kg
        )
        XCTAssertEqual(result.newTarget, 2225, accuracy: 0.01)
    }

    // MARK: - Recipes

    func testRecipePerServingFourServings() {
        let ingredients = [
            NutrientSet(calories: 800, protein: 40, carbs: 80, fat: 32, fiber: 8, sugar: 4, sodium: 400, waterML: 0),
            NutrientSet(calories: 400, protein: 20, carbs: 40, fat: 16, fiber: 4, sugar: 2, sodium: 200, waterML: 0),
        ]
        // Totals (1200, 60, 120, 48, 12, 6, 600, 0) / 4 = (300, 15, 30, 12, 3, 1.5, 150, 0)
        let perServing = NutritionMath.recipePerServing(ingredients: ingredients, servings: 4)
        XCTAssertEqual(perServing.calories, 300, accuracy: 0.001)
        XCTAssertEqual(perServing.protein, 15, accuracy: 0.001)
        XCTAssertEqual(perServing.carbs, 30, accuracy: 0.001)
        XCTAssertEqual(perServing.fat, 12, accuracy: 0.001)
        XCTAssertEqual(perServing.fiber, 3, accuracy: 0.001)
        XCTAssertEqual(perServing.sugar, 1.5, accuracy: 0.001)
        XCTAssertEqual(perServing.sodium, 150, accuracy: 0.001)
    }

    func testRecipeZeroServingsTreatedAsOne() {
        let ingredients = [
            NutrientSet(calories: 800, protein: 40, carbs: 80, fat: 32, fiber: 8, sugar: 4, sodium: 400, waterML: 0),
            NutrientSet(calories: 400, protein: 20, carbs: 40, fat: 16, fiber: 4, sugar: 2, sodium: 200, waterML: 0),
        ]
        let perServing = NutritionMath.recipePerServing(ingredients: ingredients, servings: 0)
        XCTAssertEqual(perServing.calories, 1200, accuracy: 0.001)
        XCTAssertEqual(perServing.protein, 60, accuracy: 0.001)
    }

    func testRecipeNegativeServingsTreatedAsOne() {
        let ingredients = [NutrientSet(calories: 500, protein: 25, carbs: 50, fat: 20)]
        let perServing = NutritionMath.recipePerServing(ingredients: ingredients, servings: -3)
        XCTAssertEqual(perServing.calories, 500, accuracy: 0.001)
    }

    func testRecipeEmptyIngredients() {
        let perServing = NutritionMath.recipePerServing(ingredients: [], servings: 4)
        XCTAssertEqual(perServing, NutrientSet())
    }

    // MARK: - Ten sample days verification

    /// Field-by-field sum, written out in the test so the check does not
    /// depend on the `+` operator defined in Contracts.swift.
    private func add(_ a: NutrientSet, _ b: NutrientSet) -> NutrientSet {
        return NutrientSet(
            calories: a.calories + b.calories,
            protein: a.protein + b.protein,
            carbs: a.carbs + b.carbs,
            fat: a.fat + b.fat,
            fiber: a.fiber + b.fiber,
            sugar: a.sugar + b.sugar,
            sodium: a.sodium + b.sodium,
            waterML: a.waterML + b.waterML
        )
    }

    private func sum(_ items: [NutrientSet]) -> NutrientSet {
        return items.reduce(NutrientSet(), add)
    }

    /// Shorthand so the day tables below stay readable:
    /// (calories, protein, carbs, fat, fiber, sugar, sodium, waterML).
    private func n(_ cal: Double, _ p: Double, _ c: Double, _ f: Double,
                   _ fi: Double, _ s: Double, _ na: Double, _ w: Double) -> NutrientSet {
        return NutrientSet(calories: cal, protein: p, carbs: c, fat: f,
                           fiber: fi, sugar: s, sodium: na, waterML: w)
    }

    func testTenSampleDaysTotals() {
        // Each day is breakfast, lunch, dinner. Expected totals were summed
        // by hand from the rows, e.g. Day 1 calories: 500 + 600 + 700 = 1800,
        // protein: 30 + 40 + 45 = 115, sodium: 400 + 500 + 600 = 1500.
        let days: [[NutrientSet]] = [
            [n(500, 30, 50, 20, 5, 10, 400, 250), n(600, 40, 60, 25, 6, 12, 500, 250), n(700, 45, 70, 30, 7, 14, 600, 500)],
            [n(450, 25, 55, 18, 4, 20, 300, 240), n(650, 42, 58, 28, 5, 8, 700, 240), n(800, 50, 80, 32, 8, 10, 800, 480)],
            [n(520, 32, 48, 22, 6, 9, 450, 250), n(580, 38, 62, 24, 4, 11, 550, 250), n(720, 47, 75, 29, 6, 13, 620, 500)],
            [n(480, 28, 52, 20, 5, 15, 380, 240), n(610, 41, 59, 26, 5, 9, 580, 240), n(690, 44, 72, 31, 7, 12, 610, 480)],
            [n(510, 31, 49, 21, 6, 10, 420, 250), n(590, 39, 61, 25, 5, 10, 560, 250), n(710, 46, 74, 30, 6, 14, 630, 500)],
            [n(470, 27, 54, 19, 4, 18, 360, 240), n(640, 43, 57, 27, 5, 8, 690, 240), n(790, 49, 79, 33, 8, 11, 790, 480)],
            [n(530, 33, 47, 23, 6, 9, 460, 250), n(570, 37, 63, 23, 4, 12, 540, 250), n(730, 48, 76, 28, 6, 13, 640, 500)],
            [n(490, 29, 51, 20, 5, 14, 390, 240), n(620, 40, 60, 26, 5, 9, 590, 240), n(680, 43, 71, 31, 7, 12, 600, 480)],
            [n(505, 30, 50, 21, 5, 11, 410, 250), n(595, 39, 61, 25, 5, 10, 565, 250), n(715, 46, 73, 30, 6, 13, 625, 500)],
            [n(460, 26, 56, 18, 4, 19, 350, 240), n(655, 42, 58, 28, 5, 8, 705, 240), n(805, 51, 81, 32, 8, 10, 810, 480)],
        ]
        let expectedDays: [NutrientSet] = [
            n(1800, 115, 180, 75, 18, 36, 1500, 1000),
            n(1900, 117, 193, 78, 17, 38, 1800, 960),
            n(1820, 117, 185, 75, 16, 33, 1620, 1000),
            n(1780, 113, 183, 77, 17, 36, 1570, 960),
            n(1810, 116, 184, 76, 17, 34, 1610, 1000),
            n(1900, 119, 190, 79, 17, 37, 1840, 960),
            n(1830, 118, 186, 74, 16, 34, 1640, 1000),
            n(1790, 112, 182, 77, 17, 35, 1580, 960),
            n(1815, 115, 184, 76, 16, 34, 1600, 1000),
            n(1920, 119, 195, 78, 17, 37, 1865, 960),
        ]
        XCTAssertEqual(days.count, 10)
        for (index, day) in days.enumerated() {
            XCTAssertEqual(sum(day), expectedDays[index], "Day \(index + 1) totals")
        }
        // Grand total across all ten days, summed from the day totals above:
        // calories 1800+1900+1820+1780+1810+1900+1830+1790+1815+1920 = 18365,
        // protein 115+117+117+113+116+119+118+112+115+119 = 1161, etc.
        let grand = days.flatMap { $0 }.reduce(NutrientSet(), add)
        XCTAssertEqual(grand, n(18365, 1161, 1862, 765, 168, 354, 16625, 9800))
    }

    func testPlanSplitsGiveTheChosenDays() {
        let bodyPart = PlanBuilder.days(split: .bodyPart, daysPerWeek: 6).map(\.name)
        XCTAssertEqual(bodyPart, ["Chest and Triceps", "Back and Biceps", "Legs",
                                  "Shoulders and Core", "Arms", "Core"])
        XCTAssertEqual(PlanBuilder.days(split: .pushPullLegs, daysPerWeek: 3).map(\.name),
                       ["Push", "Pull", "Legs"])
        XCTAssertEqual(PlanBuilder.days(split: .upperLower, daysPerWeek: 4).map(\.name),
                       ["Upper Body", "Lower Body", "Upper Body B", "Lower Body B"])
        // Body part days need at least three days.
        XCTAssertEqual(PlanBuilder.days(split: .bodyPart, daysPerWeek: 2).count, 3)
        let fullBody = PlanBuilder.days(split: .fullBody, daysPerWeek: 4).map(\.name)
        XCTAssertEqual(Set(fullBody).count, 4, "every day needs its own name")
    }

    func testBodyPartPlanFindsExercisesWithDumbbellsOnly() {
        let plan = PlanBuilder.build(goal: .maintain, daysPerWeek: 6, split: .bodyPart,
                                     experience: .someExperience, equipment: .dumbbells)
        for day in plan {
            XCTAssertFalse(day.exercises.isEmpty, "\(day.name) has no exercises")
        }
    }

    func testExerciseSearchListsShortestNamesFirst() {
        let names = ExerciseDatabase.shared.search("calf raise").map(\.name)
        XCTAssertFalse(names.isEmpty)
        XCTAssertEqual(names.map(\.count), names.map(\.count).sorted())
    }
}
