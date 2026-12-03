import XCTest

/// Core-flow UI tests. Personas are seeded via launch arguments:
/// -seedHistory (90 days of data, onboarding complete) and the default
/// empty store (brand-new user). Screenshots are attached for the
/// launch report.
final class FuelFormUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNewUserSeesOnboarding() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        screenshot(app, "Onboarding-Welcome")
        app.buttons["Continue"].tap()
        // Step 2 of the 3-step flow is Weight (there is no Age
        // step; age is fine-tuned later in Profile).
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        screenshot(app, "Onboarding-Weight")
    }

    func testHistoryUserLandsOnTodayWithDeficitHero() {
        let app = launch(["-seedHistory"])
        // The Sources button only exists once Today has loaded its data.
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Deficit"].exists
                      || app.staticTexts["Surplus"].exists
                      || app.staticTexts["Maintenance"].exists,
                      "Deficit hero zone label not found")
        screenshot(app, "Today-DeficitHero")
        // WHOOP amendment evidence: sources breakdown reachable.
        app.buttons["Calorie sources"].tap()
        XCTAssertTrue(app.staticTexts["Sources"].waitForExistence(timeout: 5))
        screenshot(app, "Sources-Breakdown")
    }

    func testTabsExistAndQuickLogOpens() {
        let app = launch(["-seedHistory"])
        for tab in ["Today", "Log", "Workouts", "Nutrition", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[tab].exists, "Missing tab \(tab)")
        }
        app.buttons["Quick log"].tap()
        XCTAssertTrue(app.staticTexts["Quick log"].waitForExistence(timeout: 5))
        screenshot(app, "QuickLog")
    }

    func testTypedWorkoutFlowParsesAndSaves() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Log"].tap()
        app.buttons["Type a workout"].tap()
        let field = app.textFields["Workout description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("bench 185x8, 185x8, 205x5")
        app.buttons["Parse"].tap()
        XCTAssertTrue(app.staticTexts["Check it, then save"].waitForExistence(timeout: 5))
        screenshot(app, "TypedWorkout-Parsed")
        app.buttons["Save workout"].tap()
        // Back on Log tab after save.
        XCTAssertTrue(app.staticTexts["Log"].waitForExistence(timeout: 5))
    }

    func testTypedFoodFlow() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Log"].tap()
        screenshot(app, "Log-Tab")
        app.buttons["Type a meal"].tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        app.buttons["Parse"].tap()
        XCTAssertTrue(app.buttons["Save meal"].waitForExistence(timeout: 5))
        screenshot(app, "TypedFood-Parsed")
    }

    func testWorkoutsTabShowsTemplatesAndHistory() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        screenshot(app, "Workouts-Templates")
    }

    func testNutritionTabShowsMeals() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Nutrition"].tap()
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        screenshot(app, "Nutrition-Day")
    }

    func testProfileShowsWhoopAndBurnSettings() {
        let app = launch(["-seedHistory"])
        app.tabBars.buttons["Profile"].tap()
        // The premium FuelForm Pro section sits above Calorie burn in
        // Profile (for a Pro user it carries both the active-status
        // row and Manage subscription), so the WHOOP row can start
        // below the fold and is not in the accessibility hierarchy
        // until the list scrolls. Scroll it into view first; the
        // assertion itself is unchanged.
        var attempts = 0
        while !app.staticTexts["WHOOP"].exists && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(app.staticTexts["WHOOP"].waitForExistence(timeout: 5))
        screenshot(app, "Profile")
    }

    func testNoHealthPersonaTodayStillRenders() {
        // Persona: HealthKit declined. Today must render on local data
        // and estimates alone — no blank screen, no crash.
        let app = launch(["-seedHistory", "-seedNoHealth"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        screenshot(app, "Today-NoHealth")
    }

    func testLargestDynamicTypeTodayRenders() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15))
        screenshot(app, "Today-LargestText")
    }
}
