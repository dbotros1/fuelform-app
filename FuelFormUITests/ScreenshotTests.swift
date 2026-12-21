import XCTest

/// App Store screenshot captures. These tests exist to produce the
/// listing images, in the order APPSTORE-METADATA.md lists them;
/// each capture is attached with lifetime .keepAlways so CI keeps
/// the PNGs as build artifacts.
///
/// Device sizes come from the CI device matrix, not from the test:
/// run this suite on the largest cell (iPhone Pro Max class) for
/// the 6.9 inch set and on a 6.5 inch device for the second set —
/// the test itself is size-agnostic and simply captures whatever
/// device it runs on. Names are stable across sizes so the two sets
/// line up file-for-file.
///
/// The functional assertions in here are deliberately light (the
/// real suites cover behavior); these tests fail loudly only when a
/// screen cannot be reached at all, which would make the capture
/// worthless anyway.
final class ScreenshotTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // Listing shots show the WHOOP source as Live, the way an App
        // Store user sees it. Debug builds default to the mock source,
        // which puts the "Sample WHOOP data" developer banner on Today
        // and Sources. The seeded persona's WHOOP days are stored
        // rows, so the screens still show WHOOP figures; with no
        // account connected, nothing calls WHOOP.
        // -ffScreenshotMode fixes the persona's today to a typical
        // deficit day (see FuelFormApp.bootstrap).
        app.launchArguments = args + ["-ff.whoop.dataSource", "live", "-ffScreenshotMode"]
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A main tab. iPhone shows a bottom tab bar; iPad can show the
    /// tabs as buttons outside a tab bar, so fall back to those.
    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let inBar = app.tabBars.buttons[name]
        if inBar.waitForExistence(timeout: 10) { return inBar }
        return app.buttons[name].firstMatch
    }

    private func row(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The rebuilt three-screen onboarding: goal, weight,
    /// permissions — then straight into the app. Also serves as the
    /// smoke test that the whole flow is skippable and lands on
    /// Today.
    func testCaptureOnboarding() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["What is your goal?"].waitForExistence(timeout: 10))
        capture(app, "Onboarding-1-Goal")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["What do you weigh?"].waitForExistence(timeout: 5))
        capture(app, "Onboarding-2-Weight")
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5))
        capture(app, "Onboarding-3-Permissions")
        continueThroughHealthPriming(app)
        XCTAssertTrue(tab(app, "Today").waitForExistence(timeout: 10),
                      "Finishing onboarding must land on the main tabs")
    }

    /// Listing shots 1 and 3: Today with a live deficit, then the
    /// Sources breakdown behind it (seeded persona runs as Pro).
    func testCaptureTodayAndSources() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        capture(app, "AppStore-01-Today")
        app.buttons["Calorie sources"].tap()
        XCTAssertTrue(app.staticTexts["Sources"].waitForExistence(timeout: 5))
        capture(app, "AppStore-03-Sources")
    }

    /// Listing shot 2: a described meal estimated into nutrients,
    /// on the photo log's estimate screen.
    func testCaptureFoodParsing() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(tab(app, "Food").waitForExistence(timeout: 10))
        tab(app, "Food").tap()
        let photoRow = row(app, containing: "Log by photo")
        var attempts = 0
        while !photoRow.exists && attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(photoRow.waitForExistence(timeout: 5))
        photoRow.tap()
        let field = app.textFields["Meal description"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("2 eggs, toast with butter, black coffee")
        app.buttons["Estimate"].tap()
        XCTAssertTrue(app.staticTexts["Estimate — check and edit"].waitForExistence(timeout: 5))
        capture(app, "AppStore-02-FoodParse")
    }

    /// Listing shots 4 and 5: the weekly report (via Today's
    /// Progress card) and
    /// the Workouts tab with templates and personal records.
    func testCaptureWeeklyReportAndWorkouts() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        let progress = app.buttons["Progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        progress.tap()
        let reportRow = row(app, containing: "Weekly report")
        var swipes = 0
        while !(reportRow.exists && reportRow.isHittable) && swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(reportRow.waitForExistence(timeout: 5))
        reportRow.tap()
        XCTAssertTrue(app.staticTexts["Last 7 days"].waitForExistence(timeout: 5))
        capture(app, "AppStore-04-WeeklyReport")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tab(app, "Workouts").tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        capture(app, "AppStore-05-Workouts")
    }

    /// Listing shot 6: the paywall, from the free persona, with both
    /// plans and the trial terms loaded from the StoreKit
    /// configuration.
    func testCapturePaywall() {
        let app = launch(["-seedHistory", "-ffFreeTier"])
        XCTAssertTrue(tab(app, "Profile").waitForExistence(timeout: 10))
        tab(app, "Profile").tap()
        // Opened from Profile, so the screen behind the sheet is
        // Profile, not the free tier's Today numbers. A tap right
        // after the list scrolls can miss, so each row gets a retry.
        var shown = false
        for label in ["WHOOP", "Export CSV"] where !shown {
            let r = row(app, containing: label)
            for _ in 0..<3 where !shown {
                guard r.waitForExistence(timeout: 5) else { break }
                // Tap the row's label: the plain-style row has no
                // content shape, so its blank middle (where a bare
                // element tap lands) does not respond.
                let text = r.staticTexts[label].firstMatch
                (text.exists ? text : r).tap()
                shown = paywallShown(app, timeout: 6)
            }
        }
        if !shown { diagnose(app, "Debug-Paywall-open") }
        XCTAssertTrue(shown, "the paywall must open")
        // Plan rows are buttons labeled "Yearly plan" and "Monthly
        // plan"; their prices and trial text load from StoreKit.
        let yearly = app.buttons["Yearly plan"]
        let monthly = app.buttons["Monthly plan"]
        let loaded = yearly.waitForExistence(timeout: 30)
            && monthly.waitForExistence(timeout: 5)
        if !loaded { diagnose(app, "Debug-Paywall-plans") }
        XCTAssertTrue(loaded, "both plans must load from the StoreKit configuration")
        // Scroll in small steps until both plans sit fully on screen.
        // The bound is the paywall's own scroll area: on iPad the
        // sheet is a centered card, far shorter than the window.
        let sheet = app.scrollViews.containing(.button, identifier: "Yearly plan").firstMatch
        let window = sheet.exists ? sheet.frame : app.windows.firstMatch.frame
        for _ in 0..<8 where monthly.frame.maxY > window.maxY - 60 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: to)
            Thread.sleep(forTimeInterval: 0.6)
        }
        if monthly.frame.maxY > window.maxY - 60 || yearly.frame.minY < window.minY {
            diagnose(app, "Debug-Paywall-scroll")
        }
        Thread.sleep(forTimeInterval: 1)
        capture(app, "AppStore-06-Paywall")
    }

    private func paywallShown(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.staticTexts["Know your true deficit."].exists
                || app.buttons["Restore purchases"].exists
                || app.buttons["Yearly plan"].exists { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    /// Screen and element tree, kept with the run, for a step that
    /// did not land where expected.
    private func diagnose(_ app: XCUIApplication, _ name: String) {
        capture(app, name)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// The main tabs not covered above, for the listing's optional
    /// extra slots and for the launch report.
    func testCaptureRemainingTabs() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(tab(app, "Food").waitForExistence(timeout: 10))
        tab(app, "Food").tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        capture(app, "AppStore-Extra-Food")
        tab(app, "Profile").tap()
        XCTAssertTrue(app.staticTexts["FuelForm Pro"].waitForExistence(timeout: 5))
        capture(app, "AppStore-Extra-Profile")
    }
}
