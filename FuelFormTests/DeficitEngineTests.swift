import XCTest
@testable import FuelForm

/// Tests for the deficit engine: summaries, end-of-day projection, the
/// tracker-vs-scale reality check, and balance-zone classification.
/// All expected values are hand-computed; the arithmetic is shown in
/// comments next to each case.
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
        // Hand-computed table (burned, eaten, net):
        //   2500, 2000 →  500
        //   2400, 2100 →  300
        //   2600, 2300 →  300
        //   2300, 2000 →  300
        //   2500, 2500 →    0
        //   2700, 2200 →  500
        //   2400, 1900 →  500
        // totalBurned = 17400; totalEaten = 15000; net = 2400.
        // averageDailyNet = 2400 / 7 = 342.857…
        // estimatedFatLossLb = 2400 / 3500 = 0.6857…
        // estimatedWeightChangeKg = −2400 / 7700 = −0.3117… (negative = loss)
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
        // Build 31 formula: burn so far plus a typical remainder.
        // 1200 kcal so far at 60% of the typical day elapsed →
        // 1200 + 2600 × 0.4 = 2240.
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0.6,
                                                           typicalDailyBurn: 2600),
                       2240, accuracy: 0.001)
    }

    func testProjectionEarlyMorningStaysSane() {
        // D5 (Dec 3, 2026): the A34 case. Fraction 0.02 clamps to
        // the 0.05 floor. The old extrapolation divided by the
        // fraction and produced 1200 / 0.05 = 24000 — the absurd
        // figure this test used to guard against. The build 31
        // formula never divides: 1200 + 2600 × 0.95 = 3670.
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0.02,
                                                           typicalDailyBurn: 2600),
                       3670, accuracy: 0.001)
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 1200,
                                                           typicalFractionElapsedByNow: 0,
                                                           typicalDailyBurn: 2600),
                       3670, accuracy: 0.001)
    }

    func testProjectionNeverDropsBelowBurnSoFar() {
        // A genuinely huge day in progress: 5000 kcal already
        // burned against a 2500 kcal typical day, half the day
        // gone. The projection is the burn so far plus a typical
        // remainder — 5000 + 2500 × 0.5 = 6250 — so it can never
        // fall below what is already recorded.
        XCTAssertEqual(DeficitEngine.projectedEndOfDayBurn(burnSoFar: 5000,
                                                           typicalFractionElapsedByNow: 0.5,
                                                           typicalDailyBurn: 2500),
                       6250, accuracy: 0.001)
    }

    func testProjectionTracksMeasuredBurn() {
        // The build 30 check 08 defect: the projection sat pinned
        // at its cap (+2334) while the mock WHOOP burn moved the
        // deficit from 887 to 1510. With the same elapsed fraction
        // and the same typical day, the projection must move
        // one-for-one with the measured burn: 3100 − 2477 = 623.
        let low = DeficitEngine.projectedEndOfDayBurn(burnSoFar: 2477,
                                                      typicalFractionElapsedByNow: 0.63,
                                                      typicalDailyBurn: 2616)
        let high = DeficitEngine.projectedEndOfDayBurn(burnSoFar: 3100,
                                                       typicalFractionElapsedByNow: 0.63,
                                                       typicalDailyBurn: 2616)
        XCTAssertEqual(high - low, 623, accuracy: 0.001)
    }

    func testProjectionWithoutTypicalBurnAnchorIsUncapped() {
        // No history to anchor to (typicalDailyBurn <= 0): the raw
        // extrapolation stands. The app never relies on this — it
        // always passes an anchor — but the parameter contract is
        // pinned here.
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
        // Hand math:
        //   predictedDeficit = 7000 (see helper above).
        //   smoothed change −0.45 kg → actualDeficit = 0.45 × 7700 = 3465.
        //   divergence = 7000 − 3465 = 3535, which is > 25% of 7000 (1750) → fires.
        //   scale = (35000 − 3535) / 35000 = 31465 / 35000 = 0.899.
        //   overestimatePercent = (1 − 0.899) × 100 = 10.1 → rounds to 10.
        //   adjusted target = 2000 − 3535 / 14 = 2000 − 252.5 = 1747.5
        //                   → floored at 1200 (no-op) → nearest 10 → 1750.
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
        // Smoothed change −0.8 kg → actualDeficit = 0.8 × 7700 = 6160.
        // divergence = 7000 − 6160 = 840, which is <= 25% of 7000 (1750)
        // → trackers and scale agree well enough → nil.
        let result = DeficitEngine.realityCheck(days: fourteenDeficitDays(),
                                                smoothedWeightChangeKg: -0.8,
                                                currentCalorieTarget: 2000)
        XCTAssertNil(result)
    }

    func testRealityCheckWeightGainDuringDeficitFiresHarder() {
        // Scale went UP 0.2 kg during a tracked deficit:
        // actualDeficit = −0.2 × 7700 = −1540; divergence = 7000 + 1540 = 8540.
        // scale = (35000 − 8540) / 35000 = 26460 / 35000 = 0.756.
        // percent = (1 − 0.756) × 100 = 24.4 → 24.
        // target = 2000 − 8540 / 14 = 2000 − 610 = 1390 (already a multiple of 10).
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
        // No weight change at all during a tracked 7000 kcal deficit:
        //   actualDeficit = 0; divergence = 7000.
        //   scale = (35000 − 7000) / 35000 = 0.8 → percent = 20.
        //   raw target = 1300 − 7000 / 14 = 1300 − 500 = 800
        //              → floored at 1200 → nearest 10 → 1200.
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
        // Extreme divergence: tiny intake logging against huge tracked
        // burn and a big weight GAIN.
        //   14 days × (burned 6000, eaten 1000) → predicted = 70000,
        //   totalBurn = 84000. Smoothed change +2 kg →
        //   actualDeficit = −15400; divergence = 85400.
        //   raw scale = (84000 − 85400) / 84000 < 0 → clamps to 0.5.
        //   percent = 50. target = 2500 − 85400 / 14 = 2500 − 6100 < 0 → 1200.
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

    // MARK: - Monthly averages

    func testMonthlyAveragesPerLoggedDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? TimeZone.current
        func d(_ m: Int, _ day: Int) -> Date {
            cal.date(from: DateComponents(year: 2026, month: m, day: day)) ?? Date()
        }
        // January: day 1 has two entries (1,000 + 800 kcal; 100 + 50 g
        // protein), day 2 one entry (2,200 kcal; 150 g). Per day:
        // 1,800 and 2,200, so the average is 2,000 kcal and 150 g.
        let food = [
            (day: d(1, 1), calories: 1000.0, protein: 100.0, carbs: 100.0, fat: 30.0),
            (day: d(1, 1), calories: 800.0, protein: 50.0, carbs: 60.0, fat: 20.0),
            (day: d(1, 2), calories: 2200.0, protein: 150.0, carbs: 220.0, fat: 70.0),
            (day: d(2, 3), calories: 1500.0, protein: 120.0, carbs: 150.0, fat: 50.0)
        ]
        // Net: Jan 2,500 − 1,800 = 700 and 2,500 − 2,200 = 300, average 500.
        let energy = [
            DayEnergy(date: d(1, 1), burned: 2500, eaten: 1800),
            DayEnergy(date: d(1, 2), burned: 2500, eaten: 2200),
            DayEnergy(date: d(2, 3), burned: 1300, eaten: 1500)
        ]
        let months = DeficitEngine.monthlyAverages(energy: energy, food: food, calendar: cal)
        XCTAssertEqual(months.count, 2)
        XCTAssertEqual(months[0].monthStart, d(2, 1), "Newest month first")
        XCTAssertEqual(months[0].averageDailyNet ?? 0, -200, accuracy: 0.001)
        let jan = months[1]
        XCTAssertEqual(jan.foodDays, 2)
        XCTAssertEqual(jan.averageCalories, 2000, accuracy: 0.001)
        XCTAssertEqual(jan.averageProtein, 150, accuracy: 0.001)
        XCTAssertEqual(jan.averageCarbs, 190, accuracy: 0.001)
        XCTAssertEqual(jan.averageFat, 60, accuracy: 0.001)
        XCTAssertEqual(jan.averageDailyNet ?? 0, 500, accuracy: 0.001)
    }
}
