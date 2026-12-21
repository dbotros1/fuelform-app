import XCTest

/// FuelForm Pro paywall UI tests. The free persona is selected with
/// the -ffFreeTier launch argument (see EntitlementManager's test
/// persona seam); the seeded-history persona without it runs as Pro
/// and is covered by the existing suites.
///
/// Paywall detection uses markers that exist only on the paywall
/// (its headline and Restore button) — the words "FuelForm Pro" also
/// appear in Profile's section header and Today's upsell card, so
/// they cannot prove the paywall is up. Gated Profile rows carry a
/// "Pro" badge next to their label, so row queries match on
/// CONTAINS rather than the exact button label.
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

    /// Free user taps the WHOOP row in Profile: the paywall appears
    /// instead of the WHOOP screen, with both plans loaded from the
    /// StoreKit configuration.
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
        var swipes = 0
        while !exportRow.exists && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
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

    /// Free user taps Sources on Today: the reconciliation breakdown
    /// is Pro, so the paywall appears — and Today stays usable
    /// behind it.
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
        for tab in ["Today", "Food", "Workouts", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[tab].exists, "Missing tab \(tab)")
        }
        app.tabBars.buttons["Food"].tap()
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

    /// A free user's workout history is limited to the last 14 days:
    /// seeded history spans 90 days, so the Pro lock row for older
    /// workouts must be present on the Workouts tab, and tapping it
    /// presents the paywall.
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
