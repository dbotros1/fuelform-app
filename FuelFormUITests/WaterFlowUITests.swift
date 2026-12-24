import XCTest

/// Add water, end to end (audit gap G5): before this file the
/// only water test opened the sheet and cancelled — no test ever
/// added water and checked the total. This test drives the Quick
/// log slider to 500 ml, adds it, and proves Today's water card
/// moves from 0 ml to 500 ml (the fresh persona starts the day
/// with no water logged, so the totals are exact).
final class WaterFlowUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchFresh() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-seedNoHealth"]
        app.launch()
        return app
    }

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

    /// Scrolls Today until the given text is in the tree (the
    /// water card sits below the fold).
    private func assertTodayShows(_ app: XCUIApplication, _ text: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let el = app.staticTexts[text]
        var swipes = 0
        while !el.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(el.exists, "Today must show '\(text)'", file: file, line: line)
    }

    private func sheetReadoutMl(_ app: XCUIApplication) -> Int? {
        let texts = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9]+ ml"))
        for i in 0..<texts.count {
            let label = texts.element(boundBy: i).label
            if let value = Int(label.replacingOccurrences(of: " ml", with: "")),
               value > 0 {
                return value
            }
        }
        return nil
    }

    /// Quick log → Add water: set the slider to 500 ml, add it,
    /// and Today's water total shows the 500 ml.
    func testAddWaterUpdatesToday() {
        let app = launchFresh()
        completeOnboarding(app)

        // Starting state: no water yet today.
        assertTodayShows(app, "0 ml")

        XCTAssertTrue(app.buttons["Quick log"].waitForExistence(timeout: 10))
        app.buttons["Quick log"].tap()
        XCTAssertTrue(app.staticTexts["Quick log"].waitForExistence(timeout: 5))
        app.buttons["Add water (250 ml)"].tap()
        XCTAssertTrue(app.staticTexts["Water"].waitForExistence(timeout: 5),
                      "the water sheet must open")

        let slider = app.sliders["Water amount in milliliters"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5),
                      "the water sheet must offer its amount slider")
        var aimShort = true
        for _ in 0..<10 {
            if app.staticTexts["500 ml"].exists { break }
            guard let current = sheetReadoutMl(app) else { break }
            if current == 500 { break }
            if current < 500 {
                let aimValue = aimShort ? 450.0 : 500.0
                aimShort.toggle()
                slider.adjust(toNormalizedSliderPosition: CGFloat((aimValue - 50) / 950))
            } else {
                slider.adjust(toNormalizedSliderPosition: CGFloat((300.0 - 50) / 950))
            }
        }
        XCTAssertTrue(app.staticTexts["500 ml"].waitForExistence(timeout: 5),
                      "the sheet's readout must show the chosen 500 ml")

        app.buttons["Add water"].tap()
        // Adding returns to the Quick log sheet; Close leaves it.
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5),
                      "adding water must return to the Quick log sheet")
        app.buttons["Close"].tap()

        assertTodayShows(app, "500 ml")
    }
}
