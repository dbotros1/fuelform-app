import XCTest

/// Readiness gauntlet (UI level): the abuse a real first-week user
/// applies without thinking — flicking between tabs as fast as
/// the phone allows and spamming controls. The app must stay
/// responsive and must never create data the user did not ask
/// for. First-run personas live in the salvaged FirstRunUITests;
/// largest-text and label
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
        // Build 31: the permissions step ends onboarding itself —
        // "Not now" is its secondary action and continues to Today.
        // There is no "Start using FuelForm" button anymore.
        let notNow = app.buttons["Not now"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 5))
        notNow.tap()
        if app.staticTexts["Know your true deficit."].waitForExistence(timeout: 3) {
            app.buttons["Close"].tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))
    }

    /// Rapid tab switching: two fast laps through all four tabs,
    /// then verify each tab's anchor content actually rendered —
    /// a blank or stuck tab is a failure, not a pass.
    func testRapidTabSwitchingNeverBlanks() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))

        for _ in 0..<2 {
            for tab in ["Food", "Workouts", "Profile", "Today"] {
                app.tabBars.buttons[tab].tap()
            }
        }

        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 10),
                      "Today must render after rapid switching")
        app.tabBars.buttons["Food"].tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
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
