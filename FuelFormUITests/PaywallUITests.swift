import XCTest

final class PaywallUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchFree() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory", "-ffFreeTier"]
        app.launch()
        return app
    }

    private func row(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertPaywallShown(_ app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["Know your true deficit."].waitForExistence(timeout: 8),
                      "Paywall headline should appear", file: file, line: line)
        XCTAssertTrue(app.buttons["Restore purchases"].exists,
                      "Restore purchases must be on the paywall", file: file, line: line)
    }

    func testFreeUserTappingWhoopShowsPaywall() {
        let app = launchFree()
        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()
        let whoopRow = row(app, containing: "WHOOP")
        XCTAssertTrue(whoopRow.waitForExistence(timeout: 5))
        whoopRow.tap()
        assertPaywallShown(app)
        screenshot(app, "Paywall-Plans")
        XCTAssertTrue(app.staticTexts["Yearly"].waitForExistence(timeout: 10),
                      "Yearly plan should load from the StoreKit configuration")
        XCTAssertTrue(app.staticTexts["Monthly"].exists,
                      "Monthly plan should be offered alongside yearly")
        XCTAssertTrue(app.buttons["Start free trial"].exists,
                      "The trial call to action should be offered")
    }

    /// The paywall dismisses cleanly with its Close button and the
    /// user lands back where they were.
    func testPaywallDismissesCleanly() {
        let app = launchFree()
        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()
        let exportRow = row(app, containing: "Export CSV")
        XCTAssertTrue(exportRow.waitForExistence(timeout: 5))
        exportRow.tap()
        assertPaywallShown(app)
        app.buttons["Close"].tap()
        let paywallGone = NSPredicate(format: "exists == false")
        expectation(for: paywallGone, evaluatedWith: app.buttons["Restore purchases"])
        waitForExpectations(timeout: 5)
        XCTAssertTrue(row(app, containing: "Export CSV").exists,
                      "Dismissing the paywall should return to Profile")
    }

    func testFreeUserSourcesButtonShowsPaywall() {
        let app = launchFree()
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        app.buttons["Calorie sources"].tap()
        assertPaywallShown(app)
        app.buttons["Close"].tap()
        let paywallGone = NSPredicate(format: "exists == false")
        expectation(for: paywallGone, evaluatedWith: app.buttons["Restore purchases"])
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.buttons["Calorie sources"].exists)
    }

    /// The free tier end to end: Today renders its basic deficit,
    /// every tab exists, and food logging (a free feature) works —
    /// proven through the photo log's estimate flow, which runs
    /// entirely on the built-in food list.
    func testFreeUserCoreFlowsStillWork() {
        let app = launchFree()
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        let zone = app.staticTexts.matching(
            NSPredicate(format: "label IN %@", ["Deficit", "Surplus", "Maintenance"])
        ).firstMatch
        XCTAssertTrue(zone.waitForExistence(timeout: 5),
                      "Free Today must still show the basic deficit")
        for tab in ["Today", "Log", "Workouts", "Nutrition", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[tab].exists, "Missing tab \(tab)")
        }
        app.tabBars.buttons["Nutrition"].tap()
        let photoRow = row(app, containing: "Log by photo")
        var attempts = 0
        while !photoRow.exists && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(photoRow.waitForExistence(timeout: 5),
                      "Nutrition must offer the photo log")
        photoRow.tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        app.buttons["Estimate"].tap()
        XCTAssertTrue(app.buttons["Save estimate"].waitForExistence(timeout: 5),
                      "Food logging is free and must work end to end")
    }

    func testFreeUserWorkoutHistoryIsWindowed() {
        let app = launchFree()
        XCTAssertTrue(app.tabBars.buttons["Workouts"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        let lockRow = row(app, containing: "Older workouts")
        var attempts = 0
        while !lockRow.exists && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(lockRow.exists,
                      "Free users should see the Pro lock for older workout history")
        lockRow.tap()
        assertPaywallShown(app)
    }
}
