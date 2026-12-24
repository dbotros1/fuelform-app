import XCTest

final class OnboardingGoalUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func goalButton(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.buttons["onboarding.goal.\(id)"]
    }

    private func assertSelected(_ app: XCUIApplication, _ id: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        for other in ["lose", "maintain", "gain", "recomp"] {
            let button = goalButton(app, other)
            XCTAssertTrue(button.waitForExistence(timeout: 5),
                          "goal row \(other) must exist", file: file, line: line)
            if other == id {
                XCTAssertTrue(button.isSelected,
                              "\(id) must show as the selected goal", file: file, line: line)
            } else {
                XCTAssertFalse(button.isSelected,
                               "\(other) must not stay selected after choosing \(id)",
                               file: file, line: line)
            }
        }
    }

    private func goalPicker(_ app: XCUIApplication, showing value: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "label == 'Goal' OR label BEGINSWITH 'Goal,' OR label == %@",
            value)).firstMatch
    }

    private func revealGoalPicker(_ app: XCUIApplication, showing value: String,
                                  _ message: String,
                                  file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let picker = goalPicker(app, showing: value)
        if picker.waitForExistence(timeout: 5) { return picker }
        var swipes = 0
        while !picker.exists && swipes < 3 {
            app.swipeDown()
            swipes += 1
        }
        XCTAssertTrue(picker.waitForExistence(timeout: 5), message,
                      file: file, line: line)
        return picker
    }

    func testEveryGoalOptionSelectsAndGainPersistsToProfile() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedNoHealth"]
        app.launch()

        XCTAssertTrue(app.staticTexts["What is your goal?"].waitForExistence(timeout: 10))
        // A fresh profile starts on Maintain, with no rate stepper.
        assertSelected(app, "maintain")
        XCTAssertFalse(app.staticTexts["How fast?"].exists)

        goalButton(app, "lose").tap()
        assertSelected(app, "lose")
        XCTAssertTrue(app.staticTexts["How fast?"].waitForExistence(timeout: 5),
                      "Lose must offer the rate stepper")

        goalButton(app, "gain").tap()
        assertSelected(app, "gain")
        XCTAssertTrue(app.staticTexts["How fast?"].exists,
                      "Gain must offer the rate stepper")

        goalButton(app, "recomp").tap()
        assertSelected(app, "recomp")
        XCTAssertFalse(app.staticTexts["How fast?"].exists,
                       "Recomp has no rate stepper")

        goalButton(app, "maintain").tap()
        assertSelected(app, "maintain")
        XCTAssertFalse(app.staticTexts["How fast?"].exists,
                       "Maintain has no rate stepper")

        // The reported failure, as the final choice: Gain muscle.
        goalButton(app, "gain").tap()
        assertSelected(app, "gain")

        // Finish onboarding with the same input the first-run walk
        // uses, so the stored goal can be read back in Profile.
        app.buttons["Continue"].tap()
        let weight = app.textFields["Current weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        weight.tap()
        weight.typeText("180")
        app.buttons["Continue"].tap()
        let start = app.buttons["Start using FuelForm"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        if app.staticTexts["Know your true deficit."].waitForExistence(timeout: 3) {
            app.buttons["Close"].tap()
        }

        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()
        let goalsRow = app.buttons["Goal and targets"]
        var swipes = 0
        while !goalsRow.exists && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(goalsRow.waitForExistence(timeout: 5),
                      "Profile must offer the Goal and targets editor")
        goalsRow.tap()
        XCTAssertTrue(app.navigationBars["Goal and targets"].waitForExistence(timeout: 5),
                      "tapping the row must open the Goals editor")
        let picker = revealGoalPicker(app, showing: "Gain muscle",
                                      "the Goals editor must show the goal picker")
        let pickerText = (picker.value as? String) ?? picker.label
        XCTAssertTrue(pickerText.contains("Gain muscle") || app.staticTexts["Gain muscle"].exists,
                      "stored goal must be Gain muscle after onboarding, picker shows: \(pickerText)")

        picker.tap()
        let maintainOption = app.buttons["Maintain"]
        if maintainOption.waitForExistence(timeout: 3) {
            maintainOption.tap()
        } else {
            let menuItem = app.menuItems["Maintain"]
            XCTAssertTrue(menuItem.waitForExistence(timeout: 3),
                          "the goal picker menu must offer Maintain")
            menuItem.tap()
        }
        _ = revealGoalPicker(app, showing: "Maintain",
                             "the Goals editor must show the goal picker after changing it")
        XCTAssertTrue(app.buttons["Goal, Maintain"].waitForExistence(timeout: 10),
                      "the picker must show Maintain after changing it")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let goalsRowAgain = app.buttons["Goal and targets"]
        var backSwipes = 0
        while !goalsRowAgain.exists && backSwipes < 6 {
            app.swipeUp()
            backSwipes += 1
        }
        XCTAssertTrue(goalsRowAgain.waitForExistence(timeout: 5),
                      "Profile must offer the Goal and targets editor again")
        goalsRowAgain.tap()
        XCTAssertTrue(app.navigationBars["Goal and targets"].waitForExistence(timeout: 5),
                      "tapping the row must reopen the Goals editor")
        _ = revealGoalPicker(app, showing: "Maintain",
                             "the reopened Goals editor must show the goal picker")
        XCTAssertTrue(app.buttons["Goal, Maintain"].waitForExistence(timeout: 10),
                      "the changed goal must persist across leaving and reopening the editor")
    }
}
