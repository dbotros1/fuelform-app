import XCTest

/// Workout logging, end to end (audit gap G3): before this file
/// no UI test ever entered the live workout logger — the Workouts
/// tab tests asserted the template and history lists render, and
/// stopped there. These tests start a real workout, log sets in
/// it, finish it, and prove the session lands in history and on
/// Today; the companion test proves the discard path saves
/// nothing.
///
/// Set-count note: the Push template pre-loads its four exercises
/// with 13 sets (4 + 3 + 3 + 3, all with reps, so all of them
/// save). Adding one exercise from the picker adds exactly one
/// more set, so the finished session below holds 14 sets — the
/// history row's own subtitle is asserted against that count.
final class WorkoutFlowUITests: XCTestCase {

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

    private func goToWorkouts(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Workouts"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5),
                      "the seeded Push template must be listed")
    }

    private func revealFinish(_ app: XCUIApplication, _ message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        let finish = app.buttons["Finish workout"]
        var swipes = 0
        while !finish.exists && swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(finish.waitForExistence(timeout: 5), message,
                      file: file, line: line)
    }

    private func pickerDismissed(_ search: XCUIElement) -> Bool {
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: search)
        return XCTWaiter.wait(for: [gone], timeout: 5) == .completed
    }

    private func addBenchExercise(_ app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let addExercise = app.buttons["Add exercise"]
        var swipes = 0
        while !addExercise.isHittable && swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(addExercise.waitForExistence(timeout: 5),
                      "the live logger must offer Add exercise", file: file, line: line)
        addExercise.tap()
        let search = app.searchFields["Search 500+ exercises"]
        XCTAssertTrue(search.waitForExistence(timeout: 5),
                      "the exercise picker must present its search field",
                      file: file, line: line)
        search.tap()
        search.typeText("Bench")
        // End search editing before tapping a result (see above):
        // the Search key submits the query and resigns the search
        // field's keyboard focus; the filtered list stays.
        let searchKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label ==[c] %@", "Search")).firstMatch
        if searchKey.waitForExistence(timeout: 3) {
            searchKey.tap()
        } else {
            search.typeText("\n")
        }
        let firstBench = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "bench")).firstMatch
        XCTAssertTrue(firstBench.waitForExistence(timeout: 10),
                      "searching 'Bench' must list bench exercises", file: file, line: line)
        firstBench.tap()
        if !pickerDismissed(search) && firstBench.isHittable {
            firstBench.tap()
        }
        XCTAssertTrue(pickerDismissed(search),
                      "picking an exercise must dismiss the exercise picker",
                      file: file, line: line)
        revealFinish(app, "picking an exercise must return to the live logger",
                     file: file, line: line)
    }

    /// Replaces a number field's contents: a set weight field can
    /// already hold a value (a template's preset weight), so any
    /// existing digits are deleted first. A fresh set's field
    /// starts empty — the app binds it as an optional number, so
    /// there is no leading "0" to append to.
    private func setNumberField(_ field: XCUIElement, to text: String) {
        field.tap()
        if let current = field.value as? String, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue,
                                  count: current.count))
        }
        field.typeText(text)
    }

    func testStartTemplateLogSetFinish() {
        let app = launchFresh()
        completeOnboarding(app)

        // Today starts with the designed no-workout line.
        XCTAssertTrue(app.staticTexts["No workout logged yet today."].waitForExistence(timeout: 10),
                      "a fresh user must see the no-workout line on Today")

        goToWorkouts(app)
        XCTAssertTrue(app.staticTexts["No workouts yet. Start one above."].exists,
                      "a fresh user must start with an empty history")

        // The template row is a button whose label carries the
        // template name and its exercise count.
        let pushTemplate = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Push")).firstMatch
        XCTAssertTrue(pushTemplate.waitForExistence(timeout: 5))
        pushTemplate.tap()

        // The name field sits at the top of the logger's list;
        // assert it before any scrolling, while it is on screen.
        let nameField = app.textFields["Workout name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5),
                      "starting a template must open the live workout logger")
        XCTAssertEqual(nameField.value as? String, "Push",
                       "the live logger must carry the template's name")
        revealFinish(app, "starting a template must open the live workout logger")

        addBenchExercise(app)

        let finishButton = app.buttons["Finish workout"]
        var anchorSwipes = 0
        while !finishButton.isHittable && anchorSwipes < 10 {
            app.swipeUp()
            anchorSwipes += 1
        }
        let weightFields = app.textFields.matching(
            NSPredicate(format: "label == %@", "Weight in pounds"))
        var swipes = 0
        while weightFields.count == 0 && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertGreaterThan(weightFields.count, 0,
                             "the live logger must show set weight fields")
        let lastField = weightFields.element(boundBy: weightFields.count - 1)
        if !lastField.isHittable {
            app.swipeUp()
        }
        setNumberField(lastField, to: "60")
        XCTAssertEqual(lastField.value as? String, "60",
                       "the set's weight must read back as the typed 60")

        let finish = app.buttons["Finish workout"]
        swipes = 0
        while !finish.isHittable && swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        finish.tap()

        let setsLine = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "14 sets")).firstMatch
        XCTAssertTrue(setsLine.waitForExistence(timeout: 5),
                      "the finished Push session must appear in history with its 14 sets")
        XCTAssertFalse(app.staticTexts["No workouts yet. Start one above."].exists,
                       "history must no longer be empty after finishing")

        // Today picked the workout up too.
        app.tabBars.buttons["Today"].tap()
        XCTAssertFalse(app.staticTexts["No workout logged yet today."].exists,
                       "Today must stop showing the no-workout line")
        let pushOnToday = app.staticTexts["Push"]
        swipes = 0
        while !pushOnToday.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(pushOnToday.exists,
                      "Today's workouts card must list the finished Push session")
    }

    func testDiscardWorkoutAsksAndLosesNothingSaved() {
        let app = launchFresh()
        completeOnboarding(app)
        goToWorkouts(app)
        XCTAssertTrue(app.staticTexts["No workouts yet. Start one above."].exists,
                      "a fresh user must start with an empty history")

        app.buttons["Start empty workout"].tap()
        XCTAssertTrue(app.buttons["Finish workout"].waitForExistence(timeout: 5),
                      "starting an empty workout must open the live logger")
        XCTAssertEqual(app.textFields["Workout name"].value as? String, "Workout",
                       "an empty workout starts with the default name")

        addBenchExercise(app)

        // Add a second set to the picked exercise. Adding a set
        // also presents the rest timer; Done dismisses it.
        let addSet = app.buttons["Add set"]
        if !addSet.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(addSet.waitForExistence(timeout: 5),
                      "the picked exercise must offer Add set")
        addSet.tap()
        XCTAssertTrue(app.staticTexts["Rest"].waitForExistence(timeout: 5),
                      "adding a set must present the rest timer")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Finish workout"].waitForExistence(timeout: 5),
                      "Done must return from the rest timer to the live logger")

        // Cancel with a draft in progress must ask first.
        app.buttons["Cancel"].tap()
        let discard = app.buttons["Discard workout"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5),
                      "cancelling a draft with exercises must ask before discarding")
        XCTAssertTrue(app.buttons["Keep logging"].exists,
                      "the discard dialog must offer Keep logging")
        discard.tap()

        XCTAssertTrue(app.staticTexts["No workouts yet. Start one above."].waitForExistence(timeout: 5),
                      "discarding must leave history empty — nothing was saved")
    }
}
