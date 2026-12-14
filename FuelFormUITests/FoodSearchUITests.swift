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
        XCTAssertTrue(app.tabBars.buttons["Food"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Food"].tap()
        let searchRow = app.buttons["Search foods"]
        XCTAssertTrue(searchRow.waitForExistence(timeout: 5))
        searchRow.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10),
                      "the search sheet must present its search field")
    }

    /// Leaves the search sheet, back to the Food tab.
    /// Build 42's failure hierarchy is decisive about how this
    /// sheet dismisses on this OS: there is NO "Cancel" button
    /// anywhere in the tree (zero occurrences in the build 41,
    /// build 42 early, and build 42 failure hierarchies) and no
    /// "Search foods" navigation bar either — the sheet's only
    /// dismissal control is the 'close' button (the ✕ beside the
    /// search field). The old helper only ever tried Cancel
    /// buttons and fallbacks gated on that navigation bar, so
    /// after a successful add it never dismissed the sheet at
    /// all: build 42's activity log shows the Cancel poll running
    /// the full 3 s timeout, the sheet absorbing the Nutrition
    /// tab tap, and the after-total read finding no "N kcal"
    /// text (line 232). So: tap 'close' first, keep a Cancel
    /// attempt for states that offer one, drag down if the field
    /// is still up, and finally assert the sheet is actually
    /// gone — the callers' "Search foods" existence check passes
    /// vacuously while the sheet is up, because the Log screen
    /// sits in the tree underneath it.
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

    /// Bounded one-time retry for live-search waits:
    /// Codemagic's simulators intermittently lose network
    /// entirely — the app process logs NSURLError -1009 ("Not
    /// Connected to the Internet") throughout the failing cells
    /// of ios-tests runs 86-90, while the same searches pass in
    /// cells with connectivity. A human tester whose search died
    /// with the network would search again; every assertion
    /// after the retry is unchanged.
    private func runQueryRetryingOnce(_ app: XCUIApplication, _ query: String,
                                      until element: XCUIElement) {
        runQuery(app, query)
        if !element.waitForExistence(timeout: 30) {
            let field = app.searchFields.firstMatch
            let clear = app.searchFields.buttons["Clear text"]
            if clear.waitForExistence(timeout: 2) {
                clear.tap()
            } else {
                field.tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
            }
            runQuery(app, query)
        }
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

    /// The day total, read until two consecutive reads agree.
    /// A day shift or a just-saved entry updates the header
    /// through the accessibility tree a beat after the tap, and
    /// a single read can catch the stale value.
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

    /// Search "greek yogurt", take the first result, set the
    /// amount to 150 g on the stepper, add it, and prove the entry
    /// landed: it is listed in Nutrition under the result's name
    /// with the calorie total the Add screen computed, and the
    /// day's Nutrition total rose by that amount.
    ///
    /// Midnight: the save files the entry under the day on the
    /// clock when Add is tapped (AddFoodView.save stamps
    /// Date()), while the Nutrition tab displays the day it was
    /// first opened — its `day` is @State and survives tab
    /// switches. This test takes ~90 s (live search plus ~25
    /// stepper taps), so a run that starts in the last ~90 s
    /// before midnight saves onto the next day and then reads
    /// the total of the day still on screen: build 50 started
    /// 23:59:31 UTC, saved at 00:00:41, and read the previous
    /// day's unchanged 1,590. Baselines for both days are read
    /// up front, and the final read uses the baseline of the
    /// day the save actually landed on.
    func testSearchAddAndSeeEntry() {
        let app = launchSeeded()
        XCTAssertTrue(app.tabBars.buttons["Food"].waitForExistence(timeout: 10))
        // The Food view is created by this tap and keeps
        // displaying this day for the rest of the test.
        let launchDay = Date()
        app.tabBars.buttons["Food"].tap()
        let before = settledTotalKcal(app)
        XCTAssertNotNil(before, "Food must show a day total before searching")
        // Baseline for the next day too: if the save lands
        // there (midnight crossed mid-test), that is the total
        // the entry must rise from — read live, so any entries
        // already on that day are accounted for.
        let nextDayButton = app.buttons["Next day"]
        XCTAssertTrue(nextDayButton.waitForExistence(timeout: 5))
        nextDayButton.tap()
        let nextDayBefore = settledTotalKcal(app)
        XCTAssertNotNil(nextDayBefore, "Food must show a day total for the next day")
        let previousDayButton = app.buttons["Previous day"]
        XCTAssertTrue(previousDayButton.waitForExistence(timeout: 5))
        previousDayButton.tap()
        XCTAssertEqual(settledTotalKcal(app), before,
                       "returning to the launch day must show its total again")

        openSearch(app)
        let results = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g"))
        let first = results.firstMatch
        runQueryRetryingOnce(app, "greek yogurt", until: first)
        XCTAssertTrue(first.waitForExistence(timeout: 30),
                      "live search must return results for 'greek yogurt'")
        // The row's texts, in order: name, brand/serving, kcal/100g.
        let name = first.staticTexts.element(boundBy: 0).label
        XCTAssertFalse(name.isEmpty, "the first result must have a name")
        first.tap()
        if !app.navigationBars["Add food"].waitForExistence(timeout: 5),
           first.isHittable {
            // The first tap can be absorbed while the search
            // keyboard is still up; the row is still on screen and
            // the Add sheet never opened, so tap it once more.
            first.tap()
        }
        XCTAssertTrue(app.navigationBars["Add food"].waitForExistence(timeout: 5),
                      "tapping a result must open the Add screen")

        // Add screen: drive the grams stepper to 150 g. The
        // stepper moves in 5 g steps from the result's serving
        // size; if that size is not a multiple of 5, 150 is not on
        // the lattice and the nearest reachable amount is used —
        // the calorie assertions below read the app's own computed
        // total, so they stay exact either way.
        // SwiftUI composes the stepper's accessibility label from
        // its value text and the app's label — build 39's failure
        // snapshot shows the element as '30 g, Amount in grams' —
        // so an exact subscript match can never find it. Match on
        // the label containing the control's name instead.
        // A food with a serving size opens in servings; switch to
        // grams for the exact amount this test sets.
        let gramsSegment = app.buttons["Grams"]
        if gramsSegment.waitForExistence(timeout: 5), !gramsSegment.isSelected {
            gramsSegment.tap()
        }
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

        // The meal picker defaults by time of day, so the button
        // reads "Add to" plus that meal. The
        // Add button sits in the form's last section, below the
        // Meal picker; build 40's failure hierarchy shows the
        // form at 0% scroll ("2 pages") with the Meal row as the
        // last materialized cell — a SwiftUI Form does not create
        // the rows below the fold, so the button is not in the
        // tree until the form is scrolled. Scroll it into the
        // tree the same way PhotoLog scrolls to Save estimate.
        let addButton = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Add to ")).firstMatch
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

        // Adding dismisses only the Add sheet; the search sheet is
        // still up. Cancel out of it, back to the Food tab.
        // Build 41: do NOT check for a "Search foods" navigation
        // bar — the sheet has none in the accessibility tree on
        // this OS (its failure hierarchy contains only the 'Log'
        // bar underneath, while the sheet itself is fully back:
        // results list and search field, Add sheet gone; the
        // activity log shows the old check polling that bar for
        // the full 5 s and never finding it, and the recording's
        // final frames show the results list). Prove the return
        // by the sheet's own elements instead: its search field
        // and a result row.
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10),
                      "adding must return to the search sheet")
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g")).firstMatch
                .waitForExistence(timeout: 10),
                      "adding must return to the search sheet")
        dismissSearch(app)
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "cancelling search must return to the Food tab")

        app.tabBars.buttons["Food"].tap()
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
            // ±1: the header total is the rounded sum of every
            // entry's exact calories, so a rounded entry value can
            // move the rounded total by one less than itself.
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

    /// A nonsense query returns no results from either provider:
    /// the designed empty-result message appears, no result rows
    /// exist, and the searching indicator does not hang.
    func testSearchNoResultsShowsEmptyState() {
        let app = launchSeeded()
        openSearch(app)
        let empty = app.staticTexts["No matches. Try a simpler name, or create a custom food."]
        runQueryRetryingOnce(app, "zzzzqqq", until: empty)
        XCTAssertTrue(empty.waitForExistence(timeout: 30),
                      "a nonsense query must land on the designed no-matches message")
        XCTAssertFalse(app.staticTexts["Searching USDA and Open Food Facts…"].exists,
                       "the searching indicator must not hang after results resolve")
        XCTAssertEqual(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g")).count, 0,
                       "a nonsense query must produce no result rows")
        dismissSearch(app)
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "cancelling search must return to the Food tab")
    }
}
