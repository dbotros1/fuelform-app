import XCTest

/// Photo log (describe-a-meal estimate), end to end (audit gap
/// G2): earlier suites stopped at the Estimate screen and asserted
/// the "Save estimate" button existed — no test ever tapped it.
/// This file completes the save and proves the parsed items land
/// in Nutrition with the estimate's numbers, and covers the
/// discard confirmation that protects a typed description.
///
/// The estimate comes from the app's built-in food table
/// (FoodParser), so it is fully deterministic: "2 eggs, toast with
/// butter, black coffee" parses to Egg 140 kcal, Toast 80 kcal,
/// Butter 100 kcal, Black Coffee 2 kcal — 322 kcal and 15 g of
/// protein in total, saved under Lunch (the screen's default
/// meal).
final class PhotoLogUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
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

    /// Nutrition tab → "Log by photo" row (it sits in the Library
    /// section, below the fold — same reach pattern PaywallUITests
    /// uses).
    private func openPhotoLog(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Food"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Food"].tap()
        let photoRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Log by photo")).firstMatch
        var attempts = 0
        while !photoRow.exists && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(photoRow.waitForExistence(timeout: 5),
                      "Nutrition must offer the photo log")
        photoRow.tap()
        XCTAssertTrue(app.textFields["Meal description"].waitForExistence(timeout: 5),
                      "the photo log must present its description field")
    }

    private func assertVisible(_ app: XCUIApplication, _ text: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let el = app.staticTexts[text]
        var swipes = 0
        while !el.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(el.exists, "'\(text)' must be visible", file: file, line: line)
    }

    /// Describe a meal, estimate it, save the estimate, and prove
    /// every parsed item is in Nutrition under Lunch with the
    /// estimate's calories — the fresh persona's day total is
    /// exactly the estimate total, 322 kcal, and Today counts the
    /// same food (its protein line reads 15 g eaten).
    func testEstimateSaveLandsInNutrition() {
        let app = launch(["-seedNoHealth"])
        completeOnboarding(app)
        openPhotoLog(app)

        let field = app.textFields["Meal description"]
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        app.buttons["Estimate"].tap()

        // The estimate section renders below the description
        // section. Tapping Estimate drops the keyboard (the app
        // resigns the description field), so the section can be
        // scrolled into view — build 38's recording shows the
        // old behavior, the parsed items ghosting through the
        // still-up keyboard while these swipes were absorbed by
        // it. A Form only materializes rows near the visible
        // area, so scroll the Save button into the tree before
        // asserting on it.
        let saveEstimate = app.buttons["Save estimate"]
        var swipes = 0
        while !saveEstimate.exists && swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(saveEstimate.waitForExistence(timeout: 5),
                      "estimating must offer Save estimate")
        for item in ["Egg", "Toast", "Butter", "Black Coffee"] {
            XCTAssertTrue(app.staticTexts[item].exists,
                          "the estimate must list \(item)")
        }
        app.buttons["Save estimate"].tap()

        // The sheet dismisses back to Nutrition. The list is
        // still scrolled to the Library section from opening the
        // sheet, so scroll back to the top, where the day total
        // sits: it must be the estimate total and only the
        // estimate total (fresh persona, nothing else logged).
        // 15 s, not 5: on Codemagic's slower simulators the
        // sheet-dismissal state reached the accessibility tree
        // after 5 s (run 92's discard test failed on exactly
        // this window). The assertion — the sheet is gone — is
        // unchanged. Same for the two waits in the discard test
        // below.
        let fieldGone = NSPredicate(format: "exists == false")
        expectation(for: fieldGone, evaluatedWith: app.textFields["Meal description"])
        waitForExpectations(timeout: 15)
        let total = app.staticTexts["322 kcal"]
        var downSwipes = 0
        while !total.exists && downSwipes < 8 {
            app.swipeDown()
            downSwipes += 1
        }
        XCTAssertTrue(total.exists,
                      "the Nutrition day total must equal the 322 kcal estimate")
        for item in ["Egg", "Toast", "Butter", "Black Coffee"] {
            assertVisible(app, item)
        }
        for kcal in ["140 kcal", "80 kcal", "100 kcal", "2 kcal"] {
            XCTAssertTrue(app.staticTexts[kcal].exists,
                          "the saved entries must carry the estimate's \(kcal)")
        }

        // Today consumed the same entries: the protein card's
        // eaten figure is the estimate's 15 g (2 eggs 12 g +
        // toast 3 g). The header renders "15 / <target> g" — the
        // target depends on the profile, the 15 does not.
        app.tabBars.buttons["Today"].tap()
        let protein = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "15 / ")).firstMatch
        var proteinSwipes = 0
        while !protein.exists && proteinSwipes < 6 {
            app.swipeUp()
            proteinSwipes += 1
        }
        XCTAssertTrue(protein.exists,
                      "Today's protein line must show the saved estimate's 15 g eaten")
    }

    /// Leaving the photo log with a description typed must ask
    /// first; "Keep editing" returns to the sheet with the text
    /// intact, and the destructive choice then dismisses without
    /// saving anything.
    func testPhotoLogDiscardWithTextAsksFirst() {
        let app = launch(["-seedHistory"])
        openPhotoLog(app)

        let field = app.textFields["Meal description"]
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        app.buttons["Cancel"].tap()

        let discard = app.buttons["Discard meal"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5),
                      "leaving with a typed description must ask before discarding")
        XCTAssertTrue(app.buttons["Keep editing"].exists,
                      "the discard dialog must offer Keep editing")
        app.buttons["Keep editing"].tap()

        let dialogGone = NSPredicate(format: "exists == false")
        expectation(for: dialogGone, evaluatedWith: discard)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(field.waitForExistence(timeout: 5),
                      "Keep editing must return to the photo log sheet")
        XCTAssertEqual(field.value as? String, "2 eggs, toast with butter, black coffee",
                       "the typed description must survive the discard dialog")

        // And the destructive path really does leave without
        // saving: Cancel again, discard, and the sheet is gone.
        // (The Nutrition list is still scrolled to the Library
        // section, so scroll back up to its first section.)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        expectation(for: dialogGone, evaluatedWith: app.textFields["Meal description"])
        waitForExpectations(timeout: 15)
        let breakfast = app.staticTexts["Breakfast"]
        var downSwipes = 0
        while !breakfast.exists && downSwipes < 8 {
            app.swipeDown()
            downSwipes += 1
        }
        XCTAssertTrue(breakfast.exists,
                      "discarding must return to the Nutrition tab")
    }
}
