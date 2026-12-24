import XCTest

final class AdversarialUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    func testTabsAllWaitForExistence() {
        let app = launch(["-seedHistory"])
        for tab in ["Today", "Log", "Workouts", "Nutrition", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[tab].waitForExistence(timeout: 10),
                          "Tab \(tab) never appeared")
        }
    }

    func testHistoryHeroZoneLabelWaitsForExistence() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        let zone = app.staticTexts.matching(
            NSPredicate(format: "label IN %@", ["Deficit", "Surplus", "Maintenance"])
        ).firstMatch
        XCTAssertTrue(zone.waitForExistence(timeout: 5),
                      "No deficit zone label appeared")
    }

    func testNoHealthPersonaRendersWithoutHealthSheet() {
        let app = launch(["-seedHistory", "-seedNoHealth"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Connect Apple Health"].exists,
                       "Health permission sheet should be suppressed for -seedNoHealth")
    }


    func testLargestDynamicTypeTodayContentRenders() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15),
                      "Today content never rendered at the largest Dynamic Type")
    }
}
