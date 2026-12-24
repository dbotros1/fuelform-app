import XCTest

/// Log weight, end to end (audit gap G4): before this file the
/// only weight-sheet test opened the sheet and cancelled out of
/// it — no test ever saved a weight. This file saves one and
/// follows it to the Trends screen, and covers the sheet's
/// validation error.
///
/// Two places where the app, not the audit, sets the terms:
/// - The Log weight sheet validates only 0 < value < 1000 in the
///   profile's unit and answers "Enter a weight above 0 and below
///   1000." The 66–880 lb range in the audit belongs to the
///   onboarding weight step, a different screen — on this sheet
///   5 lb is a valid entry and saves, so the invalid case below
///   uses 0, which exercises the sheet's real validation.
/// - Trends draws weights as chart marks only; no text element
///   anywhere shows the latest value, so the saved 179.5 lb
///   cannot be read back from Trends (see the note in the save
///   test). The range picker defaults to 30d for this Pro
///   persona — the "7-day" in the section title is the smoothing
///   window, not the range.
final class WeightFlowUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchSeeded() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory"]
        app.launch()
        return app
    }

    private func openLogWeight(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Log"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Log"].tap()
        let row = app.buttons["Log weight"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.textFields["Weight in pounds"].waitForExistence(timeout: 5),
                      "the Log weight sheet must present its weight field")
    }

    func testSaveWeightUpdatesTrendsGraph() {
        let app = launchSeeded()
        openLogWeight(app)

        let field = app.textFields["Weight in pounds"]
        field.tap()
        field.typeText("179.5")
        app.buttons["Save weight"].tap()

        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "saving a weight must dismiss the sheet back to the Log tab")

        // Profile → Weight trend and measurements (Trends).
        app.tabBars.buttons["Profile"].tap()
        let trendsRow = app.buttons["Weight trend and measurements"]
        var swipes = 0
        while !trendsRow.exists && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(trendsRow.waitForExistence(timeout: 5),
                      "Profile must offer the weight trend")
        trendsRow.tap()

        XCTAssertTrue(app.staticTexts["Weight trend (7-day smoothed)"].waitForExistence(timeout: 5),
                      "Trends must show its weight trend section")
        // The seeded persona is Pro, so all four ranges are
        // offered and the view's default, 30d, is the selected one.
        let range30 = app.buttons["30d"]
        XCTAssertTrue(range30.waitForExistence(timeout: 5),
                      "Trends must offer the 30d range")
        XCTAssertTrue(range30.isSelected,
                      "the 30d range is the Trends default and must start selected")
        let chart = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Smoothed weight trend")).firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 5),
                      "Trends must draw the smoothed weight chart")
    }

    func testLogWeightInvalidShowsError() {
        let app = launchSeeded()
        openLogWeight(app)

        let field = app.textFields["Weight in pounds"]
        field.tap()
        field.typeText("0")
        app.buttons["Save weight"].tap()

        XCTAssertTrue(app.staticTexts["Enter a weight above 0 and below 1000."].waitForExistence(timeout: 5),
                      "an out-of-range weight must show the sheet's inline error")
        XCTAssertTrue(app.buttons["Save weight"].exists,
                      "the sheet must stay open after a failed save")

        app.buttons["Cancel"].tap()
        let discard = app.buttons["Discard entry"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5),
                      "leaving with the rejected input present must ask before discarding")
        discard.tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5),
                      "discarding must return to the Log tab with nothing saved")
    }
}
