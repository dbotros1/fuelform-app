import XCTest

/// Readiness gauntlet (UI level): the abuse a real first-week user
/// applies without thinking — submitting an empty form, spamming
/// the back button, and flicking between tabs as fast as the phone
/// allows. The app must stay responsive and must never create data
/// the user did not ask for. First-run personas and draft survival
/// live in the salvaged FirstRunUITests; largest-text and label
/// sweeps in the salvaged AccessibilityUITests; this file covers
/// the interaction-abuse cases those do not.
final class ReadinessUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    /// Walks a fresh install through the 3-step onboarding
    /// (Goal, Weight, Permissions) exactly as FirstRunUITests
    /// does, ending on the tab bar.
    private func completeOnboarding(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        let weight = app.textFields["Current weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        weight.tap()
        weight.typeText("180")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5))
        let start = app.buttons["Start using FuelForm"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        if app.staticTexts["Know your true deficit."].waitForExistence(timeout: 3) {
            app.buttons["Close"].tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))
    }

    /// Empty submit: with no text typed, Parse finds nothing, no
    /// Save button is ever offered, and backing out leaves the
    /// user's log exactly as empty as it started. The meal sheet
    /// only renders "Save meal" once parsed items exist (LogView),
    /// so an empty form cannot create a phantom entry.
    func testEmptyMealSubmitCreatesNothing() {
        let app = launch(["-seedNoHealth"])
        completeOnboarding(app)

        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(app.buttons["Type a meal"].waitForExistence(timeout: 5))
        app.buttons["Type a meal"].tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))

        app.buttons["Parse"].tap()
        XCTAssertFalse(app.buttons["Save meal"].exists,
                       "an empty parse must not offer a save")
        XCTAssertTrue(field.exists, "the sheet must stay open and responsive")

        // Clean sheet: Cancel dismisses with no discard dialog.
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Type a meal"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Nutrition"].tap()
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Nothing logged"].exists,
                      "no entry may exist after an empty submit")
    }

    /// Back-button spam: open the meal sheet, type, discard, and
    /// repeat three times in a row. Every cycle must end back on
    /// the Log tab with its actions intact — no stacked sheets, no
    /// dead screen, no lost responsiveness.
    func testBackButtonSpamOnMealSheetStaysResponsive() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()

        for cycle in 0..<3 {
            let typeMeal = app.buttons["Type a meal"]
            XCTAssertTrue(typeMeal.waitForExistence(timeout: 5),
                          "cycle \(cycle): Log actions must be present")
            typeMeal.tap()
            let field = app.textFields["Meal description"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("2 eggs")
            app.buttons["Cancel"].tap()
            let discard = app.buttons["Discard meal"]
            XCTAssertTrue(discard.waitForExistence(timeout: 5),
                          "cycle \(cycle): typed text must trigger the discard confirmation")
            discard.tap()
        }

        XCTAssertTrue(app.buttons["Type a meal"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Type a workout"].exists,
                      "after discard spam the Log tab must be fully usable")
    }

    /// Rapid tab switching: two fast laps through all five tabs,
    /// then verify each tab's anchor content actually rendered —
    /// a blank or stuck tab is a failure, not a pass.
    func testRapidTabSwitchingNeverBlanks() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))

        for _ in 0..<2 {
            for tab in ["Log", "Workouts", "Nutrition", "Profile", "Today"] {
                app.tabBars.buttons[tab].tap()
            }
        }

        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 10),
                      "Today must render after rapid switching")
        app.tabBars.buttons["Log"].tap()
        XCTAssertTrue(app.buttons["Type a meal"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Nutrition"].tap()
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Profile"].tap()
        let healthRow = app.buttons["profile.appleHealthRow"]
        var swipes = 0
        while !healthRow.exists && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(healthRow.exists, "Profile must render after rapid switching")
    }

    /// Smallest Dynamic Type: the mirror of the largest-text
    /// tests — at the smallest size Today's primary action must
    /// still render and be hittable (tiny text must not collapse
    /// the layout into overlap).
    func testSmallestDynamicTypeTodayRenders() {
        let app = launch(["-seedHistory",
                          "-UIPreferredContentSizeCategoryName",
                          "UICTContentSizeCategoryXS"])
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 15))
        let sources = app.buttons["Calorie sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 15))
        XCTAssertTrue(sources.isHittable,
                      "Today's primary action must be hittable at the smallest text size")
    }
}
