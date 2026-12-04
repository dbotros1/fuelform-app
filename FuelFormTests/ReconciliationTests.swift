import XCTest
@testable import FuelForm

/// Tests for the burn reconciliation engine. The prime directive under
/// test: calories from WHOOP, Apple Watch / HealthKit and manual logs
/// must never be counted twice for the same day.
final class ReconciliationTests: XCTestCase {

    // MARK: - Hand-verified 10-day scenario table
    //
    // Every expected total below was computed by hand from the rules;
    // the arithmetic is shown next to each row. The table test asserts
    // total, active, resting, source label, and that the breakdown
    // lines sum to the total.

    private struct Scenario {
        let name: String
        let inputs: BurnInputs
        let mode: BurnSourceMode
        let fraction: Double
        let expectedTotal: Double
        let expectedActive: Double
        let expectedResting: Double
        let expectedLabel: String
    }

    private var scenarios: [Scenario] {
        [
            // Day 1 — Watch only.
            // netActive = 600 − 0 = 600; netResting = 1600 − 0 = 1600.
            // total = 600 + 1600 + 0 (manual) = 2200.
            Scenario(name: "watch only",
                     inputs: BurnInputs(watchActiveKcal: 600, watchRestingKcal: 1600,
                                        estimatedRestingKcal: 1600),
                     mode: .watch, fraction: 1,
                     expectedTotal: 2200, expectedActive: 600, expectedResting: 1600,
                     expectedLabel: "Apple Watch"),

            // Day 2 — WHOOP only, full coverage.
            // coverage 1.0 is not < 0.5, so no manual is added (manual = 0 anyway).
            // total = 2500. resting = min(1600, 2500) = 1600; active = 2500 − 1600 = 900.
            Scenario(name: "whoop only full coverage",
                     inputs: BurnInputs(whoopTotalKcal: 2500, whoopCoverageFraction: 1.0,
                                        estimatedRestingKcal: 1600),
                     mode: .whoop, fraction: 1,
                     expectedTotal: 2500, expectedActive: 900, expectedResting: 1600,
                     expectedLabel: "WHOOP"),

            // Day 3 — Both worn, Smart Blend full coverage (0.95 >= 0.9).
            // WHOOP wins outright; the Watch day (700 + 1650) is ignored.
            // total = 2600. resting = min(1650, 2600) = 1650; active = 950.
            Scenario(name: "smart blend full coverage",
                     inputs: BurnInputs(whoopTotalKcal: 2600, whoopCoverageFraction: 0.95,
                                        watchActiveKcal: 700, watchRestingKcal: 1650,
                                        estimatedRestingKcal: 1650),
                     mode: .smartBlend, fraction: 1,
                     expectedTotal: 2600, expectedActive: 950, expectedResting: 1650,
                     expectedLabel: "Smart Blend · WHOOP"),

            // Day 4 — Watch mode with WHOOP-sourced HealthKit samples.
            // The 300 active + 200 resting that WHOOP wrote into
            // HealthKit must vanish, and the WHOOP total (2400) is not
            // used in Watch mode at all.
            // netActive = 900 − 300 = 600; netResting = 1800 − 200 = 1600.
            // total = 600 + 1600 = 2200 (NOT 2700, NOT 5100).
            Scenario(name: "whoop-sourced HealthKit samples vanish",
                     inputs: BurnInputs(whoopTotalKcal: 2400, whoopCoverageFraction: 1.0,
                                        watchActiveKcal: 900, watchRestingKcal: 1800,
                                        healthWhoopActiveKcal: 300, healthWhoopRestingKcal: 200),
                     mode: .watch, fraction: 1,
                     expectedTotal: 2200, expectedActive: 600, expectedResting: 1600,
                     expectedLabel: "Apple Watch"),

            // Day 5 — WHOOP half-day, Smart Blend gap fill (coverage 0.5).
            // netActive = 650 − 50 = 600; netResting = 1700 − 100 = 1600.
            // gap = 1 − 0.5 = 0.5.
            // total = 1300 + (600 + 1600) × 0.5 + 100 × 0.5
            //       = 1300 + 1100 + 50 = 2450.
            // resting = min(2450, 1650 × 0.5 + 1600 × 0.5) = min(2450, 1625) = 1625.
            // active = 2450 − 1625 = 825.
            Scenario(name: "smart blend half-day gap fill",
                     inputs: BurnInputs(whoopTotalKcal: 1300, whoopCoverageFraction: 0.5,
                                        watchActiveKcal: 650, watchRestingKcal: 1700,
                                        healthWhoopActiveKcal: 50, healthWhoopRestingKcal: 100,
                                        manualUnmatchedKcal: 100, estimatedRestingKcal: 1650),
                     mode: .smartBlend, fraction: 1,
                     expectedTotal: 2450, expectedActive: 825, expectedResting: 1625,
                     expectedLabel: "Smart Blend · WHOOP + Watch"),

            // Day 6 — WHOOP mode with nil WHOOP total: Watch fallback.
            // total = 500 + 1550 + 50 (manual) = 2100.
            // active = 500 + 50 = 550; resting = 1550.
            Scenario(name: "whoop mode fallback",
                     inputs: BurnInputs(whoopTotalKcal: nil, whoopCoverageFraction: 0,
                                        watchActiveKcal: 500, watchRestingKcal: 1550,
                                        manualUnmatchedKcal: 50, estimatedRestingKcal: 1550),
                     mode: .whoop, fraction: 1,
                     expectedTotal: 2100, expectedActive: 550, expectedResting: 1550,
                     expectedLabel: "Apple Watch (WHOOP unavailable)"),

            // Day 7 — Conservative 0.75 on Watch mode.
            // Pre-adjustment: active 800, resting 1600, total 2400.
            // Adjusted active = 800 × 0.75 = 600; delta = −200.
            // total = 1600 + 600 = 2200. Resting is untouched.
            Scenario(name: "conservative 0.75 watch",
                     inputs: BurnInputs(watchActiveKcal: 800, watchRestingKcal: 1600),
                     mode: .watch, fraction: 0.75,
                     expectedTotal: 2200, expectedActive: 600, expectedResting: 1600,
                     expectedLabel: "Apple Watch"),

            // Day 8 — Conservative 0.8 on WHOOP mode.
            // Pre-adjustment: resting = min(1600, 2800) = 1600; active = 1200.
            // Adjusted active = 1200 × 0.8 = 960; delta = −240.
            // total = 1600 + 960 = 2560.
            Scenario(name: "conservative 0.8 whoop",
                     inputs: BurnInputs(whoopTotalKcal: 2800, whoopCoverageFraction: 1.0,
                                        estimatedRestingKcal: 1600),
                     mode: .whoop, fraction: 0.8,
                     expectedTotal: 2560, expectedActive: 960, expectedResting: 1600,
                     expectedLabel: "WHOOP"),

            // Day 9 — Manual unmatched added in Watch mode.
            // total = 400 + 1500 + 350 = 2250. active = 400 + 350 = 750.
            Scenario(name: "manual unmatched in watch mode",
                     inputs: BurnInputs(watchActiveKcal: 400, watchRestingKcal: 1500,
                                        manualUnmatchedKcal: 350),
                     mode: .watch, fraction: 1,
                     expectedTotal: 2250, expectedActive: 750, expectedResting: 1500,
                     expectedLabel: "Apple Watch"),

            // Day 10 — All zeros. Total 0, no NaN, label still correct.
            Scenario(name: "all zeros",
                     inputs: BurnInputs(),
                     mode: .smartBlend, fraction: 1,
                     expectedTotal: 0, expectedActive: 0, expectedResting: 0,
                     expectedLabel: "Smart Blend · Apple Watch"),
        ]
    }

    func testHandVerifiedScenarioTable() {
        XCTAssertEqual(scenarios.count, 10)
        for scenario in scenarios {
            let result = Reconciliation.dailyBurn(scenario.inputs, mode: scenario.mode,
                                                  conservativeFraction: scenario.fraction)
            XCTAssertEqual(result.totalKcal, scenario.expectedTotal, accuracy: 0.001,
                           "\(scenario.name): total")
            XCTAssertEqual(result.activeKcal, scenario.expectedActive, accuracy: 0.001,
                           "\(scenario.name): active")
            XCTAssertEqual(result.restingKcal, scenario.expectedResting, accuracy: 0.001,
                           "\(scenario.name): resting")
            XCTAssertEqual(result.sourceLabel, scenario.expectedLabel,
                           "\(scenario.name): label")
            XCTAssertEqual(result.activeKcal + result.restingKcal, result.totalKcal,
                           accuracy: 0.001, "\(scenario.name): active + resting = total")
            assertBreakdownSumsToTotal(result, context: scenario.name)
        }
    }

    // MARK: - Breakdown invariant

    private func assertBreakdownSumsToTotal(_ result: BurnResult, context: String) {
        let sum = result.breakdown.reduce(0) { $0 + $1.kcal }
        XCTAssertEqual(sum, result.totalKcal, accuracy: 0.6,
                       "\(context): breakdown lines must sum to total")
    }

    func testBreakdownSumsToTotalAcrossModesAndFractions() {
        // A spread of inputs × every mode × fractions, including the
        // conservative path in each mode.
        let inputs = BurnInputs(whoopTotalKcal: 2100, whoopCoverageFraction: 0.6,
                                watchActiveKcal: 700, watchRestingKcal: 1700,
                                healthWhoopActiveKcal: 200, healthWhoopRestingKcal: 300,
                                manualUnmatchedKcal: 120, estimatedRestingKcal: 1580)
        for mode in BurnSourceMode.allCases {
            for fraction in [1.0, 0.9, 0.75, 0.5] {
                let result = Reconciliation.dailyBurn(inputs, mode: mode,
                                                      conservativeFraction: fraction)
                assertBreakdownSumsToTotal(result, context: "\(mode.rawValue) @ \(fraction)")
                XCTAssertGreaterThanOrEqual(result.totalKcal, 0)
                XCTAssertTrue(result.totalKcal.isFinite)
            }
        }
    }

    // MARK: - Netting rule

    func testWhoopSourcedHealthKitSamplesAreExcluded() {
        // If the WHOOP portions were not subtracted, the total would be
        // 900 + 1800 = 2700 instead of 2200.
        let inputs = BurnInputs(watchActiveKcal: 900, watchRestingKcal: 1800,
                                healthWhoopActiveKcal: 300, healthWhoopRestingKcal: 200)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2200, accuracy: 0.001)
        XCTAssertEqual(result.activeKcal, 600, accuracy: 0.001)
        XCTAssertEqual(result.restingKcal, 1600, accuracy: 0.001)
    }

    func testNetWatchValuesClampAtZero() {
        // WHOOP portion larger than the HealthKit total (stale or
        // mismatched data) must not produce negative burn.
        let inputs = BurnInputs(watchActiveKcal: 100, watchRestingKcal: 500,
                                healthWhoopActiveKcal: 250, healthWhoopRestingKcal: 900)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 0, accuracy: 0.001)
        XCTAssertEqual(result.activeKcal, 0, accuracy: 0.001)
        XCTAssertEqual(result.restingKcal, 0, accuracy: 0.001)
    }

    // MARK: - WHOOP mode manual rule

    func testWhoopModeAddsManualOnlyBelowHalfCoverage() {
        // Coverage 0.4 (< 0.5): WHOOP missed most of the day, so the
        // manual workout is probably not in its total.
        // total = 1200 + 200 = 1400; resting = min(1000, 1400) = 1000; active = 400.
        let lowCoverage = BurnInputs(whoopTotalKcal: 1200, whoopCoverageFraction: 0.4,
                                     manualUnmatchedKcal: 200, estimatedRestingKcal: 1000)
        let added = Reconciliation.dailyBurn(lowCoverage, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(added.totalKcal, 1400, accuracy: 0.001)
        XCTAssertEqual(added.activeKcal, 400, accuracy: 0.001)
        XCTAssertEqual(added.restingKcal, 1000, accuracy: 0.001)

        // Coverage exactly 0.5: NOT < 0.5, so manual is excluded.
        // total = 1200; resting = 1000; active = 200.
        let halfCoverage = BurnInputs(whoopTotalKcal: 1200, whoopCoverageFraction: 0.5,
                                      manualUnmatchedKcal: 200, estimatedRestingKcal: 1000)
        let atHalf = Reconciliation.dailyBurn(halfCoverage, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(atHalf.totalKcal, 1200, accuracy: 0.001)
        XCTAssertEqual(atHalf.activeKcal, 200, accuracy: 0.001)

        // Coverage 0.6: also excluded.
        let highCoverage = BurnInputs(whoopTotalKcal: 1200, whoopCoverageFraction: 0.6,
                                      manualUnmatchedKcal: 200, estimatedRestingKcal: 1000)
        let excluded = Reconciliation.dailyBurn(highCoverage, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(excluded.totalKcal, 1200, accuracy: 0.001)
    }

    func testWhoopModeRestingSplitCapsAtTotal() {
        // BMR estimate above the WHOOP total: resting caps at the
        // total and active bottoms out at 0 rather than going negative.
        let inputs = BurnInputs(whoopTotalKcal: 900, whoopCoverageFraction: 1.0,
                                estimatedRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 900, accuracy: 0.001)
        XCTAssertEqual(result.restingKcal, 900, accuracy: 0.001)
        XCTAssertEqual(result.activeKcal, 0, accuracy: 0.001)
    }

    func testWhoopModeFallsBackToWatchWhenWhoopMissing() {
        let inputs = BurnInputs(whoopTotalKcal: nil, watchActiveKcal: 500,
                                watchRestingKcal: 1550, manualUnmatchedKcal: 50)
        let result = Reconciliation.dailyBurn(inputs, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2100, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Apple Watch (WHOOP unavailable)")
    }

    // MARK: - Smart Blend rules

    func testSmartBlendFullCoverageIgnoresWatchEntirely() {
        // Coverage exactly 0.9 counts as full. Watch shows a much
        // bigger day; none of it may leak in.
        let inputs = BurnInputs(whoopTotalKcal: 2000, whoopCoverageFraction: 0.9,
                                watchActiveKcal: 1500, watchRestingKcal: 2000,
                                estimatedRestingKcal: 1500)
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2000, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Smart Blend · WHOOP")
    }

    func testSmartBlendJustBelowFullCoverageBlends() {
        // Coverage 0.8: total = 1600 + (500 + 1500) × 0.2 + 0 × 0.2 = 2000.
        let inputs = BurnInputs(whoopTotalKcal: 1600, whoopCoverageFraction: 0.8,
                                watchActiveKcal: 500, watchRestingKcal: 1500,
                                estimatedRestingKcal: 1500)
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2000, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Smart Blend · WHOOP + Watch")
        assertBreakdownSumsToTotal(result, context: "blend 0.8")
    }

    func testSmartBlendWithoutWhoopUsesWatchMath() {
        let inputs = BurnInputs(whoopTotalKcal: nil, watchActiveKcal: 450,
                                watchRestingKcal: 1450, manualUnmatchedKcal: 100)
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2000, accuracy: 0.001)
        XCTAssertEqual(result.activeKcal, 550, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Smart Blend · Apple Watch")
    }

    func testSmartBlendZeroCoverageDisregardsWhoopTotal() {
        // A WHOOP total reported with zero coverage is stale data;
        // adding it to a full Watch day would double-count the day.
        let inputs = BurnInputs(whoopTotalKcal: 2400, whoopCoverageFraction: 0,
                                watchActiveKcal: 500, watchRestingKcal: 1500)
        let result = Reconciliation.dailyBurn(inputs, mode: .smartBlend, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2000, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Smart Blend · Apple Watch")
    }

    func testWhoopModeZeroCoverageTotalIsStaleAndFallsBackToWatch() {
        // D4 (Dec 3, 2026): the stale-cycle case in WHOOP-primary
        // mode. The same zero-coverage total Smart Blend disregards
        // was previously trusted here (audit A32); it is now treated
        // as missing data and the Watch fills the whole day.
        // total = 500 + 1500 = 2000, NOT the stale 2400.
        let inputs = BurnInputs(whoopTotalKcal: 2400, whoopCoverageFraction: 0,
                                watchActiveKcal: 500, watchRestingKcal: 1500)
        let result = Reconciliation.dailyBurn(inputs, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2000, accuracy: 0.001)
        XCTAssertEqual(result.activeKcal, 500, accuracy: 0.001)
        XCTAssertEqual(result.restingKcal, 1500, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "Apple Watch (WHOOP unavailable)")
    }

    func testWhoopModePositiveCoverageStillUsesWhoopTotal() {
        // The D4 stale rule must not swallow real data: any positive
        // coverage keeps the WHOOP total in WHOOP-primary mode.
        let inputs = BurnInputs(whoopTotalKcal: 2400, whoopCoverageFraction: 0.25,
                                watchActiveKcal: 500, watchRestingKcal: 1500,
                                estimatedRestingKcal: 1500)
        let result = Reconciliation.dailyBurn(inputs, mode: .whoop, conservativeFraction: 1)
        XCTAssertEqual(result.totalKcal, 2400, accuracy: 0.001)
        XCTAssertEqual(result.sourceLabel, "WHOOP")
    }

    // MARK: - Conservative adjustment

    func testConservativeAdjustmentHitsActiveOnlyAndAppearsInBreakdown() {
        let inputs = BurnInputs(watchActiveKcal: 800, watchRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: 0.75)
        XCTAssertEqual(result.restingKcal, 1600, accuracy: 0.001) // untouched
        XCTAssertEqual(result.activeKcal, 600, accuracy: 0.001)   // 800 × 0.75
        XCTAssertEqual(result.totalKcal, 2200, accuracy: 0.001)
        let adjustment = result.breakdown.first { $0.label == "Conservative adjustment" }
        XCTAssertNotNil(adjustment)
        XCTAssertEqual(adjustment?.kcal ?? 0, -200, accuracy: 0.001)
        assertBreakdownSumsToTotal(result, context: "conservative watch")
    }

    func testConservativeFractionOneAddsNoAdjustmentLine() {
        let inputs = BurnInputs(watchActiveKcal: 800, watchRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: 1)
        XCTAssertFalse(result.breakdown.contains { $0.label == "Conservative adjustment" })
        XCTAssertEqual(result.totalKcal, 2400, accuracy: 0.001)
    }

    func testConservativeFractionAboveOneIsClampedOff() {
        let inputs = BurnInputs(watchActiveKcal: 800, watchRestingKcal: 1600)
        let result = Reconciliation.dailyBurn(inputs, mode: .watch, conservativeFraction: 1.5)
        XCTAssertEqual(result.totalKcal, 2400, accuracy: 0.001)
        XCTAssertFalse(result.breakdown.contains { $0.label == "Conservative adjustment" })
    }

    // MARK: - Zero / degenerate inputs

    func testAllZeroInputsInEveryMode() {
        for mode in BurnSourceMode.allCases {
            let result = Reconciliation.dailyBurn(BurnInputs(), mode: mode,
                                                  conservativeFraction: 1)
            XCTAssertEqual(result.totalKcal, 0, accuracy: 0.001, "\(mode.rawValue)")
            XCTAssertEqual(result.activeKcal, 0, accuracy: 0.001, "\(mode.rawValue)")
            XCTAssertEqual(result.restingKcal, 0, accuracy: 0.001, "\(mode.rawValue)")
            XCTAssertTrue(result.totalKcal.isFinite, "\(mode.rawValue)")
            assertBreakdownSumsToTotal(result, context: "zeros \(mode.rawValue)")
        }
        // Labels stay correct even with no data at all.
        XCTAssertEqual(Reconciliation.dailyBurn(BurnInputs(), mode: .watch,
                                                conservativeFraction: 1).sourceLabel,
                       "Apple Watch")
        XCTAssertEqual(Reconciliation.dailyBurn(BurnInputs(), mode: .whoop,
                                                conservativeFraction: 1).sourceLabel,
                       "Apple Watch (WHOOP unavailable)")
        XCTAssertEqual(Reconciliation.dailyBurn(BurnInputs(), mode: .smartBlend,
                                                conservativeFraction: 1).sourceLabel,
                       "Smart Blend · Apple Watch")
    }

    // MARK: - Unit conversion & mode metadata

    func testKilojoulesToKcal() {
        // 10000 / 4.184 = 2390.0573… ≈ 2390.06.
        XCTAssertEqual(Reconciliation.kilojoulesToKcal(10000), 2390.06, accuracy: 0.01)
        XCTAssertEqual(Reconciliation.kilojoulesToKcal(0), 0, accuracy: 0.0001)
        // 4184 kJ is exactly 1000 kcal by definition of the constant.
        XCTAssertEqual(Reconciliation.kilojoulesToKcal(4184), 1000, accuracy: 0.001)
    }

    func testBurnSourceModeDisplayNames() {
        XCTAssertEqual(BurnSourceMode.whoop.displayName, "WHOOP")
        XCTAssertEqual(BurnSourceMode.watch.displayName, "Apple Watch")
        XCTAssertEqual(BurnSourceMode.smartBlend.displayName, "Smart Blend")
        XCTAssertEqual(BurnSourceMode.allCases.count, 3)
    }
}
