import XCTest
@testable import FuelForm

final class WorkoutDedupeTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func fingerprint(startOffset: Double = 0, duration: Double = 1800,
                             kind: String = "strength", source: String = "watch") -> WorkoutFingerprint {
        return WorkoutFingerprint(
            start: base.addingTimeInterval(startOffset),
            durationSec: duration,
            kind: kind,
            source: source
        )
    }

    func testIdenticalWorkoutsAreDuplicates() {
        XCTAssertTrue(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(source: "health")))
    }

    func testStartWithin60SecondsIsDuplicate() {
        // D3 (Dec 3, 2026): the merge window is 60 s. True duplicates —
        // the same workout arriving from two sources — land inside it,
        // including the ~45 s clock drift of a Health re-measurement.
        XCTAssertTrue(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(startOffset: 59)))
        XCTAssertTrue(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(startOffset: 60)))
        XCTAssertTrue(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(startOffset: -45)))
    }

    func testStartBeyond60SecondsIsNotDuplicate() {
        XCTAssertFalse(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(startOffset: 61)))
        XCTAssertFalse(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(startOffset: 120)))
        XCTAssertFalse(WorkoutDedupe.isDuplicate(fingerprint(), fingerprint(startOffset: 3600)))
    }

    func testIdenticalEntriesThirtySecondsApartMerge() {
        // The same session delivered twice (e.g. WHOOP + Health),
        // identical kind and duration, starts 30 s apart: one workout.
        let a = fingerprint(duration: 2400, source: "whoop")
        let b = fingerprint(startOffset: 30, duration: 2400, source: "health")
        XCTAssertTrue(WorkoutDedupe.isDuplicate(a, b))
    }

    func testBackToBackIntervalsNinetySecondsApartDoNotMerge() {
        // A31/D3: two genuinely distinct interval efforts of the same
        // kind, logged on purpose 90 s apart with durations inside the
        // 25% band (300 s vs 320 s). The old 180 s window merged them
        // and discarded one workout's calories; the 60 s window must
        // keep both.
        let first = fingerprint(duration: 300)
        let second = fingerprint(startOffset: 90, duration: 320)
        XCTAssertFalse(WorkoutDedupe.isDuplicate(first, second))
    }

    func testDifferentKindIsNotDuplicate() {
        XCTAssertFalse(WorkoutDedupe.isDuplicate(
            fingerprint(kind: "strength"),
            fingerprint(kind: "running")
        ))
    }

    func testDurationWithin25PercentIsDuplicate() {
        // |1800 - 1500| / 1800 = 16.7% -> duplicate
        XCTAssertTrue(WorkoutDedupe.isDuplicate(
            fingerprint(duration: 1800),
            fingerprint(duration: 1500)
        ))
        // |100 - 120| / 120 = 16.7% -> duplicate
        XCTAssertTrue(WorkoutDedupe.isDuplicate(
            fingerprint(duration: 100),
            fingerprint(duration: 120)
        ))
    }

    func testDurationBeyond25PercentIsNotDuplicate() {
        // |100 - 140| / 140 = 28.6% -> not a duplicate
        XCTAssertFalse(WorkoutDedupe.isDuplicate(
            fingerprint(duration: 100),
            fingerprint(duration: 140)
        ))
        // |1800 - 1200| / 1800 = 33.3% -> not a duplicate
        XCTAssertFalse(WorkoutDedupe.isDuplicate(
            fingerprint(duration: 1800),
            fingerprint(duration: 1200)
        ))
    }

    func testBothShortDurationsAreDuplicates() {
        // Both under 60 s: the 25% rule is skipped, so 30 s vs 55 s matches.
        XCTAssertTrue(WorkoutDedupe.isDuplicate(
            fingerprint(duration: 30),
            fingerprint(duration: 55)
        ))
    }

    func testOneShortOneLongDurationIsNotDuplicate() {
        // |30 - 300| / 300 = 90% -> not a duplicate
        XCTAssertFalse(WorkoutDedupe.isDuplicate(
            fingerprint(duration: 30),
            fingerprint(duration: 300)
        ))
    }

    func testPreferredSourceOrdering() {
        XCTAssertEqual(WorkoutDedupe.preferredSource("watch", "health"), "watch")
        XCTAssertEqual(WorkoutDedupe.preferredSource("health", "watch"), "watch")
        XCTAssertEqual(WorkoutDedupe.preferredSource("health", "manual"), "health")
        XCTAssertEqual(WorkoutDedupe.preferredSource("manual", "health"), "health")
        XCTAssertEqual(WorkoutDedupe.preferredSource("manual", "watch"), "watch")
        XCTAssertEqual(WorkoutDedupe.preferredSource("manual", "manual"), "manual")
    }
}

final class DateHelpersTests: XCTestCase {

    /// America/New_York calendar so DST behavior is deterministic.
    private var nyCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func nyDate(_ year: Int, _ month: Int, _ day: Int,
                        _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return nyCalendar.date(from: components)!
    }

    func testStartOfDay() {
        let afternoon = nyDate(2026, 6, 15, 15, 30)
        let start = DateHelpers.startOfDay(afternoon, calendar: nyCalendar)
        let components = nyCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 6)
        XCTAssertEqual(components.day, 15)
        XCTAssertEqual(components.hour, 0)
        XCTAssertEqual(components.minute, 0)
    }

    func testAddDaysBasic() {
        let june15 = nyDate(2026, 6, 15, 9, 0)
        let next = DateHelpers.addDays(1, to: june15, calendar: nyCalendar)
        XCTAssertEqual(nyCalendar.component(.day, from: next), 16)
        XCTAssertEqual(nyCalendar.component(.hour, from: next), 9)
        let previous = DateHelpers.addDays(-1, to: june15, calendar: nyCalendar)
        XCTAssertEqual(nyCalendar.component(.day, from: previous), 14)
    }

    func testAddDaysAcrossSpringForwardKeepsWallClock() {
        // DST springs forward on 2026-03-08 in America/New_York: that day is
        // 23 hours long, but noon + 1 calendar day must still be noon.
        let march7Noon = nyDate(2026, 3, 7, 12, 0)
        let march8Noon = DateHelpers.addDays(1, to: march7Noon, calendar: nyCalendar)
        let components = nyCalendar.dateComponents([.month, .day, .hour], from: march8Noon)
        XCTAssertEqual(components.month, 3)
        XCTAssertEqual(components.day, 8)
        XCTAssertEqual(components.hour, 12)
        // The absolute gap is 23 hours, proving no 86400-second math was used.
        XCTAssertEqual(march8Noon.timeIntervalSince(march7Noon), 23 * 3600, accuracy: 0.001)
    }

    func testAddDaysAcrossFallBackKeepsWallClock() {
        // DST ends on 2026-11-01 in America/New_York: that day is 25 hours.
        let oct31Noon = nyDate(2026, 10, 31, 12, 0)
        let nov1Noon = DateHelpers.addDays(1, to: oct31Noon, calendar: nyCalendar)
        XCTAssertEqual(nyCalendar.component(.day, from: nov1Noon), 1)
        XCTAssertEqual(nyCalendar.component(.hour, from: nov1Noon), 12)
        XCTAssertEqual(nov1Noon.timeIntervalSince(oct31Noon), 25 * 3600, accuracy: 0.001)
    }

    func testDaysBetweenAcrossSpringForward() {
        // Mar 7 -> Mar 9 is 2 calendar days even though only 47 hours pass.
        let march7 = nyDate(2026, 3, 7, 12, 0)
        let march9 = nyDate(2026, 3, 9, 12, 0)
        XCTAssertEqual(DateHelpers.daysBetween(march7, march9, calendar: nyCalendar), 2)
        XCTAssertEqual(DateHelpers.daysBetween(march9, march7, calendar: nyCalendar), -2)
    }

    func testDaysBetweenSameDayIsZero() {
        let morning = nyDate(2026, 6, 15, 0, 1)
        let night = nyDate(2026, 6, 15, 23, 59)
        XCTAssertEqual(DateHelpers.daysBetween(morning, night, calendar: nyCalendar), 0)
    }

    func testMidnightRollover() {
        // 23:59 plus two minutes lands on the next calendar day.
        let lateNight = nyDate(2026, 6, 15, 23, 59)
        let afterMidnight = lateNight.addingTimeInterval(120)
        XCTAssertFalse(DateHelpers.isSameDay(lateNight, afterMidnight, calendar: nyCalendar))
        XCTAssertEqual(DateHelpers.daysBetween(lateNight, afterMidnight, calendar: nyCalendar), 1)
        XCTAssertEqual(nyCalendar.component(.day, from: afterMidnight), 16)
    }

    func testIsSameDay() {
        let startOfDay = nyDate(2026, 6, 15, 0, 1)
        let endOfDay = nyDate(2026, 6, 15, 23, 59)
        XCTAssertTrue(DateHelpers.isSameDay(startOfDay, endOfDay, calendar: nyCalendar))
        let nextDay = nyDate(2026, 6, 16, 0, 1)
        XCTAssertFalse(DateHelpers.isSameDay(startOfDay, nextDay, calendar: nyCalendar))
    }
}
