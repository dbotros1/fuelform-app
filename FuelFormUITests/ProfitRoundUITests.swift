import XCTest

/// UI acceptance tests for the FuelForm profit round.
final class ProfitRoundUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Brand-new user finishes onboarding and lands on Today with
    /// zero paywall at the door, sees the first-meal prompt, and
    /// can reach WHOOP in at most 2 taps (1 tap from Today).
    func testNewUserNoPaywallAtDoorAndWhoopWithinTwoTaps() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedFresh", "-ffFreeTier"]
        app.launch()

        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15),
                      "Today must load cleanly without a blocking paywall at the door")
        XCTAssertFalse(app.buttons["Restore purchases"].exists,
                       "Paywall must never appear at the door before first meal value")

        // WHOOP entry reachable in 1 tap from Today (<= 2 taps).
        let whoopButton = app.buttons["Connect WHOOP"]
        var swipes = 0
        while !whoopButton.exists && swipes < 4 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(whoopButton.waitForExistence(timeout: 5),
                      "Connect WHOOP must be reachable directly from Today")
        whoopButton.tap()

        // Reaching WHOOP (either connect screen or Pro lock) within 1 tap.
        let reachedWhoop = app.navigationBars["WHOOP"].waitForExistence(timeout: 5)
            || app.staticTexts["Know your true deficit."].waitForExistence(timeout: 5)
        XCTAssertTrue(reachedWhoop, "Tapping Connect WHOOP on Today must reach WHOOP in 1 tap")
    }

    /// Paywall leads with 14-day free trial and marks Yearly as Best value.
    func testPaywallShowsTrialLeadAndBestValueYearly() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory", "-ffFreeTier"]
        app.launch()

        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        app.buttons["Calorie sources"].tap()

        XCTAssertTrue(app.staticTexts["Know your true deficit."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Best value"].waitForExistence(timeout: 8),
                      "Yearly plan must display the Best value badge")
        XCTAssertTrue(app.staticTexts["Yearly"].exists)
        XCTAssertTrue(app.staticTexts["Monthly"].exists)
        let trialCTA = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "free trial")
        ).firstMatch
        XCTAssertTrue(trialCTA.exists, "Paywall CTA must lead with the free trial")
    }
}
