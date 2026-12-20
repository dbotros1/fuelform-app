import XCTest
import SwiftData
@testable import FuelForm

/// Acceptance tests for the FuelForm profit round.
/// Written BEFORE implementation code so every requirement is proven
/// true or false directly against the app's real types.
final class ProfitRoundAcceptanceTests: XCTestCase {

    // MARK: - 1. Photo meal logging (grams as stored truth)

    func testPhotoMealEstimatorMapsVisionLabelsToGramsAndCalories() {
        let items = MealPhotoEstimator.estimate(fromLabels: [
            ("grilled_chicken", 0.92),
            ("rice", 0.85),
            ("broccoli", 0.78),
        ])
        XCTAssertEqual(items.count, 3, "Recognized meal labels should produce one item each")
        for item in items {
            XCTAssertGreaterThan(item.grams, 0, "Every estimated item must store canonical grams > 0")
            XCTAssertGreaterThan(item.nutrients.calories, 0, "Known foods must derive positive calories from grams")
        }
        let chicken = items.first { $0.name.lowercased().contains("chicken") }
        XCTAssertNotNil(chicken)
        if let chicken {
            let expectedCalories = chicken.per100g.calories * (chicken.grams / 100.0)
            XCTAssertEqual(chicken.nutrients.calories, expectedCalories, accuracy: 0.01,
                           "Calories must be derived cleanly from canonical grams")
        }
    }

    func testPhotoMealItemRescalingUsesGramsAsStoredTruth() {
        var item = MealPhotoEstimator.estimate(fromLabels: [("salmon", 0.95)]).first!
        let originalPer100 = item.per100g
        item.grams = 200
        XCTAssertEqual(item.nutrients.calories, originalPer100.calories * 2.0, accuracy: 0.01)
        XCTAssertEqual(item.nutrients.protein, originalPer100.protein * 2.0, accuracy: 0.01)
        XCTAssertEqual(item.nutrients.carbs, originalPer100.carbs * 2.0, accuracy: 0.01)
        XCTAssertEqual(item.nutrients.fat, originalPer100.fat * 2.0, accuracy: 0.01)

        // Adjusting again must never accumulate rounding drift because
        // grams is the stored truth and per100g is immutable.
        item.grams = 150
        XCTAssertEqual(item.nutrients.calories, originalPer100.calories * 1.5, accuracy: 0.01)

        // Converting to a FoodEntry persists canonical grams via servings = grams / 100.0.
        let entry = item.makeFoodEntry(meal: .lunch, date: Date())
        XCTAssertEqual(entry.source, "photo")
        XCTAssertEqual(entry.servings * 100.0, 150.0, accuracy: 0.001,
                       "Saved FoodEntry must store canonical grams as servings * 100")
        XCTAssertEqual(entry.calories, originalPer100.calories * 1.5, accuracy: 0.01)
    }

    func testPhotoMealEstimatorHandlesUnknownLabelsGracefully() {
        let items = MealPhotoEstimator.estimate(fromLabels: [("table", 0.99), ("plate", 0.91)])
        XCTAssertTrue(items.isEmpty,
                      "Non-food labels must not invent fake foods or calories")
    }

    func testExistingFoodParserManualFlowUnchanged() {
        let parsed = FoodParser.parse("2 eggs, toast, butter, black coffee")
        let totalKcal = parsed.reduce(0.0) { $0 + $1.nutrients.calories }
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(totalKcal, 322, accuracy: 0.5,
                       "Existing text meal parser must remain untouched")
    }

    // MARK: - 2. Road to value + post-value paywall

    func testPaywallNeverAtDoorAndOnlyAtValueMoment() {
        // Brand-new user at the door: no meal logged yet -> never show paywall prompt
        XCTAssertFalse(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: false,
                hasDeficitNumber: false,
                isPro: false
            )
        )
        // Burn loaded, still no meal logged -> focus on logging first meal, not paywall
        XCTAssertFalse(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: false,
                hasDeficitNumber: true,
                isPro: false
            )
        )
        // First meal logged + deficit visible for free user -> moment of value reached
        XCTAssertTrue(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: true,
                hasDeficitNumber: true,
                isPro: false
            )
        )
        // Already Pro -> never show paywall prompt
        XCTAssertFalse(
            ValueMomentPaywallGate.shouldShowValuePrompt(
                hasLoggedFirstMeal: true,
                hasDeficitNumber: true,
                isPro: true
            )
        )
    }

    func testPaywallDefaultsToBestValueYearlyWithFreeTrialLead() {
        XCTAssertEqual(PaywallPresentationSpec.defaultProductID, EntitlementResolver.yearlyProductID)
        XCTAssertEqual(PaywallPresentationSpec.yearlyBadgeText, "Best value")
        XCTAssertEqual(PaywallPresentationSpec.trialLeadLine(trialDays: 14), "Start with a 14-day free trial. Cancel anytime.")
        XCTAssertEqual(PaywallPresentationSpec.trialCTATitle(trialDays: 14), "Start free trial")
        XCTAssertFalse(PaywallPresentationSpec.yearlyBadgeText.contains("!"))
    }

    // MARK: - 3. WHOOP reachable in <= 2 taps from Today

    func testWhoopReachableInAtMostTwoTapsFromToday() {
        XCTAssertLessThanOrEqual(TodayNavigationContract.whoopTapDepthFromToday, 2)
        XCTAssertGreaterThanOrEqual(TodayNavigationContract.whoopTapDepthFromToday, 1)
    }

    // MARK: - 4. Simple in-app funnel counting (no third-party SDK)

    func testFunnelCounterTracksFourMilestonesAndPersists() {
        let suiteName = "com.fuelform.tests.funnel.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let counter = FunnelCounter(defaults: defaults)
        XCTAssertEqual(counter.snapshot(), FunnelSnapshot(
            firstMealLogged: 0, paywallSeen: 0, trialStarted: 0, paid: 0
        ))

        counter.record(.firstLog(kind: .food))
        counter.record(.firstLog(kind: .water)) // non-meal log must not increment first_meal_logged
        counter.record(.paywallViewed(source: "todayValue"))
        counter.record(.trialStarted(plan: "yearly"))
        counter.record(.trialConverted(plan: "yearly"))

        let persisted = FunnelCounter(defaults: defaults).snapshot()
        XCTAssertEqual(persisted.firstMealLogged, 1)
        XCTAssertEqual(persisted.paywallSeen, 1)
        XCTAssertEqual(persisted.trialStarted, 1)
        XCTAssertEqual(persisted.paid, 1)

        // Direct subscription without trial also counts as paid.
        counter.record(.subscriptionStarted(plan: "monthly"))
        XCTAssertEqual(counter.snapshot().paid, 2)

        counter.reset()
        XCTAssertEqual(counter.snapshot(), FunnelSnapshot(
            firstMealLogged: 0, paywallSeen: 0, trialStarted: 0, paid: 0
        ))
    }

    // MARK: - 5. Deficit engine rules untouched

    func testDeficitEngineNoDoubleCountingBetweenSources() {
        let appleHealthBurn = 2400.0
        let whoopKcal = 2200.0
        // HealthKit contains 600 kcal written by WHOOP; reconciliation must exclude it
        // so WHOOP energy is never double-counted with Watch/Apple Health or manual workouts.
        let inputs = BurnInputs(
            whoopTotalKcal: whoopKcal,
            whoopCoverageFraction: 1.0,
            watchActiveKcal: 800,
            watchRestingKcal: 1600,
            healthWhoopActiveKcal: 600,
            healthWhoopRestingKcal: 0,
            manualUnmatchedKcal: 400,
            estimatedRestingKcal: 1600
        )
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1.0)
        XCTAssertEqual(result.totalKcal, whoopKcal, accuracy: 1.0,
                       "Full-day WHOOP wear must not double-count overlapping manual or HealthKit WHOOP calories")
        XCTAssertLessThan(result.totalKcal, appleHealthBurn + whoopKcal)
    }

    func testDeficitEngineGapsShownAsMissingNeverInvented() {
        let day1 = Calendar.current.startOfDay(for: Date())
        let day2 = Calendar.current.date(byAdding: .day, value: -1, to: day1)!
        let day3 = Calendar.current.date(byAdding: .day, value: -2, to: day1)!

        let summary = DeficitEngine.summarize(days: [
            DayEnergy(date: day1, eaten: 1800, burned: 2300), // valid: +500 deficit
            DayEnergy(date: day2, eaten: 0, burned: 2200),    // missing food gap
            DayEnergy(date: day3, eaten: 1900, burned: 0),    // missing burn gap
        ])
        XCTAssertEqual(summary.days, 1, "Only complete days count; gaps are never invented")
        XCTAssertEqual(summary.netKcal, 500, accuracy: 0.01)

        let empty = DeficitEngine.summarize(days: [
            DayEnergy(date: day2, eaten: 0, burned: 2200),
            DayEnergy(date: day3, eaten: 1900, burned: 0),
        ])
        XCTAssertEqual(empty.days, 0)
        XCTAssertEqual(empty.netKcal, 0)
    }

    func testDeficitEngineWeightAlwaysHonorsUserPickedUnit() {
        let kg = 80.0
        let inLb = WeightUnit.display(fromKg: kg, unit: .lb)
        let inKg = WeightUnit.display(fromKg: kg, unit: .kg)
        XCTAssertEqual(inKg, 80.0, accuracy: 0.001)
        XCTAssertEqual(inLb, 80.0 / 0.45359237, accuracy: 0.01)
        XCTAssertEqual(WeightUnit.kg(from: inLb, unit: .lb), kg, accuracy: 0.001)
    }
}
