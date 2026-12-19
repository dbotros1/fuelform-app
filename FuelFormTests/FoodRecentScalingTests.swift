import XCTest
@testable import FuelForm

/// Recent re-log scaling: a 150 g portion logged at 123 kcal must
/// come back as 123 kcal, reopen on 150 g, keep true per-100 g
/// math if grams change, and add cleanly onto a 1,590 kcal day.
final class FoodRecentScalingTests: XCTestCase {

    /// 82 kcal / 100 g × 150 g = 123 kcal.
    private let yogurtPer100g = NutrientSet(
        calories: 82, protein: 10, carbs: 3.6, fat: 0.4, fiber: 0, sugar: 3.6, sodium: 36
    )

    private func loggedYogurt150g() -> NutrientSet {
        FoodAPI.nutrients(per100g: yogurtPer100g, grams: 150)
    }

    func testOneHundredFiftyGramsOfYogurtIs123kcal() {
        let logged = loggedYogurt150g()
        XCTAssertEqual(logged.calories, 123, accuracy: 0.001)
    }

    func testRecentRebuildShowsLastLoggedCaloriesAndGrams() {
        let logged = loggedYogurt150g()
        // Add food stores servings as grams/100, so 150 g is 1.5.
        let rebuilt = FoodAPI.recentSearchResult(
            entryID: "yogurt-150",
            name: "Greek yogurt",
            barcode: nil,
            servings: 1.5,
            nutrients: logged
        )

        XCTAssertEqual(rebuilt.loggedCalories, 123, accuracy: 0.001,
                       "Recent must display the last logged 123 kcal, not the 82 kcal/100 g figure")
        XCTAssertEqual(rebuilt.loggedGrams, 150, accuracy: 0.001,
                       "Recent must recover the 150 g portion")
        XCTAssertEqual(rebuilt.result.servingGrams ?? 0, 150, accuracy: 0.001)
        XCTAssertEqual(rebuilt.result.per100g.calories, 82, accuracy: 0.001,
                       "per-100 g density must stay 82 kcal, not the 123 kcal portion total")
        XCTAssertTrue(rebuilt.result.id.hasPrefix("recent:"))
    }

    func testReloggingRecentPortionKeeps123kcal() {
        let logged = loggedYogurt150g()
        let rebuilt = FoodAPI.recentSearchResult(
            entryID: "yogurt-150",
            name: "Greek yogurt",
            barcode: nil,
            servings: 1.5,
            nutrients: logged
        )

        // Opening Recent uses the recovered serving (150 g) at 1 serving.
        let relogged = FoodAPI.nutrients(forServing: rebuilt.result, servings: 1)
        XCTAssertEqual(relogged.calories, 123, accuracy: 0.001)
        XCTAssertEqual(relogged.protein, logged.protein, accuracy: 0.001)
        XCTAssertEqual(relogged.carbs, logged.carbs, accuracy: 0.001)
        XCTAssertEqual(relogged.fat, logged.fat, accuracy: 0.001)

        // The same amount in grams, which is how the editor opens.
        let reloggedGrams = FoodAPI.nutrients(per100g: rebuilt.result.per100g, grams: 150)
        XCTAssertEqual(reloggedGrams.calories, 123, accuracy: 0.001)
    }

    func testAdjustingGramsAfterRecentRelogUsesTruePer100gMath() {
        let rebuilt = FoodAPI.recentSearchResult(
            entryID: "yogurt-150",
            name: "Greek yogurt",
            barcode: nil,
            servings: 1.5,
            nutrients: loggedYogurt150g()
        )

        let at100 = FoodAPI.nutrients(per100g: rebuilt.result.per100g, grams: 100)
        let at200 = FoodAPI.nutrients(per100g: rebuilt.result.per100g, grams: 200)
        XCTAssertEqual(at100.calories, 82, accuracy: 0.001)
        XCTAssertEqual(at200.calories, 164, accuracy: 0.001)

        // The build 31 fake (portion totals as per-100 g, 100 g serving)
        // would have scaled 150 g to 184.5 kcal. True density stays 123.
        let fakePer100g = loggedYogurt150g()
        let fakeAt150 = FoodAPI.nutrients(per100g: fakePer100g, grams: 150)
        XCTAssertEqual(fakeAt150.calories, 184.5, accuracy: 0.001)
        XCTAssertNotEqual(fakeAt150.calories, 123, accuracy: 0.001)
    }

    func testDayTotalAddsReloggedPortion() {
        let day = NutrientSet(calories: 1590, protein: 90, carbs: 160, fat: 50)
        let rebuilt = FoodAPI.recentSearchResult(
            entryID: "yogurt-150",
            name: "Greek yogurt",
            barcode: nil,
            servings: 1.5,
            nutrients: loggedYogurt150g()
        )
        let added = FoodAPI.nutrients(forServing: rebuilt.result, servings: 1)
        let total = day + added

        XCTAssertEqual(added.calories, 123, accuracy: 0.001)
        XCTAssertEqual(1590 + 123, 1713)
        XCTAssertEqual(total.calories, 1713, accuracy: 0.001,
                       "1,590 kcal already logged plus the 123 kcal re-log must total 1,713")
        XCTAssertEqual(total.protein, 90 + added.protein, accuracy: 0.001)
    }

    func testOlderCustomFoodServingStillRecoversGrams() {
        // Older custom-food logs stored servings as multiples of the
        // food's own serving (2 × 30 g = 60 g), not grams/100.
        let per100g = NutrientSet(calories: 200, protein: 20, carbs: 10, fat: 8)
        let logged = FoodAPI.nutrients(per100g: per100g, grams: 60)
        let grams = FoodAPI.loggedGrams(
            servings: 2,
            nutrients: logged,
            customServingGrams: 30,
            customPer100g: per100g
        )
        XCTAssertEqual(grams, 60, accuracy: 0.001)

        let rebuilt = FoodAPI.recentSearchResult(
            entryID: "bar-60",
            name: "Protein bar",
            barcode: "012345678905",
            servings: 2,
            nutrients: logged,
            customServingGrams: 30,
            customPer100g: per100g
        )
        XCTAssertEqual(rebuilt.loggedGrams, 60, accuracy: 0.001)
        XCTAssertEqual(rebuilt.loggedCalories, logged.calories, accuracy: 0.001)
        let relogged = FoodAPI.nutrients(per100g: rebuilt.result.per100g, grams: 60)
        XCTAssertEqual(relogged.calories, logged.calories, accuracy: 0.001)
        let at100 = FoodAPI.nutrients(per100g: rebuilt.result.per100g, grams: 100)
        XCTAssertEqual(at100.calories, 200, accuracy: 0.001)
    }

    func testManualEntryDefaultServingKeepsLoggedCalories() {
        // Seeded and manual logs leave servings at the default 1 and
        // keep no gram weight. Recent treats that portion as 100 g so
        // re-logging still writes the same calories.
        let logged = NutrientSet(calories: 420, protein: 18, carbs: 30, fat: 24)
        let rebuilt = FoodAPI.recentSearchResult(
            entryID: "manual-1",
            name: "2 eggs, toast with butter",
            barcode: nil,
            servings: 1,
            nutrients: logged
        )
        XCTAssertEqual(rebuilt.loggedCalories, 420, accuracy: 0.001)
        XCTAssertEqual(rebuilt.loggedGrams, 100, accuracy: 0.001)
        let relogged = FoodAPI.nutrients(forServing: rebuilt.result, servings: 1)
        XCTAssertEqual(relogged.calories, 420, accuracy: 0.001)
    }
}
