import XCTest

/// Guideline 5.1.1(iv): the HealthKit priming message must have
/// exactly one way forward — Connect Apple Health — straight into
/// HKHealthStore.requestAuthorization. No Not now, Close, Skip,
/// Later, or swipe-to-dismiss before that system request.
final class HealthPrimingUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    /// Onboarding's last step is the priming screen. Connect is
    /// the only action; Not now and the other delay controls are
    /// gone. Tapping Connect is what finishes onboarding.
    func testOnboardingPrimingHasSinglePathIntoSystemRequest() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        app.buttons["Continue"].tap()

        continueThroughHealthPriming(app)
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10),
                      "the system HealthKit request must be the path that finishes onboarding")
    }

    /// Profile's Apple Health sheet is the same priming message.
    /// It must not offer Not now or Close, a swipe must not
    /// dismiss it, and Connect is the only way into the system
    /// request. After that request returns, Profile is back.
    func testProfilePrimingSheetHasSinglePathAndCannotSwipeDismiss() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()

        let healthRow = app.buttons["profile.appleHealthRow"]
        var swipes = 0
        while !healthRow.exists && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(healthRow.waitForExistence(timeout: 5))
        healthRow.tap()

        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5),
                      "the permission flow must present its explanation")
        XCTAssertTrue(app.buttons["Connect Apple Health"].exists)
        XCTAssertFalse(app.buttons["Not now"].exists)
        XCTAssertFalse(app.buttons["Close"].exists)
        XCTAssertFalse(app.buttons["Skip"].exists)
        XCTAssertFalse(app.buttons["Later"].exists)

        // Interactive dismiss is disabled: a sheet swipe must
        // leave the priming message on screen.
        app.swipeDown()
        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 3),
                      "the HealthKit priming sheet must not swipe-dismiss before the system request")
        XCTAssertTrue(app.buttons["Connect Apple Health"].exists)

        continueThroughHealthPriming(app)
        XCTAssertTrue(app.buttons["profile.appleHealthRow"].waitForExistence(timeout: 8),
                      "after the system request the sheet must return to Profile")
    }
}
