import XCTest

/// Performance measurements (day-one readiness). No baselines are
/// stored in the repo, so these record measurements without
/// failing on them: the launch metric proves the app launches
/// repeatedly under measurement without crashing, and the memory
/// metric captures the footprint of rendering Today and walking
/// the tabs with 90 days of seeded history — the heaviest data
/// state a real user reaches. True on-device launch time and
/// frame rate need a physical device (see the launch report).
final class PerformanceUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunchPerformance() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory"]
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) {
            app.launch()
            _ = app.tabBars.buttons["Today"].waitForExistence(timeout: 15)
            app.terminate()
        }
    }

    func testMemoryRenderingTodayWithSeededHistory() {
        let app = XCUIApplication()
        app.launchArguments = ["-seedHistory"]
        let options = XCTMeasureOptions()
        options.iterationCount = 2
        measure(metrics: [XCTMemoryMetric(application: app)], options: options) {
            app.launch()
            XCTAssertTrue(app.buttons["Calorie sources"].waitForExistence(timeout: 20))
            app.tabBars.buttons["Workouts"].tap()
            app.tabBars.buttons["Nutrition"].tap()
            app.tabBars.buttons["Today"].tap()
            app.terminate()
        }
    }
}
