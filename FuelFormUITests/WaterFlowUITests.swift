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

    /// The fresh-install onboarding walk, copied from
    /// ReadinessUITests: Goal → Weight (180 lb) → Permissions,
    /// ending on the tab bar with an empty log.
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

    /// The water sheet's own readout: an "N ml" text that is not
    /// Today's card behind the sheet (which reads "0 ml" until
    /// the add lands). Nil when the sheet shows no amount yet.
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

        // The slider spans 50–1000 ml in 50 ml steps, so 500 ml
        // sits at (500 − 50) / 950 of its travel; the sheet's own
        // readout confirms the amount before anything is saved.
        //
        // Build 38's screen recording shows why the old
        // correct-by-the-full-remaining-distance loop diverged:
        // the synthesized adjust drag overshoots by exactly one
        // step (50 ml) in the direction of travel — the readout
        // walked 250 → 550 → 400 → 600 around the target without
        // ever landing on it, because each full-distance
        // correction converted a one-step landing error into a
        // two-step swing. So approach 500 from below aiming one
        // step SHORT (450): the overshoot lands on 500. If an
        // adjust ever lands exactly instead, the next attempt
        // aims at 500 itself. Above the target, drop to a low
        // anchor first and re-approach from below — a one-step
        // drag down aimed short of 500 would barely move and
        // prove nothing. Every landing is verified against the
        // sheet's own readout before anything is saved.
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
