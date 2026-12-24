import XCTest

final class ScreenshotTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func row(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    func testCaptureOnboarding() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["What is your goal?"].waitForExistence(timeout: 10))
        capture(app, "Onboarding-1-Goal")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        capture(app, "Onboarding-2-Weight")
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5))
        capture(app, "Onboarding-3-Permissions")
        app.buttons["Start using FuelForm"].tap()
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10),
                      "Finishing onboarding must land on the main tabs")
    }

    /// Listing shots 1 and 3: Today with a live deficit, then the
    /// Sources breakdown behind it (seeded persona runs as Pro).
    func testCaptureTodayAndSources() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        capture(app, "AppStore-01-Today")
        app.buttons["Calorie sources"].tap()
        XCTAssertTrue(app.staticTexts["Sources"].waitForExistence(timeout: 5))
        capture(app, "AppStore-03-Sources")
    }

    /// Listing shot 2: a described meal estimated into nutrients,
    /// on the photo log's estimate screen.
    func testCaptureFoodParsing() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Nutrition"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Nutrition"].tap()
        let photoRow = row(app, containing: "Log by photo")
        var attempts = 0
        while !photoRow.exists && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(photoRow.waitForExistence(timeout: 5))
        photoRow.tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        app.buttons["Estimate"].tap()
        XCTAssertTrue(app.staticTexts["Estimate — check and edit"].waitForExistence(timeout: 5))
        capture(app, "AppStore-02-FoodParse")
    }

    /// Listing shots 4 and 5: the weekly report (via Profile) and
    /// the Workouts tab with templates and personal records.
    func testCaptureWeeklyReportAndWorkouts() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()
        let reportRow = row(app, containing: "Weekly report")
        XCTAssertTrue(reportRow.waitForExistence(timeout: 5))
        reportRow.tap()
        XCTAssertTrue(app.staticTexts["Last 7 days"].waitForExistence(timeout: 5))
        capture(app, "AppStore-04-WeeklyReport")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        capture(app, "AppStore-05-Workouts")
    }

    func testCapturePaywall() {
        let app = launch(["-seedHistory", "-ffFreeTier"])
        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()
        let whoopRow = row(app, containing: "WHOOP")
        XCTAssertTrue(whoopRow.waitForExistence(timeout: 5))
        whoopRow.tap()
        XCTAssertTrue(app.staticTexts["Know your true deficit."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Yearly"].waitForExistence(timeout: 10))
        capture(app, "AppStore-06-Paywall")
    }

    /// The main tabs not covered above, for the listing's optional
    /// extra slots and for the launch report.
    func testCaptureRemainingTabs() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5))
        capture(app, "AppStore-Extra-Log")
        app.tabBars.buttons["Nutrition"].tap()
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        capture(app, "AppStore-Extra-Nutrition")
        app.tabBars.buttons["Profile"].tap()
        XCTAssertTrue(app.staticTexts["FuelForm Pro"].waitForExistence(timeout: 5))
        capture(app, "AppStore-Extra-Profile")
    }
}
