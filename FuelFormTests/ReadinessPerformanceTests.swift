import XCTest
@testable import FuelForm

/// Readiness gauntlet, performance (unit level): the heaviest
/// pure computation in the app — summarizing a full year of energy
/// days for the deficit hero and insights — must stay far inside
/// the frame budget territory. The on-device budget is "no
/// main-thread hang over 250 ms"; a year-long summarize is pure
/// arithmetic, so in CI we assert the much stronger bound that 50
/// full-year summaries together finish in under 2 seconds
/// (under 40 ms each on a shared CI runner, typically far less).
/// True on-device launch time and frame rate are measured by the
/// salvaged PerformanceUITests and, for real numbers, need a
/// physical device (see the launch report's could-not-test list).
final class ReadinessPerformanceTests: XCTestCase {

    private func yearOfDays() -> [DayEnergy] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        return (0..<365).map { offset in
            DayEnergy(date: calendar.date(byAdding: .day, value: offset, to: start)!,
                      burned: 2400 + Double(offset % 7) * 50,
                      eaten: 1900 + Double(offset % 5) * 40)
        }
    }

    /// Correctness first: the summary over a synthetic year must
    /// match hand-computed sums exactly, including across the
    /// leap-day-free 2026 calendar.
    func testSummarizeYearMatchesHandComputedTotals() {
        let days = yearOfDays()
        let summary = DeficitEngine.summarize(days: days)
        XCTAssertEqual(summary.days, 365)
        XCTAssertEqual(summary.totalBurned, days.reduce(0) { $0 + $1.burned }, accuracy: 0.001)
        XCTAssertEqual(summary.totalEaten, days.reduce(0) { $0 + $1.eaten }, accuracy: 0.001)
        XCTAssertEqual(summary.netKcal, summary.totalBurned - summary.totalEaten, accuracy: 0.001)
        XCTAssertEqual(summary.averageDailyNet, summary.netKcal / 365, accuracy: 0.001)
    }

    /// Speed: 50 year-long summaries under 2 seconds total.
    func testSummarizeYearIsFast() {
        let days = yearOfDays()
        let start = Date()
        var checksum = 0.0
        for _ in 0..<50 {
            checksum += DeficitEngine.summarize(days: days).netKcal
        }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertTrue(checksum.isFinite)
        XCTAssertLessThan(elapsed, 2.0,
                          "50 year-long summaries took \(elapsed)s; the deficit math must never threaten the 250 ms hang budget")
    }
}
