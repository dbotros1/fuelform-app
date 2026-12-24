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

    private func nutritionTotalKcal(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9,]+ kcal")).firstMatch
        guard el.waitForExistence(timeout: 10) else { return nil }
        return Int(el.label
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " kcal", with: ""))
    }

    private func displayedGrams(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9]+ g")).firstMatch
        guard el.exists else { return nil }
        return Int(el.label.replacingOccurrences(of: " g", with: ""))
    }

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

    private func dismissSearch(_ app: XCUIApplication) {
        let field = app.searchFields.firstMatch
        func sheetGone(timeout: TimeInterval) -> Bool {
            let gone = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: field)
            return XCTWaiter.wait(for: [gone], timeout: timeout) == .completed
        }
        let close = app.buttons["close"]
        if close.waitForExistence(timeout: 3) {
            close.tap()
            if sheetGone(timeout: 3) { return }
        }
        let cancel = app.buttons["Cancel"]
        if cancel.waitForExistence(timeout: 3) {
            cancel.tap()
            if sheetGone(timeout: 3) { return }
        }
        if field.exists {
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
            let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            top.press(forDuration: 0.1, thenDragTo: bottom)
        }
        XCTAssertTrue(sheetGone(timeout: 5),
                      "dismissing search must close the search sheet")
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

    private func settledTotalKcal(_ app: XCUIApplication) -> Int? {
        var last = nutritionTotalKcal(app)
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = nutritionTotalKcal(app)
            if now == last { return now }
            last = now
        }
        return last
    }

    func testSearchAddAndSeeEntry() {
        let app = launchSeeded()
        XCTAssertTrue(app.tabBars.buttons["Nutrition"].waitForExistence(timeout: 10))
        // The Nutrition view is created by this tap and keeps
        // displaying this day for the rest of the test.
        let launchDay = Date()
        app.tabBars.buttons["Nutrition"].tap()
        let before = settledTotalKcal(app)
        XCTAssertNotNil(before, "Nutrition must show a day total before searching")
        let nextDayButton = app.buttons["Next day"]
        XCTAssertTrue(nextDayButton.waitForExistence(timeout: 5))
        nextDayButton.tap()
        let nextDayBefore = settledTotalKcal(app)
        XCTAssertNotNil(nextDayBefore, "Nutrition must show a day total for the next day")
        let previousDayButton = app.buttons["Previous day"]
        XCTAssertTrue(previousDayButton.waitForExistence(timeout: 5))
        previousDayButton.tap()
        XCTAssertEqual(settledTotalKcal(app), before,
                       "returning to the launch day must show its total again")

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
        if !app.navigationBars["Add food"].waitForExistence(timeout: 5),
           first.isHittable {
            first.tap()
        }
        XCTAssertTrue(app.navigationBars["Add food"].waitForExistence(timeout: 5),
                      "tapping a result must open the Add screen")

        let stepper = app.steppers.matching(
            NSPredicate(format: "label CONTAINS %@", "Amount in grams")).firstMatch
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

        let addButton = app.buttons["Add to Lunch"]
        var addSwipes = 0
        while !addButton.exists && addSwipes < 8 {
            app.swipeUp()
            addSwipes += 1
        }
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        // Which day the save is about to land on. Checked at the
        // last moment, immediately before the tap that saves.
        let crossedMidnight = !Calendar.current.isDate(Date(), inSameDayAs: launchDay)
        addButton.tap()

        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10),
                      "adding must return to the search sheet")
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g")).firstMatch
                .waitForExistence(timeout: 10),
                      "adding must return to the search sheet")
        dismissSearch(app)
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "cancelling search must return to the Log tab")

        app.tabBars.buttons["Nutrition"].tap()
        if crossedMidnight {
            // The entry landed on the next day; the tab is still
            // showing the launch day. Move it to the save day.
            let nextDayButton = app.buttons["Next day"]
            XCTAssertTrue(nextDayButton.waitForExistence(timeout: 5))
            nextDayButton.tap()
        }
        let baseline = crossedMidnight ? nextDayBefore : before
        let after = settledTotalKcal(app)
        XCTAssertNotNil(after)
        if let baseline, let after {
            XCTAssertLessThanOrEqual(abs(after - (baseline + entryKcal)), 1,
                                     "the day total must rise by the added \(entryKcal) kcal (was \(baseline), now \(after))")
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
        dismissSearch(app)
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "cancelling search must return to the Log tab")
    }
}
