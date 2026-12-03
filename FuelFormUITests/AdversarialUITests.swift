import XCTest

/// Hostile-audit UI tests. The existing FuelFormUITests file asserts
/// `.exists` without waiting in two places (tab bar buttons right
/// after launch; the deficit zone label after waiting on a DIFFERENT
/// element) and its no-Health / Dynamic Type tests assert almost
/// nothing about the condition in their names. These tests redo
/// those checks with waits on the asserted element itself, plus the
/// absurd-input flow that only had unit coverage.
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

    /// Every tab is waited on individually — the original tabs test
    /// asserted `.exists` on all five immediately after launch, which
    /// can pass or fail on timing alone.
    func testTabsAllWaitForExistence() {
        let app = launch(["-seedHistory"])
        for tab in ["Today", "Log", "Workouts", "Nutrition", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[tab].waitForExistence(timeout: 10),
                          "Tab \(tab) never appeared")
        }
    }

    /// The deficit zone label itself is waited on (via a predicate
    /// over the three possible labels), not inferred from the Sources
    /// button having appeared.
    func testHistoryHeroZoneLabelWaitsForExistence() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        let zone = app.staticTexts.matching(
            NSPredicate(format: "label IN %@", ["Deficit", "Surplus", "Maintenance"])
        ).firstMatch
        XCTAssertTrue(zone.waitForExistence(timeout: 5),
                      "No deficit zone label appeared")
    }

    /// No-Health persona: Today renders AND the Health permission
    /// sheet is not on screen. The original test only checked that
    /// the Sources button exists.
    func testNoHealthPersonaRendersWithoutHealthSheet() {
        let app = launch(["-seedHistory", "-seedNoHealth"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Connect Apple Health"].exists,
                       "Health permission sheet should be suppressed for -seedNoHealth")
    }

    /// Absurd typed workout at the UI level: 99999 lb must reach the
    /// "nothing could be read" state, not a set, not a crash.
    func testAbsurdTypedWorkoutShowsNothingCouldBeRead() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()
        app.buttons["Type a workout"].tap()
        let field = app.textFields["Workout description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        tapFieldAndWaitForKeyboardFocus(field)
        field.typeText("bench 99999x8")
        app.buttons["Parse"].tap()
        let nothing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Nothing could be read")
        ).firstMatch
        XCTAssertTrue(nothing.waitForExistence(timeout: 5),
                      "Absurd weight should produce the nothing-could-be-read state")
    }

    /// typeText fails unless the field actually holds keyboard
    /// focus, and existence does not imply focus: the field enters
    /// the accessibility tree while its sheet is still animating,
    /// and a tap delivered mid-animation can be swallowed, leaving
    /// the field unfocused ("Neither element nor any descendant has
    /// keyboard focus"). Tap, wait on the focus state itself, and
    /// retry the tap once before giving up.
    private func tapFieldAndWaitForKeyboardFocus(_ field: XCUIElement) {
        field.tap()
        if waitForKeyboardFocus(field) { return }
        field.tap()
        XCTAssertTrue(waitForKeyboardFocus(field),
                      "Workout description field never took keyboard focus")
    }

    private func waitForKeyboardFocus(_ field: XCUIElement) -> Bool {
        let focused = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hasKeyboardFocus == true"),
            object: field)
        return XCTWaiter.wait(for: [focused], timeout: 5) == .completed
    }

    /// Largest Dynamic Type: the original test waited only for the
    /// Today tab (which proves the app launched, nothing about the
    /// largest-text render). This waits for Today's actual content.
    func testLargestDynamicTypeTodayContentRenders() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15),
                      "Today content never rendered at the largest Dynamic Type")
    }
}
