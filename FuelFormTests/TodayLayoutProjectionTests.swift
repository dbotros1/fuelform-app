import XCTest
@testable import FuelForm

/// Layout constants for the + button / tab-bar clearance, the
/// launch-flash store gate, and the end-of-day burn projection
/// that must track a WHOOP burn change (2,477 → 3,100 kcal).
final class TodayLayoutProjectionTests: XCTestCase {

    // MARK: - + button and tab-bar clearance (iPhone SE 375×667)

    func testAddButtonBandClearsTheFloatingButton() {
        // FFFloatingAddButton is 56 pt with 16 pt bottom pad.
        // The band adds an 8 pt top gap, so 80 pt is the floor
        // that keeps the button inside the band on every phone,
        // including iPhone SE.
        XCTAssertEqual(Double(FFChrome.addButtonBandMinHeight), 80, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(FFChrome.addButtonBandMinHeight, CGFloat(56 + 16))
        XCTAssertGreaterThan(FFChrome.scrollBottomClearance, 0)
    }

    func testCompactPhoneViewportLeavesRoomAboveTheBand() {
        // iPhone SE: 667 pt tall. Status bar 20, nav bar 44,
        // tab bar 49, add-button band 80. The remaining scroll
        // viewport must still be tall enough to show the Today
        // stats row once the user scrolls, with the + button
        // sitting entirely in the band below that viewport.
        XCTAssertEqual(Double(FFChrome.compactPhoneWidth), 375, accuracy: 0.001)
        XCTAssertEqual(Double(FFChrome.compactPhoneHeight), 667, accuracy: 0.001)
        let chrome = CGFloat(20 + 44 + 49) + FFChrome.addButtonBandMinHeight
        let viewport = FFChrome.compactPhoneHeight - chrome
        XCTAssertGreaterThan(viewport, 400,
                             "SE scroll viewport must stay large enough for Today cards")
        XCTAssertGreaterThan(FFChrome.scrollBottomClearance, 16,
                             "last rows need extra inset above the band on SE")
    }

    // MARK: - Projection tracks WHOOP burn 2477 → 3100

    func testWhoopBurnChangeMovesProjectedDayByTheSameDelta() {
        // Check 08: mock WHOOP burn moves from ~2,477 to 3,100
        // kcal. At a fixed elapsed fraction and typical day the
        // projection must rise by exactly 3,100 − 2,477 = 623.
        let fraction = 0.63
        let typical = 2616.0
        let low = DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 2477,
            typicalFractionElapsedByNow: fraction,
            typicalDailyBurn: typical)
        let high = DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 3100,
            typicalFractionElapsedByNow: fraction,
            typicalDailyBurn: typical)
        XCTAssertEqual(high - low, 623, accuracy: 0.001)
        XCTAssertGreaterThan(high, low)
        // Hand values: remainder = 2616 × (1 − 0.63) = 967.92
        XCTAssertEqual(low, 2477 + 2616 * 0.37, accuracy: 0.001)
        XCTAssertEqual(high, 3100 + 2616 * 0.37, accuracy: 0.001)
    }

    func testProjectionNeverSitsOnACapWhenBurnRises() {
        // Build 30 pinned the projection at +2334 once the old
        // extrapolate-then-cap formula hit 1.5× typical. The
        // additive formula has no cap, so 2,477 and 3,100 cannot
        // collapse to the same projected day.
        let typical = 2616.0
        let fraction = 0.63
        let low = DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 2477, typicalFractionElapsedByNow: fraction,
            typicalDailyBurn: typical)
        let high = DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 3100, typicalFractionElapsedByNow: fraction,
            typicalDailyBurn: typical)
        XCTAssertNotEqual(low, high)
        XCTAssertGreaterThan(low, 2477)
        XCTAssertGreaterThan(high, 3100)
    }

    func testProjectionRejectsNonFiniteBurn() {
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: .nan, typicalFractionElapsedByNow: 0.6,
            typicalDailyBurn: 2600), 0, accuracy: 0.001)
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: .infinity, typicalFractionElapsedByNow: 0.6,
            typicalDailyBurn: 2600), 0, accuracy: 0.001)
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: -100, typicalFractionElapsedByNow: 0.6,
            typicalDailyBurn: 2600), 0, accuracy: 0.001)
    }

    func testProjectionNeverFallsBelowBurnSoFar() {
        let projected = DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 3100, typicalFractionElapsedByNow: 1,
            typicalDailyBurn: 2600)
        XCTAssertEqual(projected, 3100, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(projected, 3100)
    }

    // MARK: - AppState projection helper (same 2477 → 3100 path)

    @MainActor
    func testAppStateProjectionUsesTheSameEngine() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let noon = calendar.date(from: DateComponents(
            year: 2026, month: 6, day: 15, hour: 12))!
        let fraction = AppState.typicalBurnFractionElapsed(now: noon, calendar: calendar)
        XCTAssertGreaterThanOrEqual(fraction, 0.05)
        XCTAssertLessThanOrEqual(fraction, 0.98)

        let typical = 2616.0
        let low = AppState.projectedEndOfDayBurn(
            burnSoFar: 2477, typicalDailyBurn: typical, now: noon, calendar: calendar)
        let high = AppState.projectedEndOfDayBurn(
            burnSoFar: 3100, typicalDailyBurn: typical, now: noon, calendar: calendar)
        XCTAssertEqual(high - low, 623, accuracy: 0.001)
        XCTAssertEqual(low, DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 2477, typicalFractionElapsedByNow: fraction,
            typicalDailyBurn: typical), accuracy: 0.001)
        XCTAssertEqual(high, DeficitEngine.projectedEndOfDayBurn(
            burnSoFar: 3100, typicalFractionElapsedByNow: fraction,
            typicalDailyBurn: typical), accuracy: 0.001)
    }

    @MainActor
    func testTypicalBurnFractionIsDeterministicAtAFixedInstant() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let morning = calendar.date(from: DateComponents(
            year: 2026, month: 6, day: 15, hour: 5))!
        let evening = calendar.date(from: DateComponents(
            year: 2026, month: 6, day: 15, hour: 21))!
        let a = AppState.typicalBurnFractionElapsed(now: morning, calendar: calendar)
        let b = AppState.typicalBurnFractionElapsed(now: morning, calendar: calendar)
        XCTAssertEqual(a, b, accuracy: 0.0000001)
        XCTAssertLessThan(a, AppState.typicalBurnFractionElapsed(now: evening, calendar: calendar))
        // 5 AM: 5/24 × 0.92 + 0.04 ≈ 0.2317
        XCTAssertEqual(a, min(0.98, max(0.05, (5.0 / 24.0) * 0.92 + 0.04)), accuracy: 0.0001)
    }

    // MARK: - Launch flash: store gate

    @MainActor
    func testEnergyStoreIsNotReadyWithoutAModelContext() {
        let previous = AppState.shared.modelContext
        AppState.shared.modelContext = nil
        defer { AppState.shared.modelContext = previous }
        XCTAssertFalse(AppState.shared.isEnergyStoreReady,
                       "Today must keep loadingHero up until the store is attached")
    }
}
