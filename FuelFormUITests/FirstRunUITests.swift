import XCTest

/// First-run personas (day-one readiness): a brand-new user with
/// no account, no Watch, no WHOOP, and Apple Health declined
/// (-seedNoHealth). Every tab must render real content, every
/// empty state must show its designed message, the HealthKit
/// re-request path from inside the app must work, and the app must
/// render in both appearances. Nothing here may end in a blank
/// screen or an error code.
final class FirstRunUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The full first-run walk: onboarding with real input, then
    /// every tab's fresh-user content.
    func testFirstRunWalkthroughAndEmptyStates() {
        let app = launch(["-seedNoHealth"])

        // Onboarding, step by step, with valid typed input. The
        // 3-step flow asks Goal, then Weight, then Permissions;
        // height, age, and activity start from defaults and are
        // fine-tuned later in Profile.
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

        // The health sheet is suppressed for this persona
        // (-seedNoHealth), and a paywall, if one appears, closes.
        if app.staticTexts["Know your true deficit."].waitForExistence(timeout: 3) {
            app.buttons["Close"].tap()
        }

        // Today: a real hero (estimate-based), the designed
        // no-workout line, no blank screen.
        XCTAssertTrue(app.tabBars.buttons["Today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Deficit"].waitForExistence(timeout: 10)
                      || app.staticTexts["Surplus"].exists
                      || app.staticTexts["Maintenance"].exists,
                      "Today must show a deficit state for a fresh user")
        XCTAssertTrue(app.staticTexts["No workout logged yet today."].exists)
        screenshot(app, "FirstRun-Today")

        // Food: the logging actions are all present.
        app.tabBars.buttons["Food"].tap()
        XCTAssertTrue(app.buttons["Search foods"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Scan barcode"].exists)

        // Workouts: seeded templates plus the designed empty state.
        app.tabBars.buttons["Workouts"].tap()
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 5))
        // The History section can sit below the fold (the +
        // button's fixed band shortened the list, build 31):
        // scroll it into the realized region before asserting.
        let emptyHistory = app.staticTexts["No workouts yet. Start one above."]
        var historySwipes = 0
        while !emptyHistory.exists && historySwipes < 3 {
            app.swipeUp()
            historySwipes += 1
        }
        XCTAssertTrue(emptyHistory.exists)

        // Nutrition: meal sections with the designed empty rows.
        app.tabBars.buttons["Food"].tap()
        XCTAssertTrue(app.staticTexts["Breakfast"].waitForExistence(timeout: 5))
        // Each empty meal is a button that opens food search.
        let addBreakfast = app.buttons["Add food to Breakfast"]
        XCTAssertTrue(addBreakfast.exists)
        addBreakfast.tap()
        XCTAssertTrue(app.navigationBars["Search foods"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()

        // Profile, signed out: the sign-in choices and the plain
        // explanation, not an account error.
        app.tabBars.buttons["Profile"].tap()
        XCTAssertTrue(app.buttons["Use email instead"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "There is no FuelForm server"))
            .firstMatch.exists)
        screenshot(app, "FirstRun-Profile-SignedOut")

        // The email path opens with a labeled field.
        app.buttons["Use email instead"].tap()
        XCTAssertTrue(app.textFields["Email address"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
    }

    /// The re-request path the onboarding screen promises
    /// ("connect later in Settings"): Profile's Apple Health row
    /// presents the permission flow, and Not now returns cleanly.
    func testHealthReRequestFromProfile() {
        let app = launch(["-seedHistory"])
        XCTAssertTrue(app.tabBars.buttons["Profile"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Profile"].tap()

        let healthRow = app.buttons["profile.appleHealthRow"]
        var swipes = 0
        while !healthRow.exists && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(healthRow.waitForExistence(timeout: 5),
                      "Profile must offer the Apple Health connection")
        healthRow.tap()

        XCTAssertTrue(app.staticTexts["Connect Apple Health"].waitForExistence(timeout: 5),
                      "the permission flow must present its explanation")
        XCTAssertTrue(app.buttons["Not now"].exists)
        screenshot(app, "FirstRun-HealthPermission")
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.buttons["profile.appleHealthRow"].waitForExistence(timeout: 5),
                      "Not now must return to Profile, not an error")
    }

    /// Appearance: Today renders in dark mode and in light mode.
    func testTodayRendersInDarkMode() {
        let app = launch(["-seedHistory", "-AppleInterfaceStyle", "Dark"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        screenshot(app, "Today-DarkMode")
    }

    func testTodayRendersInLightMode() {
        let app = launch(["-seedHistory", "-AppleInterfaceStyle", "Light"])
        XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 15))
        screenshot(app, "Today-LightMode")
    }

}
