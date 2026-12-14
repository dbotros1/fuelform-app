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

    private func goToWorkouts(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Workouts"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5),
                      "the seeded Push template must be listed")
    }

    /// Scrolls the live logger until the "Finish workout"
    /// button exists. Finish sits in the list's last section;
    /// with a template's worth of sets above it, the row is not
    /// in the accessibility tree until the list has scrolled
    /// near it (an empty workout's list is short enough that it
    /// exists immediately — which is why the discard test never
    /// needed this). Asserts with the caller's message.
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

    /// Opens the exercise picker from the live logger, searches
    /// "Bench", and picks the first match (the database answers in
    /// name order). The picked exercise arrives in the draft with
    /// one default set: 8 reps, no weight yet.
    ///
    /// Build 43 (largest iPhone only; standard passed): tapping the
    /// first result while the search field still holds keyboard
    /// focus is absorbed on that device — the discard recording's
    /// frames before and after the tap are identical (picker up,
    /// "Bench" focused, keyboard up), both failure hierarchies show
    /// the picker still on top with no exercise added, and every
    /// downstream failure follows from the pick never happening
    /// (no Add set in the discard test; only template weight fields
    /// in the template test, none able to take keyboard focus).
    /// FoodSearchUITests, which passed on the same device in the
    /// same build, ends search editing first: its runQuery taps the
    /// keyboard's Search key after typing, keeping the filtered
    /// results. Do the same here, then prove the picker actually
    /// closed before going on — revealFinish's Finish check passes
    /// vacuously while the sheet is up, because the logger sits in
    /// the tree underneath it.
    ///
    /// Build 44 (same device, round-8 fix in): the Search key tap
    /// and the row tap were both synthesized, yet the picker never
    /// moved — the failure snapshot shows the field still Keyboard
    /// Focused with value "Bench", so ending search editing is not
    /// reliable in this sheet and a single row tap can still be
    /// absorbed. FoodSearchUITests' other defence is the one that
    /// holds on this device: a conditional second tap when the
    /// expected result did not appear and the row is still
    /// hittable. addBenchExercise now mirrors it.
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
        let search = app.searchFields["Search or type a new exercise"]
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
            NSPredicate(format: "label CONTAINS[c] %@ AND NOT (label BEGINSWITH %@)", "bench", "Add new exercise")).firstMatch
        XCTAssertTrue(firstBench.waitForExistence(timeout: 10),
                      "searching 'Bench' must list bench exercises", file: file, line: line)
        firstBench.tap()
        // The pick must actually dismiss the picker: the search
        // field leaves the tree. On the largest iPhone the first
        // row tap can be absorbed while the search keyboard is
        // still up even after the Search key (builds 43 and 44:
        // the tap was synthesized, the picker never moved, the
        // field kept keyboard focus) — FoodSearchUITests survives
        // the same absorption with one conditional retry, mirrored
        // here: only if the picker is still up after 5 s AND the
        // row is still hittable, tap it once more. A pick that
        // never lands still fails at the assertion below, at the
        // true cause, not downstream.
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

    /// Start the Push template, add a bench exercise from the
    /// picker, give its set a weight of 60 (its 8 reps are the
    /// picker's default), finish, and prove the save: history's
    /// newest row is this Push session with 14 sets, and Today no
    /// longer shows the no-workout empty state.
    func testStartTemplateLogSetFinish() {
        let app = launchFresh()
        completeOnboarding(app)

        // Today starts with the designed no-workout line.
        XCTAssertTrue(app.staticTexts["No workout logged yet today."].waitForExistence(timeout: 10),
                      "a fresh user must see the no-workout line on Today")

        goToWorkouts(app)
        let emptyHistory = app.staticTexts["No workouts yet. Start one above."]
        var historySwipes = 0
        while !emptyHistory.exists && historySwipes < 3 {
            app.swipeUp()
            historySwipes += 1
        }
        XCTAssertTrue(emptyHistory.exists,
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

        // The added exercise's set is the last one in the logger;
        // its weight field is the last "Weight in pounds" field.
        // Give it 60 — with the default 8 reps the set is a real,
        // saved set (the finish path keeps sets with reps or
        // weight, and this one has both). Anchor at the bottom of
        // the list first: only then is the last field in the tree
        // the added exercise's — a mid-list window would make the
        // last visible field a template set's instead.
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

        // Back on the Workouts tab: the newest history row is the
        // session just finished — Push, 14 sets (13 template sets
        // plus the added exercise's set), logged manually.
        let setsLine = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "14 sets")).firstMatch
        if !setsLine.waitForExistence(timeout: 5) {
            // The History section sits at the bottom of the
            // Workouts list; with the + button's fixed band
            // (build 31) the newest row can rest below the
            // realized region until scrolled to.
            var setSwipes = 0
            while !setsLine.exists && setSwipes < 4 {
                app.swipeUp()
                setSwipes += 1
            }
        }
        XCTAssertTrue(setsLine.exists,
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

    /// Discard path: start an empty workout, add an exercise and
    /// a second set, then Cancel — the discard confirmation must
    /// appear, and confirming it must leave history exactly as it
    /// was (empty).
    func testDiscardWorkoutAsksAndLosesNothingSaved() {
        let app = launchFresh()
        completeOnboarding(app)
        goToWorkouts(app)
        let emptyHistory = app.staticTexts["No workouts yet. Start one above."]
        var historySwipes = 0
        while !emptyHistory.exists && historySwipes < 3 {
            app.swipeUp()
            historySwipes += 1
        }
        XCTAssertTrue(emptyHistory.exists,
                      "a fresh user must start with an empty history")

        app.buttons["Start empty workout"].tap()
        XCTAssertTrue(app.buttons["Finish workout"].waitForExistence(timeout: 5),
                      "starting an empty workout must open the live logger")
        XCTAssertEqual(app.textFields["Workout name"].value as? String, "Workout",
                       "an empty workout starts with the default name")

        addBenchExercise(app)

        // Add a second set to the picked exercise. Adding a set
        // starts the rest countdown inline (no sheet in the way of
        // the next set); Skip rest ends it.
        let addSet = app.buttons["Add set"]
        if !addSet.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(addSet.waitForExistence(timeout: 5),
                      "the picked exercise must offer Add set")
        addSet.tap()
        let skipRest = app.buttons["Skip rest"]
        XCTAssertTrue(skipRest.waitForExistence(timeout: 5),
                      "adding a set must start the inline rest countdown")
        skipRest.tap()
        XCTAssertFalse(skipRest.waitForExistence(timeout: 2),
                       "Skip rest must end the countdown")
        XCTAssertTrue(app.buttons["Finish workout"].exists,
                      "the live logger must stay up: rest is inline, not a sheet")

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

    /// An unfinished workout survives the app closing: start one,
    /// add an exercise, type a weight, terminate the app, relaunch,
    /// and the same workout is open with the same weight in it.
    func testUnfinishedWorkoutIsRestoredAfterRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Workouts"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Workouts"].tap()
        let start = app.buttons["Start empty workout"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.buttons["Finish workout"].waitForExistence(timeout: 5))
        addBenchExercise(app)
        let weight = app.textFields["Weight in pounds"].firstMatch
        XCTAssertTrue(weight.waitForExistence(timeout: 5),
                      "the picked exercise must have a weight field")
        weight.tap()
        weight.typeText("135")
        app.terminate()

        let relaunched = XCUIApplication()
        relaunched.launchArguments = ["-seedHistory", "-keepWorkoutDraft"]
        relaunched.launch()
        XCTAssertTrue(relaunched.buttons["Finish workout"].waitForExistence(timeout: 10),
                      "the unfinished workout must reopen on launch")
        let restored = relaunched.textFields["Weight in pounds"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.value as? String, "135",
                       "the typed weight must be restored exactly")

        // Discarding clears it: the next launch opens normally.
        relaunched.buttons["Cancel"].tap()
        let discard = relaunched.buttons["Discard workout"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        relaunched.terminate()
        let third = XCUIApplication()
        third.launchArguments = ["-seedHistory", "-keepWorkoutDraft"]
        third.launch()
        XCTAssertTrue(third.tabBars.buttons["Today"].waitForExistence(timeout: 10))
        XCTAssertFalse(third.buttons["Finish workout"].waitForExistence(timeout: 3),
                       "a discarded workout must not reopen")
    }
}
