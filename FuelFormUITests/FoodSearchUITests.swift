import XCTest

/// Food search, end to end (audit gap G1): the search → add flow
/// is the first thing most testers do, and before this file no UI
/// test ever typed in the search field — the API layer was unit
/// tested with a stubbed session, but the save itself (pick a
/// result, set the amount, tap Add, find the entry in Nutrition)
/// was never completed by a test.
///
/// Determinism note: FoodAPI's stub seam (FoodAPI.session) is an
/// in-process unit-test seam; a UI test runs in a separate process
/// and cannot install it, and the app has no launch-argument food
/// mock. These tests therefore run against the live USDA / Open
/// Food Facts search and derive every expectation from what the
/// UI itself displays (the result's per-100 g calories, the grams
/// shown on the stepper, the calorie total the Add screen
/// computes), so they hold whichever product comes back first.
final class FoodSearchUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchSeeded() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory"]
        app.launch()
        return app
    }

    /// The day total at the top of the Nutrition tab ("1,770 kcal").
    /// It is the first "N kcal" text in the list — the header row
    /// sits above every meal section.
    private func nutritionTotalKcal(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9,]+ kcal")).firstMatch
        guard el.waitForExistence(timeout: 10) else { return nil }
        return Int(el.label
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " kcal", with: ""))
    }

    /// The grams currently shown beside the amount stepper on the
    /// Add screen ("150 g"). Macro rows use one-decimal values
    /// ("17.0 g"), so the integer-only pattern matches just this.
    private func displayedGrams(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9]+ g")).firstMatch
        guard el.exists else { return nil }
        return Int(el.label.replacingOccurrences(of: " g", with: ""))
    }

    /// The "Nutrition for this amount" calorie total on the Add
    /// screen — the exact value the save will store, computed by
    /// the app from the unrounded per-100 g numbers.
    private func displayedCalories(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9,]+ kcal")).firstMatch
        guard el.exists else { return nil }
        return Int(el.label
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " kcal", with: ""))
    }

    private func openSearch(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()
        let searchRow = app.buttons["Search foods"]
        XCTAssertTrue(searchRow.waitForExistence(timeout: 5))
        searchRow.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10),
                      "the search sheet must present its search field")
    }

    private func runQuery(_ app: XCUIApplication, _ query: String) {
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText(query)
        let searchKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label ==[c] %@", "Search")).firstMatch
        if searchKey.waitForExistence(timeout: 3) {
            searchKey.tap()
        } else {
            field.typeText("\n")
        }
    }

    /// Search "greek yogurt", take the first result, set the
    /// amount to 150 g on the stepper, add it, and prove the entry
    /// landed: it is listed in Nutrition under the result's name
    /// with the calorie total the Add screen computed, and the
    /// day's Nutrition total rose by that amount.
    func testSearchAddAndSeeEntry() {
        let app = launchSeeded()
        XCTAssertTrue(app.tabBars.buttons["Nutrition"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Nutrition"].tap()
        let before = nutritionTotalKcal(app)
        XCTAssertNotNil(before, "Nutrition must show a day total before searching")

        openSearch(app)
        runQuery(app, "greek yogurt")

        let results = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g"))
        let first = results.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 30),
                      "live search must return results for 'greek yogurt'")
        // The row's texts, in order: name, brand/serving, kcal/100g.
        let name = first.staticTexts.element(boundBy: 0).label
        XCTAssertFalse(name.isEmpty, "the first result must have a name")
        first.tap()

        // Add screen: drive the grams stepper to 150 g. The
        // stepper moves in 5 g steps from the result's serving
        // size; if that size is not a multiple of 5, 150 is not on
        // the lattice and the nearest reachable amount is used —
        // the calorie assertions below read the app's own computed
        // total, so they stay exact either way.
        let stepper = app.steppers["Amount in grams"]
        XCTAssertTrue(stepper.waitForExistence(timeout: 10),
                      "the Add screen must offer the amount stepper")
        guard var grams = displayedGrams(app) else {
            XCTFail("the Add screen must show the current amount in grams")
            return
        }
        var attempts = 0
        while grams != 150 && attempts < 80 {
            let increment = grams < 150
            stepper.buttons[increment ? "Increment" : "Decrement"].tap()
            attempts += 1
            guard let now = displayedGrams(app) else { break }
            if (increment && now > 150) || (!increment && now < 150) {
                // Stepped over 150: not reachable for this food.
                // Step back to the nearer amount and keep it.
                stepper.buttons[increment ? "Decrement" : "Increment"].tap()
                grams = displayedGrams(app) ?? grams
                break
            }
            grams = now
        }
        XCTAssertLessThanOrEqual(abs(grams - 150), 5,
                                 "the amount must be set to (or nearest) 150 g, got \(grams) g")
        guard let entryKcal = displayedCalories(app) else {
            XCTFail("the Add screen must show the calorie total for the chosen amount")
            return
        }
        XCTAssertGreaterThan(entryKcal, 0)

        // The meal picker defaults to Lunch on this screen.
        let addButton = app.buttons["Add to Lunch"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        // Adding dismisses only the Add sheet; the search sheet is
        // still up. Cancel out of it, back to the Log tab.
        XCTAssertTrue(app.navigationBars["Search foods"].waitForExistence(timeout: 5),
                      "adding must return to the search sheet")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "cancelling search must return to the Log tab")

        app.tabBars.buttons["Nutrition"].tap()
        let after = nutritionTotalKcal(app)
        XCTAssertNotNil(after)
        if let before, let after {
            // ±1: the header total is the rounded sum of every
            // entry's exact calories, so a rounded entry value can
            // move the rounded total by one less than itself.
            XCTAssertLessThanOrEqual(abs(after - (before + entryKcal)), 1,
                                     "the day total must rise by the added \(entryKcal) kcal (was \(before), now \(after))")
        }
        // The entry itself, under its search name, with the exact
        // calorie total the Add screen computed.
        let entryName = app.staticTexts[name]
        var swipes = 0
        while !entryName.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(entryName.exists,
                      "the added food must be listed in Nutrition under '\(name)'")
        XCTAssertTrue(app.staticTexts["\(entryKcal) kcal"].exists,
                      "the entry must show the \(entryKcal) kcal the Add screen computed")
    }

    /// A nonsense query returns no results from either provider:
    /// the designed empty-result message appears, no result rows
    /// exist, and the searching indicator does not hang.
    func testSearchNoResultsShowsEmptyState() {
        let app = launchSeeded()
        openSearch(app)
        runQuery(app, "zzzzqqq")

        let empty = app.staticTexts["No matches. Try a simpler name, or create a custom food."]
        XCTAssertTrue(empty.waitForExistence(timeout: 30),
                      "a nonsense query must land on the designed no-matches message")
        XCTAssertFalse(app.staticTexts["Searching USDA and Open Food Facts…"].exists,
                       "the searching indicator must not hang after results resolve")
        XCTAssertEqual(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g")).count, 0,
                       "a nonsense query must produce no result rows")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "cancelling search must return to the Log tab")
    }
}
