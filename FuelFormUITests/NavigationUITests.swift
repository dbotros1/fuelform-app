import XCTest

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
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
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
