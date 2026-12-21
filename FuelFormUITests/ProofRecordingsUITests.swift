import XCTest

/// Proof recordings for the Grok audit of FuelForm 1.0 (31).
///
/// These tests exist ONLY to be screen-recorded on a simulator
/// (the Codemagic `proof-recordings` workflow wraps each test in
/// `xcrun simctl io recordVideo`). They drive the same journeys
/// as the audit checks, slowly, with pauses at each screen so a
/// reviewer can read the video. They add no app behavior: every
/// step reuses the app's existing screens and the existing test
/// personas (-seedHistory, -seedNoHealth, -ffFreeTier,
/// -keepWorkoutDraft, -ffScreenshotMode).
///
/// Build 31 changes what is provable here:
/// - Check 03's force-close relaunch IS proven in this round:
///   build 31's makeContainer fix gives unsigned (simulator)
///   launches the on-disk local store, and the journey launches
///   with -ffOnDiskStore so its terminate + relaunch inside the
///   test keeps the onboarded profile, exactly as a signed
///   build behaves. The after-sign-in half of check 3 stays
///   with check 2's real-device recording.
/// - Check 08 uses the app's seeded mock WHOOP rows (SeedData
///   mirrors the netlify mock persona). The netlify OAuth consent
///   (demo user sara.demo@example.com) runs in a system web-auth
///   session that UI tests cannot drive, so the recording shows
///   the in-app path to the WHOOP connect screen, the Developer
///   screen proving the data source is Mock, and the deficit
///   changing when today's mock burn changes (second launch with
///   -ffScreenshotMode, which sets today's seeded WHOOP burn to
///   a fixed 12,970 kJ ≈ 3,100 kcal).
final class ProofRecordingsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    private func pause(_ seconds: TimeInterval = 3) {
        Thread.sleep(forTimeInterval: seconds)
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.tabBars.buttons[name]
    }

    private func goTab(_ app: XCUIApplication, _ name: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let t = tab(app, name)
        XCTAssertTrue(t.waitForExistence(timeout: 10),
                      "tab \(name) must exist", file: file, line: line)
        t.tap()
        pause(2)
    }

    /// Scrolls (up) until the element exists, then returns it.
    @discardableResult
    private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                        maxSwipes: Int = 10) -> XCUIElement {
        var swipes = 0
        while !element.exists && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        return element
    }

    private func row(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Profile → Help and Feedback, held on screen: its FuelForm
    /// section shows the version as "1.0 (33)". Since build 31
    /// the Profile footer shows the same full version (item 14);
    /// Help is still where every journey proves it on camera.
    private func showVersionInHelp(_ app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) {
        goTab(app, "Profile")
        let help = app.buttons["profile.helpRow"]
        reveal(help, in: app)
        XCTAssertTrue(help.waitForExistence(timeout: 5),
                      "Profile must offer Help and Feedback", file: file, line: line)
        help.tap()
        let version = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "1.0 (33)")).firstMatch
        // The FuelForm section sits low in the Help form; its
        // rows are not in the tree until scrolled toward. Scroll
        // and re-check in a loop: a single reveal() can return
        // early on a stale match from the Profile screen behind
        // the push transition (run 81 failed here in checks 03
        // and 06 while the same string was findable elsewhere).
        var attempts = 0
        while !version.waitForExistence(timeout: 2) && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(version.exists,
                      "Help must show version 1.0 (33)", file: file, line: line)
        pause(5)
        shot(app, "Version-1.0-31")
    }

    /// The workout draft saved by the check-04 recording lives
    /// in UserDefaults and survives into later launches on the
    /// same simulator (run 1 evidence: checks 06/08/11/14/15 all
    /// opened on the Workouts tab or its logger). Discard any
    /// restored workout so a seeded launch starts clean.
    private func dismissRestoredWorkout(_ app: XCUIApplication) {
        let finish = app.buttons["Finish workout"]
        guard finish.waitForExistence(timeout: 4) else { return }
        let cancel = app.buttons["Cancel"]
        if cancel.waitForExistence(timeout: 3) {
            cancel.tap()
            let discard = app.buttons["Discard workout"]
            if discard.waitForExistence(timeout: 3) {
                discard.tap()
            }
        }
        pause(2)
    }

    private func goBack(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.waitForExistence(timeout: 5) { back.tap() }
        pause(2)
    }

    private func completeOnboarding(_ app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10),
                      file: file, line: line)
        pause(3)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5),
                      file: file, line: line)
        let weight = app.textFields["Current weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 5), file: file, line: line)
        weight.tap()
        weight.typeText("180")
        pause(2)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5),
                      file: file, line: line)
        pause(3)
        // Guideline 5.1.1(iv): the priming step's only way forward
        // is Connect Apple Health, straight into the system request.
        continueThroughHealthPriming(app, file: file, line: line)
        XCTAssertTrue(tab(app, "Today").waitForExistence(timeout: 10),
                      file: file, line: line)
        // Item 3 regression guard, on camera in every journey
        // that onboards: the paywall must NOT open by itself.
        // (The old code fired it 600 ms after onboarding ended.)
        XCTAssertFalse(app.staticTexts["Know your true deficit."].waitForExistence(timeout: 2),
                       "the paywall must not open by itself after onboarding",
                       file: file, line: line)
    }

    // MARK: - Check 03: onboarding once

    func testProof03Onboarding() {
        // -ffOnDiskStore: this launch takes the normal on-disk
        // store path (the build 31 makeContainer fix), so the
        // full close below is a real terminate + relaunch with
        // data kept — the half of check 3 build 30 could not
        // prove on the simulator. The workflow uninstalls the
        // app before this journey, so the store starts empty.
        let app = launch(["-seedNoHealth", "-ffOnDiskStore"])
        completeOnboarding(app)
        pause(4)
        shot(app, "Proof03-TodayAfterOnboarding")
        showVersionInHelp(app)
        goBack(app)
        goTab(app, "Today")
        // Full close: terminate the process entirely.
        app.terminate()
        pause(3)
        let relaunched = launch(["-seedNoHealth", "-ffOnDiskStore"])
        XCTAssertTrue(tab(relaunched, "Today").waitForExistence(timeout: 10),
                      "relaunch must land on the tab bar, not onboarding")
        XCTAssertFalse(relaunched.staticTexts["Know your deficit."].exists,
                       "onboarding must not run again after a full close and relaunch")
        // Data kept: Today loads its real hero from the stored
        // profile (the hero only renders once a burn exists for
        // the stored targets).
        XCTAssertTrue(relaunched.staticTexts["today.heroValue"].waitForExistence(timeout: 10),
                      "Today must load from the kept profile after relaunch")
        pause(5)
        shot(relaunched, "Proof03-RelaunchedToday")
    }

    // MARK: - Check 04: workout survives closing

    private func pickerDismissed(_ search: XCUIElement) -> Bool {
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: search)
        return XCTWaiter.wait(for: [gone], timeout: 5) == .completed
    }

    private func addBenchExercise(_ app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let addExercise = app.buttons["Add exercise"]
        reveal(addExercise, in: app)
        XCTAssertTrue(addExercise.waitForExistence(timeout: 5), file: file, line: line)
        addExercise.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), file: file, line: line)
        search.tap()
        search.typeText("Bench")
        let searchKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label ==[c] %@", "Search")).firstMatch
        if searchKey.waitForExistence(timeout: 3) { searchKey.tap() }
        let first = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Bench")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), file: file, line: line)
        pause(2)
        first.tap()
        if !pickerDismissed(search), first.isHittable {
            first.tap()
            _ = pickerDismissed(search)
        }
        XCTAssertTrue(app.buttons["Finish workout"].waitForExistence(timeout: 5),
                      "the picker must close back onto the live logger",
                      file: file, line: line)
    }

    func testProof04WorkoutSurvivesClosing() {
        let app = launch(["-seedHistory"])
        goTab(app, "Workouts")
        let start = app.buttons["Start empty workout"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.buttons["Finish workout"].waitForExistence(timeout: 5))
        addBenchExercise(app)
        let weight = app.textFields["Weight in pounds"].firstMatch
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        weight.tap()
        weight.typeText("135")
        pause(4)
        shot(app, "Proof04-WorkoutBeforeClose")
        // Force close: terminate the app process entirely.
        app.terminate()
        pause(3)
        let relaunched = XCUIApplication()
        relaunched.launchArguments = ["-seedHistory", "-keepWorkoutDraft"]
        relaunched.launch()
        XCTAssertTrue(relaunched.buttons["Finish workout"].waitForExistence(timeout: 10),
                      "the unfinished workout must reopen on launch")
        let restored = relaunched.textFields["Weight in pounds"].firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.value as? String, "135",
                       "the typed weight must be restored exactly")
        pause(6)
        shot(relaunched, "Proof04-WorkoutRestored")
        // Clean up at the very end: discard the restored workout
        // so its draft cannot leak into later recordings on this
        // simulator (it did in run 1 — see dismissRestoredWorkout).
        relaunched.buttons["Cancel"].tap()
        let discard = relaunched.buttons["Discard workout"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        pause(2)
    }

    // MARK: - Check 06: food logging

    private func nutritionTotalKcal(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9,]+ kcal")).firstMatch
        guard el.waitForExistence(timeout: 10) else { return nil }
        return Int(el.label
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " kcal", with: ""))
    }

    private func settledTotalKcal(_ app: XCUIApplication) -> Int? {
        var last = nutritionTotalKcal(app)
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: 0.3)
            let now = nutritionTotalKcal(app)
            if now == last { return now }
            last = now
        }
        return last
    }

    private func displayedGrams(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9]+ g")).firstMatch
        guard el.exists else { return nil }
        return Int(el.label.replacingOccurrences(of: " g", with: ""))
    }

    private func displayedCalories(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "[0-9,]+ kcal")).firstMatch
        guard el.exists else { return nil }
        return Int(el.label
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " kcal", with: ""))
    }

    /// Today's protein card reads "Protein X of Y grams".
    private func todayProteinEaten(_ app: XCUIApplication) -> Int? {
        let el = app.otherElements.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Protein ")).firstMatch
        let fallback = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Protein ")).firstMatch
        let target = el.exists ? el : fallback
        guard target.waitForExistence(timeout: 5) else { return nil }
        // "Protein 42 of 195 grams"
        let parts = target.label.split(separator: " ")
        guard parts.count >= 3, let value = Int(parts[1]) else { return nil }
        return value
    }

    func testProof06FoodLogging() {
        let app = launch(["-seedHistory"])
        dismissRestoredWorkout(app)
        goTab(app, "Food")
        let before = settledTotalKcal(app)
        XCTAssertNotNil(before, "Food must show a day total before searching")
        pause(4)
        shot(app, "Proof06-TotalBefore")

        let searchRow = app.buttons["Search foods"]
        XCTAssertTrue(searchRow.waitForExistence(timeout: 5))
        searchRow.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("greek yogurt")
        let searchKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label ==[c] %@", "Search")).firstMatch
        if searchKey.waitForExistence(timeout: 3) { searchKey.tap() }
        let results = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "kcal/100g"))
        let first = results.firstMatch
        if !first.waitForExistence(timeout: 30) {
            // Bounded one-time retry: Codemagic's simulators
            // intermittently lose network entirely (NSURLError
            // -1009 in the app process log, ios-tests runs
            // 86-90); re-run the same search once. The
            // assertion below is unchanged.
            let clear = app.searchFields.buttons["Clear text"]
            if clear.waitForExistence(timeout: 2) {
                clear.tap()
            } else {
                field.tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
            }
            field.tap()
            field.typeText("greek yogurt")
            if searchKey.waitForExistence(timeout: 3) { searchKey.tap() }
        }
        XCTAssertTrue(first.waitForExistence(timeout: 30),
                      "live search must return results for 'greek yogurt'")
        pause(4)
        first.tap()
        if !app.navigationBars["Add food"].waitForExistence(timeout: 5),
           first.isHittable {
            first.tap()
        }
        XCTAssertTrue(app.navigationBars["Add food"].waitForExistence(timeout: 5))

        let gramsSegment = app.buttons["Grams"]
        if gramsSegment.waitForExistence(timeout: 5), !gramsSegment.isSelected {
            gramsSegment.tap()
        }
        // Build 31 (item 13): the portion chips set the amount
        // in ONE tap — this journey used to spend ~16 seconds
        // tapping the 5 g stepper from 100 g to 150 g.
        let chip = app.buttons["Set amount to 150 g"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5),
                      "the Add screen must offer one-tap portion chips")
        chip.tap()
        pause(2)
        guard let grams = displayedGrams(app) else {
            XCTFail("the Add screen must show the current amount in grams")
            return
        }
        XCTAssertEqual(grams, 150, "one chip tap must set exactly 150 g")
        guard let entryKcal = displayedCalories(app) else {
            XCTFail("the Add screen must show the calorie total for the amount")
            return
        }
        // Hold on the "Nutrition for this amount" panel: calories
        // AND protein for this exact amount are on this screen.
        let panel = app.staticTexts["Nutrition for this amount"]
        reveal(panel, in: app, maxSwipes: 4)
        pause(5)
        shot(app, "Proof06-AddScreenNutrition")

        let addButton = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Add to ")).firstMatch
        reveal(addButton, in: app, maxSwipes: 8)
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        addButton.tap()

        // Dismiss the still-open search sheet.
        let close = app.buttons["close"]
        if close.waitForExistence(timeout: 3) { close.tap() }
        let cancel = app.buttons["Cancel"]
        if app.searchFields.firstMatch.exists, cancel.waitForExistence(timeout: 2) {
            cancel.tap()
        }
        pause(2)
        app.swipeDown()
        pause(1)
        let after = settledTotalKcal(app)
        XCTAssertNotNil(after)
        if let before, let after {
            // ±1 tolerance: both totals are rounded displays of
            // unrounded sums, so the visible delta can sit one
            // kcal either side of the entry's rounded calories
            // (run 80 showed a 181 rise for a 182 kcal entry).
            XCTAssertLessThanOrEqual(abs(after - before - entryKcal), 1,
                                     "the day total must rise by the added entry's calories")
        }
        pause(5)
        shot(app, "Proof06-TotalAfter")

        // Build 31 (item 11): reopen search — the Recent row
        // for the food just logged must show THIS portion's
        // calories (the 150 g total), not the per-100 g value
        // build 30 showed next to "As you last logged it".
        let searchAgain = app.buttons["Search foods"]
        XCTAssertTrue(searchAgain.waitForExistence(timeout: 5))
        searchAgain.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        let recentRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "\(entryKcal) kcal")).firstMatch
        XCTAssertTrue(recentRow.waitForExistence(timeout: 5),
                      "Recent must show the last logged portion's calories")
        pause(5)
        shot(app, "Proof06-RecentShowsPortionCalories")
        let cancelSearch = app.buttons["Cancel"]
        if cancelSearch.waitForExistence(timeout: 2) { cancelSearch.tap() }
        pause(2)
        showVersionInHelp(app)
    }

    // MARK: - Check 08: WHOOP mock

    /// Reads Today's deficit/surplus number from the hero's
    /// accessibility text if present ("Deficit" zone label is
    /// always there; the number itself is captured on video).
    private func todayZone(_ app: XCUIApplication) -> String? {
        for zone in ["Deficit", "Surplus", "Maintenance"] {
            if app.staticTexts[zone].waitForExistence(timeout: 10) { return zone }
        }
        return nil
    }

    /// Today's "Projected day" figure, parsed from the hero's
    /// footnote ("Projected day: +1852 kcal · Target 2584").
    private func projectedDayValue(_ app: XCUIApplication) -> Int? {
        let el = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Projected day:")).firstMatch
        guard el.waitForExistence(timeout: 10) else { return nil }
        let parts = el.label.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        return Int(parts[2]
            .replacingOccurrences(of: "+", with: "")
            .replacingOccurrences(of: ",", with: ""))
    }

    func testProof08WhoopMock() {
        // Launch 1: seeded persona. SeedData's WHOOP rows mirror
        // the mock service's persona; the data source in this
        // (debug/test) build defaults to Mock.
        let app = launch(["-seedHistory"])
        dismissRestoredWorkout(app)
        goTab(app, "Today")
        XCTAssertNotNil(todayZone(app), "Today must show a deficit zone from mock WHOOP burn")
        let projectedBefore = projectedDayValue(app)
        XCTAssertNotNil(projectedBefore, "Today must show a Projected day figure")
        // The burn behind the deficit: Today's Sources breakdown.
        let sources = app.buttons["Calorie sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 10))
        pause(3)
        shot(app, "Proof08-TodayBefore")
        sources.tap()
        XCTAssertTrue(app.staticTexts["Sources"].waitForExistence(timeout: 5))
        pause(5)
        shot(app, "Proof08-SourcesBefore")
        goBack(app)

        // The connect path, tap by tap: Profile → Calorie burn →
        // WHOOP → the connect screen with its Connect WHOOP
        // button. (Free users get the paywall here instead; this
        // persona is Pro, as a connected user would be.)
        goTab(app, "Profile")
        let whoopRow = row(app, containing: "WHOOP")
        reveal(whoopRow, in: app)
        XCTAssertTrue(whoopRow.waitForExistence(timeout: 5),
                      "Profile must list the WHOOP row")
        pause(3)
        whoopRow.tap()
        let connect = app.buttons["Connect WHOOP"]
        XCTAssertTrue(connect.waitForExistence(timeout: 8),
                      "the WHOOP screen must offer Connect WHOOP")
        pause(6)
        shot(app, "Proof08-WhoopConnectScreen")
        goBack(app)

        // Prove the data source is the mock: tap the version row
        // five times (test-build gate) to reveal the Developer
        // section, open it, and hold on the WHOOP data-source
        // picker, which reads Mock WHOOP in this build.
        let versionRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Version 1.0")).firstMatch
        reveal(versionRow, in: app)
        if versionRow.waitForExistence(timeout: 5) {
            for _ in 0..<5 { versionRow.tap() }
            let devRow = app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", "Data source and debug")).firstMatch
            reveal(devRow, in: app, maxSwipes: 4)
            if devRow.waitForExistence(timeout: 5) {
                devRow.tap()
                let mock = app.staticTexts.matching(
                    NSPredicate(format: "label CONTAINS %@", "Mock")).firstMatch
                _ = mock.waitForExistence(timeout: 5)
                pause(6)
                shot(app, "Proof08-DeveloperMockSource")
                goBack(app)
            }
        }
        app.terminate()
        pause(2)

        // Launch 2: same seeded persona, but today's mock WHOOP
        // burn is now the fixed 12,970 kJ (≈3,100 kcal) applied by
        // the app's own screenshot-mode seam. The deficit on
        // Today must move to match the new burn.
        let app2 = launch(["-seedHistory", "-ffScreenshotMode"])
        dismissRestoredWorkout(app2)
        goTab(app2, "Today")
        XCTAssertNotNil(todayZone(app2))
        // Build 31 (item 10): the projected day must TRACK the
        // burn. Build 30 showed +2334 on both launches because
        // the projection sat pinned at its cap; with today's
        // mock burn now ~3,100 kcal instead of ~2,477, the
        // projection must be higher.
        let projectedAfter = projectedDayValue(app2)
        XCTAssertNotNil(projectedAfter)
        if let projectedBefore, let projectedAfter {
            XCTAssertGreaterThan(projectedAfter, projectedBefore,
                                 "Projected day must rise when the burn rises")
        }
        pause(3)
        let sources2 = app2.buttons["Calorie sources"]
        XCTAssertTrue(sources2.waitForExistence(timeout: 10))
        shot(app2, "Proof08-TodayAfter")
        sources2.tap()
        XCTAssertTrue(app2.staticTexts["Sources"].waitForExistence(timeout: 5))
        pause(6)
        shot(app2, "Proof08-SourcesAfter")
    }

    // MARK: - Check 11: free tier

    func testProof11FreeTier() {
        // Phase 1 — the check 11 FAIL itself (item 3): a fresh
        // free user finishes onboarding and lands on Today with
        // NO paywall opening by itself. completeOnboarding
        // asserts the paywall never appears.
        let fresh = launch([])
        completeOnboarding(fresh)
        pause(4)
        // Nudge Today up a little before the shot: in the fresh
        // state the stats row rests at the fold above the
        // quick-log band, and the recording must show Eaten,
        // Burned and Remaining fully readable (item 4) — never
        // cut by the fold and never under the button.
        let todayScroll = fresh.scrollViews.firstMatch
        let dragStart = todayScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.60))
        let dragEnd = todayScroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.51))
        dragStart.press(forDuration: 0.1, thenDragTo: dragEnd)
        pause(1)
        shot(fresh, "Proof11-OnboardingEndsOnToday")
        fresh.terminate()
        pause(2)

        // Phase 2: the seeded free-tier journey.
        let app = launch(["-seedHistory", "-ffFreeTier"])
        dismissRestoredWorkout(app)
        // Basic Today works.
        goTab(app, "Today")
        XCTAssertNotNil(todayZone(app), "free Today must show the basic deficit zone")
        pause(4)
        shot(app, "Proof11-FreeToday")

        // Free food logging works: describe a meal and estimate it
        // (deterministic built-in parser, no network).
        goTab(app, "Food")
        let photoRow = row(app, containing: "Log by photo")
        reveal(photoRow, in: app, maxSwipes: 8)
        XCTAssertTrue(photoRow.waitForExistence(timeout: 5))
        photoRow.tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        pause(2)
        app.buttons["Estimate"].tap()
        XCTAssertTrue(app.staticTexts["Estimate — check and edit"]
            .waitForExistence(timeout: 5))
        pause(5)
        shot(app, "Proof11-FreeFoodEstimate")
        // Complete the free food log: save the estimate. (Run 2
        // evidence: after estimating, the sheet's Cancel is
        // disabled and the sheet covers the tab bar, so the only
        // way forward is saving — which is the stronger proof
        // anyway: a free user can finish a food log.)
        let saveEstimate = app.buttons["Save estimate"]
        reveal(saveEstimate, in: app, maxSwipes: 8)
        XCTAssertTrue(saveEstimate.waitForExistence(timeout: 5),
                      "estimating must offer Save estimate")
        saveEstimate.tap()
        let fieldGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: field)
        XCTAssertTrue(XCTWaiter.wait(for: [fieldGone], timeout: 8) == .completed,
                      "saving the estimate must dismiss the log sheet")
        pause(2)

        // Free workout logging works: the Workouts tab offers the
        // templates and the start controls.
        goTab(app, "Workouts")
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5),
                      "free Workouts must list the seeded templates")
        pause(4)
        shot(app, "Proof11-FreeWorkouts")

        // Apple Health sync entry is present on Profile for free
        // users (the row itself; the system permission sheet is a
        // real-device surface).
        goTab(app, "Profile")
        let healthRow = app.buttons["profile.appleHealthRow"]
        reveal(healthRow, in: app, maxSwipes: 6)
        XCTAssertTrue(healthRow.waitForExistence(timeout: 5),
                      "free Profile must offer the Apple Health row")
        pause(4)

        // Pro is locked clearly and honestly: tapping the WHOOP
        // row brings the paywall, not the feature. The row is a
        // plain-style row whose blank middle does not respond
        // (ScreenshotTests' finding), so tap its text label and
        // retry until the paywall is up.
        let whoopRow = row(app, containing: "WHOOP")
        reveal(whoopRow, in: app, maxSwipes: 6)
        XCTAssertTrue(whoopRow.waitForExistence(timeout: 5))
        var paywallUp = false
        for _ in 0..<3 where !paywallUp {
            let label = whoopRow.staticTexts["WHOOP"].firstMatch
            (label.exists ? label : whoopRow).tap()
            paywallUp = app.staticTexts["Know your true deficit."]
                .waitForExistence(timeout: 6)
        }
        XCTAssertTrue(paywallUp, "a locked Pro feature must show the paywall")
        // Item 9: with the build 31 reorder, both plan prices,
        // the trial button, and Restore purchases are on the
        // first screen — no scrolling to find them.
        XCTAssertTrue(app.buttons["Yearly plan"].waitForExistence(timeout: 30),
                      "the Yearly plan must load from the StoreKit configuration")
        XCTAssertTrue(app.buttons["Monthly plan"].exists)
        XCTAssertTrue(app.buttons["Start free trial"].exists)
        XCTAssertTrue(app.buttons["Restore purchases"].exists)
        XCTAssertTrue(app.buttons["Restore purchases"].isHittable,
                      "Restore purchases must be visible without scrolling")
        pause(6)
        shot(app, "Proof11-FreePaywallLock")
        app.buttons["Close"].tap()
        pause(2)
    }

    // MARK: - Check 12: back button preserves input

    func testProof12BackPreservesInput() {
        let app = launch([])
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Back"].exists,
                       "the first onboarding step has no Back button")
        pause(3)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        let back = app.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5),
                      "the second step must show a Back button")
        let field = app.textFields["Current weight"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("180")
        pause(3)
        shot(app, "Proof12-TypedBeforeBack")
        back.tap()
        XCTAssertTrue(app.staticTexts["Know your deficit."].waitForExistence(timeout: 5),
                      "Back must return to the goal step")
        pause(3)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "180",
                       "weight typed before Back must still be in the field")
        pause(6)
        shot(app, "Proof12-TypedAfterBack")
    }

    // MARK: - Check 13: empty and error states

    func testProof13EmptyAndErrorStates() {
        // Fresh, empty screens.
        let app = launch(["-seedNoHealth"])
        completeOnboarding(app)
        // The line sits below the fold on a small iPhone: give it
        // time, then scroll it into the tree (run 1 failed here).
        let noWorkout = app.staticTexts["No workout logged yet today."]
        if !noWorkout.waitForExistence(timeout: 10) {
            reveal(noWorkout, in: app, maxSwipes: 4)
        }
        XCTAssertTrue(noWorkout.waitForExistence(timeout: 5),
                      "fresh Today must show the no-workout empty state")
        pause(4)
        shot(app, "Proof13-EmptyToday")
        goTab(app, "Workouts")
        let emptyHistory = app.staticTexts["No workouts yet. Start one above."]
        if !emptyHistory.waitForExistence(timeout: 3) {
            // The History section sits below the fold now that
            // the + button lives in a fixed band under the list
            // (build 31): scroll it into the realized region.
            reveal(emptyHistory, in: app, maxSwipes: 3)
        }
        XCTAssertTrue(emptyHistory.waitForExistence(timeout: 5))
        pause(4)
        shot(app, "Proof13-EmptyWorkouts")
        goTab(app, "Food")
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        pause(3)

        // Error state 1: a food search with no results answers in
        // plain language and does not hang on a loading state.
        let searchRow = app.buttons["Search foods"]
        XCTAssertTrue(searchRow.waitForExistence(timeout: 5))
        searchRow.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("zzzzqqq")
        let searchKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label ==[c] %@", "Search")).firstMatch
        if searchKey.waitForExistence(timeout: 3) { searchKey.tap() }
        let noMatches = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "No matches")).firstMatch
        if !noMatches.waitForExistence(timeout: 30) {
            // Bounded one-time retry for the simulator network
            // drops (NSURLError -1009, ios-tests runs 86-90):
            // clear and run the same query once more.
            let clear = app.searchFields.buttons["Clear text"]
            if clear.waitForExistence(timeout: 2) {
                clear.tap()
            } else {
                field.tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
            }
            field.tap()
            field.typeText("zzzzqqq")
            if searchKey.waitForExistence(timeout: 3) { searchKey.tap() }
        }
        XCTAssertTrue(noMatches.waitForExistence(timeout: 30),
                      "a no-results search must show the plain-language empty state")
        XCTAssertTrue(app.buttons["Create a custom food"].exists,
                      "the custom food offer in the message must be a real button")
        pause(6)
        shot(app, "Proof13-SearchNoResults")
        // Build 31 (item 12): clearing the query clears the
        // message with it. Build 30 left "No matches" on screen
        // over the returning Recent list.
        let clearText = app.searchFields.buttons["Clear text"]
        if clearText.waitForExistence(timeout: 3) { clearText.tap() }
        let noMatchesGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: noMatches)
        XCTAssertTrue(XCTWaiter.wait(for: [noMatchesGone], timeout: 5) == .completed,
                      "clearing the query must clear the No matches message")
        pause(4)
        shot(app, "Proof13-NoMatchesCleared")
        let close = app.buttons["close"]
        if close.waitForExistence(timeout: 3) { close.tap() }
        pause(2)
        app.terminate()

        // Error state 2: an invalid weight entry is refused with
        // a plain-language message and nothing is saved.
        let app2 = launch(["-seedHistory"])
        dismissRestoredWorkout(app2)
        XCTAssertTrue(app2.buttons["Quick log"].waitForExistence(timeout: 10))
        app2.buttons["Quick log"].tap()
        XCTAssertTrue(app2.staticTexts["Quick log"].waitForExistence(timeout: 5))
        let rowB = app2.buttons["Log weight"]
        XCTAssertTrue(rowB.waitForExistence(timeout: 5))
        rowB.tap()
        let weightField = app2.textFields["Weight in pounds"]
        XCTAssertTrue(weightField.waitForExistence(timeout: 5))
        weightField.tap()
        weightField.typeText("0")
        pause(2)
        app2.buttons["Save weight"].tap()
        let error = app2.staticTexts["Enter a weight above 0 and below 1000."]
        XCTAssertTrue(error.waitForExistence(timeout: 5),
                      "an invalid weight must show its plain-language error")
        pause(6)
        shot(app2, "Proof13-InvalidWeightError")
    }

    // MARK: - Check 14: consistency (Settings, Help, paywall)

    func testProof14Consistency() {
        let app = launch(["-seedHistory"])
        dismissRestoredWorkout(app)
        // Settings (Profile): hold on the settings list.
        goTab(app, "Profile")
        pause(4)
        shot(app, "Proof14-SettingsTop")
        app.swipeUp()
        pause(3)

        // Help: since build 31 the support email is printed
        // as visible text under Contact support (item 6) — the
        // version row reads 1.0 (33), and the Pro FAQ states
        // what is free.
        let help = app.buttons["profile.helpRow"]
        reveal(help, in: app)
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        // Found by identifier, not by a buttons query: as a
        // Link inside a Form the row is not reliably exposed as
        // a Button (runs 80 and 81 both failed to find it that
        // way), while its accessibility identifier is stable.
        let contact = app.descendants(matching: .any)["help.contactRow"]
        reveal(contact, in: app, maxSwipes: 4)
        _ = contact.waitForExistence(timeout: 5)
        let emailText = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "daniel.samir1@gmail.com")).firstMatch
        reveal(emailText, in: app, maxSwipes: 4)
        XCTAssertTrue(emailText.waitForExistence(timeout: 5),
                      "Help must print the support email as visible text")
        pause(5)
        shot(app, "Proof14-HelpContact")
        // Bring Contact support back before tapping it: the
        // scroll DOWN to the email row pushes this row off the
        // TOP of the form and out of the tree, so recovery
        // swipes down, not up (run 81 swiped up six times and
        // the tap still found nothing).
        var backAttempts = 0
        while !contact.exists && backAttempts < 5 {
            app.swipeDown()
            backAttempts += 1
        }
        XCTAssertTrue(contact.exists,
                      "the Contact support row must be on the Help screen")
        // Open Contact support as far as the simulator allows:
        // the mailto tries to open Mail. Whatever the system
        // does with it is recorded; nothing is ever sent. Then
        // come back to the app (dismissing a system alert if
        // one appeared) and carry on.
        if contact.isHittable {
            contact.tap()
            pause(4)
        }
        shot(app, "Proof14-ContactSupportTap")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let sbCancel = springboard.buttons["Cancel"]
        if sbCancel.waitForExistence(timeout: 2) { sbCancel.tap() }
        app.activate()
        pause(2)
        let faq = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "What does FuelForm Pro include")).firstMatch
        reveal(faq, in: app, maxSwipes: 8)
        if faq.waitForExistence(timeout: 5) {
            faq.tap()
            let freeClaim = app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "are free")).firstMatch
            _ = freeClaim.waitForExistence(timeout: 5)
            pause(6)
            shot(app, "Proof14-HelpProFAQ")
        }
        let version = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "1.0 (33)")).firstMatch
        reveal(version, in: app, maxSwipes: 8)
        _ = version.waitForExistence(timeout: 5)
        pause(4)
        goBack(app)

        // Terms of Use: states the prices and trial in prose,
        // and since build 31 its Contact area prints the
        // support email as text (item 6).
        let terms = app.buttons["profile.termsRow"]
        reveal(terms, in: app, maxSwipes: 6)
        if terms.waitForExistence(timeout: 5) {
            terms.tap()
            pause(6)
            app.swipeUp()
            pause(4)
            shot(app, "Proof14-Terms")
            let termsEmail = app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "daniel.samir1@gmail.com")).firstMatch
            reveal(termsEmail, in: app, maxSwipes: 14)
            XCTAssertTrue(termsEmail.waitForExistence(timeout: 5),
                          "the Terms contact area must print the support email")
            pause(5)
            shot(app, "Proof14-TermsContact")
            goBack(app)
        }
        app.terminate()
        pause(2)

        // Paywall (free persona): both plans with their prices
        // and the 14-day free trial wording, held to read.
        let free = launch(["-seedHistory", "-ffFreeTier"])
        goTab(free, "Profile")
        // Open the paywall through Profile's own "See FuelForm
        // Pro plans" row — the direct route (run 2 evidence: a
        // bare tap on the WHOOP row did not open it).
        let plansRow = row(free, containing: "See FuelForm Pro plans")
        reveal(plansRow, in: free, maxSwipes: 6)
        XCTAssertTrue(plansRow.waitForExistence(timeout: 5))
        plansRow.tap()
        XCTAssertTrue(free.staticTexts["Know your true deficit."].waitForExistence(timeout: 8))
        let yearly = free.buttons["Yearly plan"]
        let monthly = free.buttons["Monthly plan"]
        XCTAssertTrue(yearly.waitForExistence(timeout: 30),
                      "the Yearly plan must load from the StoreKit configuration")
        _ = monthly.waitForExistence(timeout: 5)
        // Build 31 (item 9): NO scrolling — the reorder puts
        // both plans, the trial button, and Restore purchases
        // on the first screen.
        XCTAssertTrue(free.buttons["Start free trial"].exists)
        XCTAssertTrue(free.buttons["Restore purchases"].isHittable,
                      "Restore purchases must be visible without scrolling")
        pause(8)
        shot(free, "Proof14-PaywallPlans")
    }

    // MARK: - Check 15: design walk of every main screen

    func testProof15DesignWalk() {
        // Onboarding screens.
        let fresh = launch(["-seedNoHealth"])
        XCTAssertTrue(fresh.staticTexts["Know your deficit."].waitForExistence(timeout: 10))
        pause(3)
        shot(fresh, "Proof15-Onboarding")
        completeOnboarding(fresh)
        // Today (fresh persona).
        pause(3)
        shot(fresh, "Proof15-Today")
        fresh.terminate()
        pause(2)

        // Seeded persona: the full screen set.
        let app = launch(["-seedHistory"])
        dismissRestoredWorkout(app)
        goTab(app, "Today")
        // Item 4, asserted geometrically: the Remaining value
        // and the quick-log (+) button must not overlap. Build
        // 30's overlay put the button on top of the value.
        let remaining = app.staticTexts["today.remainingValue"]
        XCTAssertTrue(remaining.waitForExistence(timeout: 10),
                      "Today must show the Remaining value")
        let quickLog = app.buttons["Quick log"]
        XCTAssertTrue(quickLog.exists)
        XCTAssertFalse(remaining.frame.intersects(quickLog.frame),
                       "the + button must never cover the Remaining value")
        shot(app, "Proof15-TodaySeeded")
        // Sources.
        let sources = app.buttons["Calorie sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 10))
        sources.tap()
        XCTAssertTrue(app.staticTexts["Sources"].waitForExistence(timeout: 5))
        pause(3)
        shot(app, "Proof15-Sources")
        goBack(app)
        // Weekly Report (via Today's Progress screen).
        let progress = app.buttons["Progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        progress.tap()
        let reportRow = row(app, containing: "Weekly report")
        reveal(reportRow, in: app, maxSwipes: 10)
        XCTAssertTrue(reportRow.waitForExistence(timeout: 5))
        reportRow.tap()
        XCTAssertTrue(app.staticTexts["Last 7 days"].waitForExistence(timeout: 5))
        pause(3)
        shot(app, "Proof15-WeeklyReport")
        goBack(app)
        // Nutrition / Food.
        goTab(app, "Food")
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        pause(3)
        shot(app, "Proof15-Nutrition")
        // Workouts + History (templates above, history below).
        goTab(app, "Workouts")
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        pause(3)
        shot(app, "Proof15-Workouts")
        app.swipeUp()
        pause(3)
        shot(app, "Proof15-History")
        // Profile / Settings.
        goTab(app, "Profile")
        pause(3)
        shot(app, "Proof15-Profile")
        app.swipeUp()
        pause(2)
        // Help.
        let help = app.buttons["profile.helpRow"]
        reveal(help, in: app, maxSwipes: 6)
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        pause(3)
        shot(app, "Proof15-Help")
        goBack(app)
        showVersionInHelp(app)
        app.terminate()
        pause(2)

        // Paywall (free persona).
        let free = launch(["-seedHistory", "-ffFreeTier"])
        goTab(free, "Profile")
        let plansRow = row(free, containing: "See FuelForm Pro plans")
        reveal(plansRow, in: free, maxSwipes: 6)
        XCTAssertTrue(plansRow.waitForExistence(timeout: 5))
        plansRow.tap()
        XCTAssertTrue(free.staticTexts["Know your true deficit."].waitForExistence(timeout: 8))
        _ = free.buttons["Yearly plan"].waitForExistence(timeout: 30)
        XCTAssertTrue(free.buttons["Restore purchases"].isHittable,
                      "the paywall must open with prices, trial, and restore already visible")
        pause(3)
        shot(free, "Proof15-Paywall")
    }
}
