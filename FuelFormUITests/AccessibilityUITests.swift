import XCTest

/// Accessibility pass (day-one readiness): at the largest Dynamic
/// Type the primary action on every main screen must exist and be
/// hittable, and no button on any main screen may have an empty
/// accessibility label (a VoiceOver user hears nothing for those).
final class AccessibilityUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    func testLargestDynamicTypeEveryTabPrimaryActionHittable() {
        let app = launch(["-seedHistory",
                          "-UIPreferredContentSizeCategoryName",
                          "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15))

        // Today
        let sources = app.buttons["Calorie sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 15))
        XCTAssertTrue(sources.isHittable, "Today's primary action must be hittable at the largest text size")

        // Log
        app.tabBars.buttons["Log"].tap()
        let searchFoods = app.buttons["Search foods"]
        XCTAssertTrue(searchFoods.waitForExistence(timeout: 5))
        XCTAssertTrue(searchFoods.isHittable)

        // Workouts
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5),
                      "Workout templates must render at the largest text size")

        // Nutrition
        app.tabBars.buttons["Nutrition"].tap()
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        let previousDay = app.buttons["Previous day"]
        XCTAssertTrue(previousDay.waitForExistence(timeout: 5))
        XCTAssertTrue(previousDay.isHittable)

        // Profile
        app.tabBars.buttons["Profile"].tap()
        let emailRow = app.buttons["Use email instead"]
        XCTAssertTrue(emailRow.waitForExistence(timeout: 5))
        XCTAssertTrue(emailRow.isHittable)
    }

    /// Every rendered button on each of the five tab roots must
    /// carry a non-empty accessibility label.
    func testNoButtonHasAnEmptyAccessibilityLabel() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))

        for tab in ["Today", "Log", "Workouts", "Nutrition", "Profile"] {
            app.tabBars.buttons[tab].tap()
            // Let the tab's content settle before sweeping.
            _ = app.tabBars.buttons[tab].waitForExistence(timeout: 5)
            var offenders: [String] = []
            for button in app.buttons.allElementsBoundByIndex {
                let label = button.label.trimmingCharacters(in: .whitespacesAndNewlines)
                if label.isEmpty {
                    offenders.append(button.identifier.isEmpty
                        ? "(no identifier)"
                        : button.identifier)
                }
            }
            XCTAssertTrue(offenders.isEmpty,
                          "\(tab) has buttons with empty accessibility labels: \(offenders)")
        }
    }
}
