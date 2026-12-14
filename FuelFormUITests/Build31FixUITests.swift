import XCTest

/// Regression tests for the build 31 fix round (Grok audit of
/// 1.0 (30) proof round 1, section B items 3, 4, 6, 7, 11, 12,
/// 13, 14, 15). Each test names the defect it would have caught.
final class Build31FixUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    @discardableResult
    private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                        maxSwipes: Int = 10) -> XCUIElement {
        var swipes = 0
        while !element.exists && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        return element
    }

    /// Item 7 + item 3: the Connect Apple Health step has exactly
    /// one primary (Connect Apple Health) and one secondary
    /// (Not now) — no "Start using FuelForm", no Skip — and
    /// finishing onboarding lands on Today with NO paywall opening
    /// by itself.
    func testOnboardingPermissionsStepAndNoPaywallAfter() {
        let app = launch([])
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        let weight = app.textFields["Current weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        weight.tap()
        weight.typeText("180")
        app.buttons["Continue"].tap()

        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Connect Apple Health"].waitForExistence(timeout: 5),
                      "the permissions step keeps its one primary action")
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 5),
                      "the permissions step keeps its one secondary action")
        XCTAssertFalse(app.buttons["Start using FuelForm"].exists,
                       "the duplicate third action must be gone")
        XCTAssertFalse(app.buttons["Skip"].exists,
                       "no Skip beside Not now on the permissions step")

        app.buttons["Not now"].tap()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10),
                      "Not now must continue to Today")
        // Give the old auto-open time to have fired (it used a
        // 600 ms delay): the paywall must never appear unasked.
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(app.staticTexts["Know your true deficit."].exists,
                       "the paywall must not open by itself after onboarding")
    }

    /// Item 4: on launch Today never shows a wrong surplus from a
    /// zero-burn placeholder, and the Eaten / Burned / Remaining
    /// values are never under the quick-log (+) button.
    func testTodayHasNoWrongFlashAndStatsAreNotCovered() {
        let app = launch(["-seedHistory"])
        // Poll the first seconds: whenever a zone label is up, the
        // burn behind it must already be real (not the old "0").
        let burned = app.staticTexts["today.burnedValue"]
        for _ in 0..<24 {
            if app.staticTexts["Surplus"].exists {
                XCTAssertNotEqual(burned.label, "0",
                                  "a surplus from a zero-burn placeholder must never render")
                XCTAssertNotEqual(burned.label, "—",
                                  "a zone must not render before its burn exists")
            }
            if app.staticTexts["today.heroValue"].exists { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(app.staticTexts["today.heroValue"].waitForExistence(timeout: 10),
                      "the hero number appears once the burn has loaded")
        let remaining = app.staticTexts["today.remainingValue"]
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        XCTAssertFalse(remaining.label.isEmpty)
        XCTAssertTrue(remaining.label.allSatisfy { $0.isNumber },
                      "the Remaining value must be fully readable digits, got '\(remaining.label)'")
        let quickLog = app.buttons["Quick log"]
        XCTAssertTrue(quickLog.waitForExistence(timeout: 5))
        XCTAssertFalse(remaining.frame.intersects(quickLog.frame),
                       "the + button must never cover the Remaining value")
        let eaten = app.staticTexts["today.eatenValue"]
        XCTAssertTrue(eaten.exists)
        XCTAssertFalse(eaten.frame.intersects(quickLog.frame),
                       "the + button must never cover the Eaten value")
    }

    /// Item 4, the fresh-profile case: right after onboarding,
    /// Today's stats row sits exactly where the floating button
    /// used to cover it — the first build 31 check 11 recording
    /// caught "2765" rendered as "276" even with the button in a
    /// safe-area inset (the inset did not displace content in
    /// this TabView; the button now lives in a fixed band below
    /// the scroll view). The row rests at the fold in this
    /// state; after the user's one small scroll it must sit
    /// fully in the open with the button nowhere near it.
    func testFreshTodayStatsAreNotCovered() {
        let app = launch([])
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        let weight = app.textFields["Current weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        weight.tap()
        weight.typeText("180")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 5))
        app.buttons["Not now"].tap()
        let remaining = app.staticTexts["today.remainingValue"]
        XCTAssertTrue(remaining.waitForExistence(timeout: 10),
                      "the fresh Today must show the Remaining value")
        let quickLog = app.buttons["Quick log"]
        XCTAssertTrue(quickLog.waitForExistence(timeout: 5))
        // In the fresh state the stats row rests at the fold
        // above the band; one small scroll brings it fully into
        // the open (what the user does). From there the button —
        // in its own fixed band below the scroll view — must
        // not touch any of the three values.
        let todayScroll = app.scrollViews.firstMatch
        let dragStart = todayScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
        let dragEnd = todayScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        dragStart.press(forDuration: 0.1, thenDragTo: dragEnd)
        XCTAssertFalse(remaining.frame.intersects(quickLog.frame),
                       "the + button must never cover the Remaining value, fresh state included")
        let eaten = app.staticTexts["today.eatenValue"]
        XCTAssertTrue(eaten.exists)
        XCTAssertFalse(eaten.frame.intersects(quickLog.frame),
                       "the + button must never cover the Eaten value, fresh state included")
        let burned = app.staticTexts["today.burnedValue"]
        XCTAssertTrue(burned.exists)
        XCTAssertFalse(burned.frame.intersects(quickLog.frame),
                       "the + button must never cover the Burned value, fresh state included")
    }

    /// Items 14 + 6: Profile and Help both show the full version
    /// with build, read from the bundle ("1.0 (31)"), and Help
    /// prints the support email as visible text.
    func testVersionAndSupportEmailAreVisibleText() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Profile"].tap()
        // The footer row is a combined accessibility element
        // (not a button); its label is "FuelForm version 1.0 (31)".
        let versionRow = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "1.0 (31)")).firstMatch
        reveal(versionRow, in: app)
        XCTAssertTrue(versionRow.waitForExistence(timeout: 5),
                      "Profile must show the full version with build")

        let help = app.buttons["profile.helpRow"]
        reveal(help, in: app)
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        let email = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "daniel.samir1@gmail.com")).firstMatch
        reveal(email, in: app, maxSwipes: 6)
        XCTAssertTrue(email.waitForExistence(timeout: 5),
                      "Help must print the support email as visible text")
        let helpVersion = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "1.0 (31)")).firstMatch
        reveal(helpVersion, in: app, maxSwipes: 8)
        XCTAssertTrue(helpVersion.waitForExistence(timeout: 5),
                      "Help must show the same full version")
    }

    /// Item 6 (Terms): the Terms of Use contact area prints the
    /// support email as text.
    func testTermsContactShowsSupportEmail() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Profile"].tap()
        let terms = app.buttons["profile.termsRow"]
        reveal(terms, in: app)
        XCTAssertTrue(terms.waitForExistence(timeout: 5))
        terms.tap()
        let email = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "daniel.samir1@gmail.com")).firstMatch
        reveal(email, in: app, maxSwipes: 14)
        XCTAssertTrue(email.waitForExistence(timeout: 5),
                      "the Terms contact area must print the support email")
    }

    /// Item 15: the WHOOP screen's Connect action is a full-width
    /// primary button with an explanation, not a small text link.
    func testWhoopConnectIsAFullWidthPrimaryButton() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Profile"].tap()
        let whoopRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "WHOOP")).firstMatch
        reveal(whoopRow, in: app)
        XCTAssertTrue(whoopRow.waitForExistence(timeout: 5))
        whoopRow.tap()
        let connect = app.buttons["Connect WHOOP"]
        XCTAssertTrue(connect.waitForExistence(timeout: 8),
                      "the WHOOP screen must offer Connect WHOOP")
        XCTAssertTrue(app.staticTexts["Connect your WHOOP to bring recovery, strain, sleep, and total daily burn into your deficit numbers."].exists,
                      "the screen must explain what connecting adds")
        XCTAssertGreaterThan(connect.frame.width, 280,
                             "Connect WHOOP must be a full-width primary button, not a text link")
    }

    // MARK: - Food search items (live search, like FoodSearchUITests)

    private func openSearch(_ app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons["Food"].tap()
        let row = app.buttons["Search foods"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        return field
    }

    /// Bounded one-time retry for live-search waits:
    /// Codemagic's simulators intermittently lose network
    /// entirely — the app process logs NSURLError -1009 ("Not
    /// Connected to the Internet") throughout the failing cells
    /// of ios-tests runs 86-90, while the same searches pass in
    /// cells with connectivity. A human tester whose search died
    /// with the network would search again; every assertion
    /// after the retry is unchanged.
    private func runSearchRetryingOnce(_ app: XCUIApplication, _ field: XCUIElement,
                                       _ text: String, until element: XCUIElement) {
        runSearch(app, field, text)
        if !element.waitForExistence(timeout: 30) {
            let clear = app.searchFields.buttons["Clear text"]
            if clear.waitForExistence(timeout: 2) {
                clear.tap()
            } else {
                field.tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
            }
            runSearch(app, field, text)
        }
    }

    private func runSearch(_ app: XCUIApplication, _ field: XCUIElement, _ text: String) {
        field.tap()
        field.typeText(text)
        let searchKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label ==[c] %@", "Search")).firstMatch
        if searchKey.waitForExistence(timeout: 3) { searchKey.tap() }
    }

    /// Items 13 + 11: a portion chip sets 150 g in ONE tap, and
    /// after logging, Recent shows that portion's own calories —
    /// not the per-100 g figure.
    func testPortionChipAndRecentShowsLastLoggedCalories() {
        let app = launch(["-seedHistory"])
        let field = openSearch(app)
        let results = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g"))
        let first = results.firstMatch
        runSearchRetryingOnce(app, field, "greek yogurt", until: first)
        XCTAssertTrue(first.waitForExistence(timeout: 30),
                      "live search must return results for 'greek yogurt'")
        first.tap()
        XCTAssertTrue(app.navigationBars["Add food"].waitForExistence(timeout: 5))
        let gramsSegment = app.buttons["Grams"]
        if gramsSegment.waitForExistence(timeout: 5), !gramsSegment.isSelected {
            gramsSegment.tap()
        }
        // One tap on the chip: 100 g → 150 g.
        let chip = app.buttons["Set amount to 150 g"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5),
                      "common amounts must be offered as one-tap chips")
        chip.tap()
        let gramsText = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "150 g")).firstMatch
        XCTAssertTrue(gramsText.waitForExistence(timeout: 5),
                      "one chip tap must set the amount to 150 g")
        // The calories for this amount, from the nutrition panel.
        let panel = app.staticTexts["Nutrition for this amount"]
        reveal(panel, in: app, maxSwipes: 4)
        let kcalElement = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9,]+ kcal")).firstMatch
        XCTAssertTrue(kcalElement.waitForExistence(timeout: 5))
        let entryKcal = kcalElement.label
        let addButton = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Add to ")).firstMatch
        reveal(addButton, in: app, maxSwipes: 8)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        // Reopen search: the Recent row for this food must show
        // the logged portion's calories.
        let close = app.buttons["close"]
        if close.waitForExistence(timeout: 3) { close.tap() }
        let cancel = app.buttons["Cancel"]
        if app.searchFields.firstMatch.exists, cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        }
        let row = app.buttons["Search foods"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        let recentRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", entryKcal)).firstMatch
        reveal(recentRow, in: app, maxSwipes: 4)
        XCTAssertTrue(recentRow.waitForExistence(timeout: 5),
                      "Recent must show the last logged portion's calories (\(entryKcal))")
    }

    /// Item 12: clearing a no-results query clears the "No
    /// matches" message and brings Recent back; the message's
    /// custom-food offer is a real button.
    func testClearingQueryClearsNoMatches() {
        let app = launch(["-seedHistory"])
        let field = openSearch(app)
        let noMatches = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "No matches")).firstMatch
        runSearchRetryingOnce(app, field, "zzzzqqq", until: noMatches)
        XCTAssertTrue(noMatches.waitForExistence(timeout: 30),
                      "a no-results search must show the plain-language message")
        XCTAssertTrue(app.buttons["Create a custom food"].exists,
                      "the custom food offer must be a tappable button")
        // Clear the query.
        let clear = app.searchFields.buttons["Clear text"]
        if clear.waitForExistence(timeout: 3) {
            clear.tap()
        } else {
            field.tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        }
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: noMatches)
        // 15 s, not 5: run 81's simulator propagated the tree
        // change slower than 5 s after the Clear text tap (the
        // same assertion passed in the check 13 journey).
        XCTAssertTrue(XCTWaiter.wait(for: [gone], timeout: 15) == .completed,
                      "clearing the query must clear the No matches message")
        let recent = app.staticTexts["Recent"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5),
                      "clearing the query must show Recent again")
    }
}
