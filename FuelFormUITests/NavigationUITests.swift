import XCTest

/// Navigation audit tests (Dec 2, 2026): every presented view must
/// have a visible back/dismiss control, and leaving an entry sheet
/// with typed input must ask before discarding. Covers the screens
/// that failed the audit: the water log sheet (no control at all),
/// onboarding (no Back on later steps), and the typed-food discard
/// confirmation. The Watch workout Close control has no UI test
/// target here (watch UI tests are not in this scheme).
final class NavigationUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    /// Onboarding: the goal step has no Back (nowhere to go back
    /// to); step 2 (Weight) shows one, and tapping it returns to
    /// step 1 — with the weight typed on step 2 still in the field
    /// when the user comes forward again (all step state lives in
    /// OnboardingView, so Back never deletes input).
    func testOnboardingBackButtonAppearsAfterFirstStepAndReturns() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Back"].exists,
                       "Goal step should not offer Back")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        let back = app.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5),
                      "Weight step must show a Back button")
        let field = app.textFields["Current weight"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("180")
        back.tap()
        let backGone = NSPredicate(format: "exists == false")
        expectation(for: backGone, evaluatedWith: back)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 5),
                      "Back must return to the goal step")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "180",
                       "Weight typed before Back must still be in the field")
    }

    /// Water log sheet (opened from Quick Log): before the fix it
    /// had no dismiss control at all. It must show Cancel, and
    /// Cancel must return to the Quick Log sheet (which itself has
    /// Close, not Cancel).
    func testWaterLogSheetHasCancelControl() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Quick log"].waitForExistence(timeout: 10))
        app.buttons["Quick log"].tap()
        XCTAssertTrue(app.staticTexts["Quick log"].waitForExistence(timeout: 5))
        app.buttons["Add water (250 ml)"].tap()
        XCTAssertTrue(app.staticTexts["Water"].waitForExistence(timeout: 5))
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5),
                      "Water log sheet must have a Cancel control")
        cancel.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5),
                      "Cancel should return to the Quick Log sheet")
        XCTAssertFalse(app.buttons["Cancel"].exists,
                       "Water sheet should be dismissed")
    }

    /// Typed food with text entered: Cancel must ask before
    /// discarding. Keep editing returns to the sheet; a second
    /// Cancel followed by Discard leaves the sheet.
    func testTypedFoodCancelWithTextAsksBeforeDiscarding() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()
        app.buttons["Type a meal"].tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2 eggs and toast")
        app.buttons["Cancel"].tap()
        let discard = app.buttons["Discard meal"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5),
                      "Cancel with typed text must ask before discarding")
        app.buttons["Keep editing"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5),
                      "Keep editing must return to the meal sheet")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(app.buttons["Type a meal"].waitForExistence(timeout: 5),
                      "Discard should return to the Log tab")
    }

    /// Log weight with no input: Cancel dismisses immediately, with
    /// no confirmation dialog in the way.
    func testLogWeightCancelDismissesCleanSheetWithoutDialog() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()
        app.buttons["Log weight"].tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(app.buttons["Type a workout"].waitForExistence(timeout: 5),
                      "Clean Cancel should return straight to the Log tab")
        XCTAssertFalse(app.buttons["Discard entry"].exists,
                       "No discard dialog should appear for an empty sheet")
    }

    /// Quick Log sheet itself: Close exists and dismisses it.
    func testQuickLogSheetHasCloseControl() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Quick log"].waitForExistence(timeout: 10))
        app.buttons["Quick log"].tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5),
                      "Quick Log sheet must have a Close control")
        close.tap()
        let titleGone = NSPredicate(format: "exists == false")
        expectation(for: titleGone, evaluatedWith: app.staticTexts["Quick log"])
        waitForExpectations(timeout: 5)
    }
}
