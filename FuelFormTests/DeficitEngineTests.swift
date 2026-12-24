import XCTest
@testable import FuelForm

final class DeficitEngineTests: XCTestCase {

    // MARK: - Date helper (Calendar-based; no 86400-second math)

    private func makeDate(day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone.current
        let components = DateComponents(year: 2026, month: 1, day: day)
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    private func makeDays(_ pairs: [(burned: Double, eaten: Double)]) -> [DayEnergy] {
        pairs.enumerated().map { index, pair in
            DayEnergy(date: makeDate(day: index + 1), burned: pair.burned, eaten: pair.eaten)
        }
    }

    // MARK: - DayEnergy

    func testDayEnergyNet() {
        let day = DayEnergy(date: makeDate(day: 1), burned: 2500, eaten: 2000)
        XCTAssertEqual(day.net, 500, accuracy: 0.001) // deficit: positive
        let surplus = DayEnergy(date: makeDate(day: 2), burned: 2000, eaten: 2300)
        XCTAssertEqual(surplus.net, -300, accuracy: 0.001) // surplus: negative
    }

    // MARK: - Summarize

    func testSummarizeSevenDayTable() {
        let days = makeDays([(2500, 2000), (2400, 2100), (2600, 2300), (2300, 2000),
                             (2500, 2500), (2700, 2200), (2400, 1900)])
        let summary = DeficitEngine.summarize(days: days)
        XCTAssertEqual(summary.days, 7)
        XCTAssertEqual(summary.totalBurned, 17400, accuracy: 0.001)
        XCTAssertEqual(summary.totalEaten, 15000, accuracy: 0.001)
        XCTAssertEqual(summary.netKcal, 2400, accuracy: 0.001)
        XCTAssertEqual(summary.averageDailyNet, 2400.0 / 7.0, accuracy: 0.001)
        XCTAssertEqual(summary.estimatedFatLossLb, 2400.0 / 3500.0, accuracy: 0.0001)
        XCTAssertEqual(summary.estimatedWeightChangeKg, -2400.0 / 7700.0, accuracy: 0.0001)
        XCTAssertLessThan(summary.estimatedWeightChangeKg, 0) // deficit → loss → negative
        XCTAssertGreaterThan(summary.estimatedFatLossLb, 0)
    }

    func testSummarizeSurplusSigns() {
        // One surplus day: net = 2000 − 2600 = −600.
        // weight change = +600/7700 (a gain, positive); fat "loss" negative.
        let summary = DeficitEngine.summarize(days: makeDays([(2000, 2600)]))
        XCTAssertEqual(summary.netKcal, -600, accuracy: 0.001)
        XCTAssertEqual(summary.estimatedWeightChangeKg, 600.0 / 7700.0, accuracy: 0.0001)
        XCTAssertEqual(summary.estimatedFatLossLb, -600.0 / 3500.0, accuracy: 0.0001)
    }

    func testSummarizeEmptyIsAllZeros() {
        let summary = DeficitEngine.summarize(days: [])
        XCTAssertEqual(summary.days, 0)
        XCTAssertEqual(summary.totalBurned, 0, accuracy: 0.001)
        XCTAssertEqual(summary.totalEaten, 0, accuracy: 0.001)
        XCTAssertEqual(summary.netKcal, 0, accuracy: 0.001)
        XCTAssertEqual(summary.averageDailyNet, 0, accuracy: 0.001)
        XCTAssertEqual(summary.estimatedWeightChangeKg, 0, accuracy: 0.001)
        XCTAssertEqual(summary.estimatedFatLossLb, 0, accuracy: 0.001)
        XCTAssertTrue(summary.averageDailyNet.isFinite)
    }

    // MARK: - Projection

    func testProjectionBasic() {
        // 1200 kcal so far at 60% of the typical day elapsed → 1200 / 0.6 = 2000.
        // Typical burn 2600 caps at 3900, so the raw value stands.
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0.6,
                                                           typicalDailyBurn: 2600),
                       2000, accuracy: 0.001)
    }

    func testProjectionCappedAtOneAndAHalfTimesTypicalBurn() {
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0.02,
                                                           typicalDailyBurn: 2600),
                       3900, accuracy: 0.001)
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0,
                                                           typicalDailyBurn: 2600),
                       3900, accuracy: 0.001)
    }

    func testProjectionCapNeverDropsBelowBurnSoFar() {
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 5000,
                                                           typicalFractionElapsedByNow: 0.5,
                                                           typicalDailyBurn: 2500),
                       5000, accuracy: 0.001)
    }

    func testProjectionWithoutTypicalBurnAnchorIsUncapped() {
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0.02,
                                                           typicalDailyBurn: 0),
                       24000, accuracy: 0.001)
    }

    func testProjectionClampsFractionAboveOne() {
        // Fraction 1.5 clamps to 1 → projection is just the burn so far.
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 1.5,
                                                           typicalDailyBurn: 2600),
                       1200, accuracy: 0.001)
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 1,
                                                           typicalDailyBurn: 2600),
                       1200, accuracy: 0.001)
    }

    func testProjectionZeroBurnIsZero() {
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 0,
                                                           typicalFractionElapsedByNow: 0.6,
                                                           typicalDailyBurn: 2600),
                       0, accuracy: 0.001)
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 0,
                                                           typicalFractionElapsedByNow: 0.05,
                                                           typicalDailyBurn: 2600),
                       0, accuracy: 0.001)
    }

    // MARK: - Reality check

    /// 14 identical days: burned 2500, eaten 2000 → net 500/day.
    /// predictedDeficit = 14 × 500 = 7000; totalBurn = 14 × 2500 = 35000.
    private func fourteenDeficitDays() -> [DayEnergy] {
        makeDays(Array(repeating: (burned: 2500.0, eaten: 2000.0), count: 14))
    }

    func testRealityCheckRequiresFourteenDays() {
        // Same shape as the firing case below but only 13 days → nil.
        let days = makeDays(Array(repeating: (burned: 2500.0, eaten: 2000.0), count: 13))
        let result = DeficitEngine.realityCheck(days: days, smoothedWeightChangeKg: -0.45,
                                                currentCalorieTarget: 2000)
        XCTAssertNil(result)
    }

    func testRealityCheckDetectsOverestimatedBurn() {
        let result = DeficitEngine.realityCheck(days: fourteenDeficitDays(),
                                                smoothedWeightChangeKg: -0.45,
                                                currentCalorieTarget: 2000)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.trackedBurnScaleFactor ?? 0, 0.899, accuracy: 0.001)
        XCTAssertEqual(result?.overestimatePercent ?? 0, 10, accuracy: 0.001)
        XCTAssertEqual(result?.adjustedDailyTarget ?? 0, 1750, accuracy: 0.001)
        XCTAssertEqual(result?.message,
                       "Your tracked burn appears ~10% high; adjusted target: 1750 kcal")
    }

    func testRealityCheckSmallDivergenceReturnsNil() {
        let result = DeficitEngine.realityCheck(days: fourteenDeficitDays(),
                                                smoothedWeightChangeKg: -0.8,
                                                currentCalorieTarget: 2000)
        XCTAssertNil(result)
    }

    func testRealityCheckWeightGainDuringDeficitFiresHarder() {
        let result = DeficitEngine.realityCheck(days: fourteenDeficitDays(),
                                                smoothedWeightChangeKg: 0.2,
                                                currentCalorieTarget: 2000)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.trackedBurnScaleFactor ?? 0, 0.756, accuracy: 0.001)
        XCTAssertEqual(result?.overestimatePercent ?? 0, 24, accuracy: 0.001)
        XCTAssertEqual(result?.adjustedDailyTarget ?? 0, 1390, accuracy: 0.001)
        XCTAssertEqual(result?.message,
                       "Your tracked burn appears ~24% high; adjusted target: 1390 kcal")
    }

    func testRealityCheckNonDeficitReturnsNil() {
        // 14 surplus days: net = −200/day → predictedDeficit = −2800 <= 0
        // → nil no matter what the scale did.
        let days = makeDays(Array(repeating: (burned: 2000.0, eaten: 2200.0), count: 14))
        let result = DeficitEngine.realityCheck(days: days, smoothedWeightChangeKg: -1.0,
                                                currentCalorieTarget: 2000)
        XCTAssertNil(result)
    }

    func testRealityCheckAdjustedTargetFloorsAt1200() {
        let result = DeficitEngine.realityCheck(days: fourteenDeficitDays(),
                                                smoothedWeightChangeKg: 0,
                                                currentCalorieTarget: 1300)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.trackedBurnScaleFactor ?? 0, 0.8, accuracy: 0.001)
        XCTAssertEqual(result?.overestimatePercent ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(result?.adjustedDailyTarget ?? 0, 1200, accuracy: 0.001)
        XCTAssertEqual(result?.message,
                       "Your tracked burn appears ~20% high; adjusted target: 1200 kcal")
    }

    func testRealityCheckScaleFactorClampsAtOneHalf() {
        let days = makeDays(Array(repeating: (burned: 6000.0, eaten: 1000.0), count: 14))
        let result = DeficitEngine.realityCheck(days: days, smoothedWeightChangeKg: 2.0,
                                                currentCalorieTarget: 2500)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.trackedBurnScaleFactor ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(result?.overestimatePercent ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(result?.adjustedDailyTarget ?? 0, 1200, accuracy: 0.001)
    }

    // MARK: - Deficit zones

    func testDeficitColorLoseBoundaries() {
        // Lose: net > 100 deficit; net < −100 surplus; ±100 band is maintenance.
        XCTAssertEqual(DeficitEngine.deficitColor(net: 101, goal: .lose), .deficit)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 500, goal: .lose), .deficit)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 100, goal: .lose), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 0, goal: .lose), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -100, goal: .lose), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -101, goal: .lose), .surplus)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -500, goal: .lose), .surplus)
    }

    func testDeficitColorRecompMatchesLose() {
        XCTAssertEqual(DeficitEngine.deficitColor(net: 101, goal: .recomp), .deficit)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 100, goal: .recomp), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -101, goal: .recomp), .surplus)
    }

    func testDeficitColorMaintainBoundaries() {
        // Maintain: wider ±150 band.
        XCTAssertEqual(DeficitEngine.deficitColor(net: 150, goal: .maintain), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 151, goal: .maintain), .deficit)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -150, goal: .maintain), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -151, goal: .maintain), .surplus)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 0, goal: .maintain), .maintenance)
        // A net of 120 is a deficit for lose but maintenance for maintain.
        XCTAssertEqual(DeficitEngine.deficitColor(net: 120, goal: .maintain), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 120, goal: .lose), .deficit)
    }

    func testDeficitColorGainUsesBalanceSemantics() {
        // Zone names describe the balance, not goal progress: for a
        // gain goal a surplus is desired, but it is still named .surplus.
        XCTAssertEqual(DeficitEngine.deficitColor(net: -200, goal: .gain), .surplus)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 200, goal: .gain), .deficit)
        XCTAssertEqual(DeficitEngine.deficitColor(net: -100, goal: .gain), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 100, goal: .gain), .maintenance)
        XCTAssertEqual(DeficitEngine.deficitColor(net: 0, goal: .gain), .maintenance)
    }
}
