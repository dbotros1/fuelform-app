import XCTest
@testable import FuelForm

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
