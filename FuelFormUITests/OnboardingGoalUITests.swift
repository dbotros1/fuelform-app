import XCTest

/// Regression coverage for the Dec 5, 2026 tester report: on the
/// onboarding goal step, tapping "Gain muscle" did not move the
/// selection — "Maintain" stayed checked. Every goal option is
/// tapped in turn and the visible selection is asserted after each
/// tap; the flow then finishes onboarding with "Gain muscle"
/// chosen and asserts the stored profile goal in Profile → Goals,
/// which is the value the daily calorie target is computed from.
final class OnboardingGoalUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func goalButton(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.buttons["onboarding.goal.\(id)"]
    }

    /// Exactly one goal row may report itself selected, and it must
    /// be `id`. The rows expose the selection through the
    /// accessibility selected trait (the checkmark image itself is
    /// decorative and hidden from accessibility).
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

    /// The editor's goal picker, however the system exposes it.
    /// Build 38's screen recording shows the picker sitting on
    /// the editor's first screen — "Goal" row, "Gain muscle"
    /// value, menu chevron — while a query for a button named
    /// exactly "Goal" never matched in two consecutive builds.
    /// A menu picker's button can carry the label alone ("Goal"),
    /// label and value together ("Goal, Gain muscle"), or just
    /// the current value, so match every shape; callers assert on
    /// the text the found element carries.
    private func goalPicker(_ app: XCUIApplication, showing value: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "label == 'Goal' OR label BEGINSWITH 'Goal,' OR label == %@",
            value)).firstMatch
    }

    /// Waits for the picker WITHOUT scrolling down first: the
    /// editor opens at the top with the Goal section on the first
    /// screen (build 38's recording, ~1 s after the row tap). The
    /// old swipe-up loop raced the push — its checks ran while
    /// the editor was still off-screen, then its swipes scrolled
    /// the picker off the top before any later check could see
    /// it. If the picker is not found, settle back toward the
    /// top; never scroll down.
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

        // Profile → Goal and targets: the picker holds the goal the
        // user selected in onboarding — the stored value targets
        // are computed from, not the Maintain default.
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

        // The editor must be able to CHANGE the goal, and the
        // change must stick (the write-through save): switch to
        // Maintain here, leave, reopen the editor, and the picker
        // must still read Maintain — the stored value, re-read
        // from the profile, not a leftover of this visit.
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
        // Re-query for the new value before reading: the element
        // above was resolved by a query that required the old
        // value ("Gain muscle"), so after the change it matches
        // nothing and reads back empty — even though the editor
        // itself shows Maintain (build 39's recording and its
        // snapshot log both show 'Goal, Maintain' applied).
        let pickerAfter = revealGoalPicker(app, showing: "Maintain",
                                           "the Goals editor must show the goal picker after changing it")
        // Build 40: the re-query alone was not enough. Its wait
        // found the picker as it re-materialized (~1.2 s of polls
        // in the activity log) while the menu dismissal rebuilt
        // the form (Rate row removed, targets recomputed), and
        // the immediate read caught that transient snapshot with
        // an empty label — the recording's final frames show the
        // editor settled on Goal = Maintain, 2765 kcal. Wait for
        // the label itself to settle before reading it; the
        // assertion below remains the verdict if it never does.
        let labelSettled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Maintain"),
            object: pickerAfter)
        _ = XCTWaiter().wait(for: [labelSettled], timeout: 10)
        let changedText = (pickerAfter.value as? String) ?? pickerAfter.label
        XCTAssertTrue(changedText.contains("Maintain"),
                      "the picker must show Maintain after changing it, shows: \(changedText)")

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
        let pickerAgain = revealGoalPicker(app, showing: "Maintain",
                                            "the reopened Goals editor must show the goal picker")
        let reopenedText = (pickerAgain.value as? String) ?? pickerAgain.label
        XCTAssertTrue(reopenedText.contains("Maintain") || app.staticTexts["Maintain"].exists,
                      "the changed goal must persist across leaving and reopening the editor, picker shows: \(reopenedText)")
    }
}
