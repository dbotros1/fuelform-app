import XCTest

/// Shared HealthKit priming helpers (Guideline 5.1.1(iv)).
/// After the custom priming message the only way forward is
/// Connect Apple Health, which presents the system request.
/// UI tests that used to tap Not now now take that single path
/// and dismiss the system sheet if it appears.
extension XCTestCase {

    /// Asserts the priming screen has no skip/close/later control,
    /// then taps Connect Apple Health and clears the system prompt
    /// if the simulator presents one.
    func continueThroughHealthPriming(_ app: XCUIApplication,
                                      file: StaticString = #filePath,
                                      line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5),
                      "the HealthKit priming message must be on screen",
                      file: file, line: line)
        XCTAssertTrue(app.buttons["Connect Apple Health"].waitForExistence(timeout: 5),
                      "the priming screen's only way forward is Connect Apple Health",
                      file: file, line: line)
        XCTAssertFalse(app.buttons["Not now"].exists,
                       "HealthKit priming must not offer Not now",
                       file: file, line: line)
        XCTAssertFalse(app.buttons["Not Now"].exists,
                       "HealthKit priming must not offer Not Now",
                       file: file, line: line)
        XCTAssertFalse(app.buttons["Skip"].exists,
                       "HealthKit priming must not offer Skip",
                       file: file, line: line)
        XCTAssertFalse(app.buttons["Close"].exists,
                       "HealthKit priming must not offer Close",
                       file: file, line: line)
        XCTAssertFalse(app.buttons["Later"].exists,
                       "HealthKit priming must not offer Later",
                       file: file, line: line)
        app.buttons["Connect Apple Health"].tap()
        completeHealthKitSystemPromptIfPresent(app)
    }

    /// The system Health Access sheet is outside the priming view.
    /// Unsigned CI builds often skip it (no HealthKit entitlement);
    /// when it does appear, Don't Allow keeps the declined-Health
    /// persona the rest of the suite is written against.
    ///
    /// Do not treat the Today tab as "done": Profile's re-request
    /// sheet sits on top of the tab bar, so Today already exists
    /// before Connect is tapped. The priming copy disappearing is
    /// the signal that the system request returned.
    func completeHealthKitSystemPromptIfPresent(_ app: XCUIApplication,
                                                timeout: TimeInterval = 8) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if tapHealthKitDenyIfPresent(in: app) { continue }
            if tapHealthKitDenyIfPresent(in: springboard) { continue }
            if tapHealthKitAllowIfPresent(in: app) { continue }
            if tapHealthKitAllowIfPresent(in: springboard) { continue }
            if !healthPrimingMessageIsVisible(app) { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    private func healthPrimingMessageIsVisible(_ app: XCUIApplication) -> Bool {
        app.staticTexts["Health fills in your burn automatically, so there is less to log by hand."].exists
            || app.staticTexts["FuelForm uses Apple Health to show your activity, sleep and recovery alongside your training and food."].exists
    }

    private func tapHealthKitDenyIfPresent(in app: XCUIApplication) -> Bool {
        for label in ["Don't Allow", "Don’t Allow", "Don't allow", "Don’t allow"] {
            let button = app.buttons[label]
            if button.exists && button.isHittable {
                button.tap()
                return true
            }
        }
        return false
    }

    private func tapHealthKitAllowIfPresent(in app: XCUIApplication) -> Bool {
        let turnOnAll = app.buttons["Turn On All"]
        if turnOnAll.exists && turnOnAll.isHittable {
            turnOnAll.tap()
        }
        let allow = app.buttons["Allow"]
        if allow.exists && allow.isHittable {
            allow.tap()
            return true
        }
        return false
    }
}
