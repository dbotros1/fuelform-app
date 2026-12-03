import XCTest
@testable import FuelForm

/// Retention mechanics: logging streaks and reminder fire dates.
/// Pure date math on a fixed UTC calendar — no device clock, no
/// notification center.
final class RetentionTests: XCTestCase {

    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    /// 2027-01-15 08:00 UTC, a Friday.
    private var now: Date { Date(timeIntervalSince1970: 1_800_000_000) }

    private func daysAgo(_ n: Int, hour: Int = 9) -> Date {
        let base = utc.date(byAdding: .day, value: -n, to: now)!
        return utc.date(bySettingHour: hour, minute: 0, second: 0, of: base)!
    }

    // MARK: - Current streak

    func testStreakEmptyIsZero() {
        XCTAssertEqual(Streaks.currentStreak(dayStarts: [], now: now, calendar: utc), 0)
    }

    func testStreakTodayOnlyIsOne() {
        XCTAssertEqual(Streaks.currentStreak(dayStarts: [daysAgo(0)], now: now, calendar: utc), 1)
    }

    func testStreakCountsConsecutiveDays() {
        let days = [daysAgo(0), daysAgo(1), daysAgo(2), daysAgo(3)]
        XCTAssertEqual(Streaks.currentStreak(dayStarts: days, now: now, calendar: utc), 4)
    }

    func testStreakSurvivesTodayNotLoggedYet() {
        // Nothing today, but yesterday and the day before are logged:
        // the day is not over, so the streak is alive at 2.
        let days = [daysAgo(1), daysAgo(2)]
        XCTAssertEqual(Streaks.currentStreak(dayStarts: days, now: now, calendar: utc), 2)
    }

    func testStreakBreaksAfterAMissedDay() {
        // Yesterday missing: today alone starts a new streak.
        let days = [daysAgo(0), daysAgo(2), daysAgo(3)]
        XCTAssertEqual(Streaks.currentStreak(dayStarts: days, now: now, calendar: utc), 1)
    }

    func testStreakZeroWhenYesterdayAndTodayMissing() {
        let days = [daysAgo(2), daysAgo(3)]
        XCTAssertEqual(Streaks.currentStreak(dayStarts: days, now: now, calendar: utc), 0)
    }

    func testStreakIgnoresDuplicateDaysAndFutureEntries() {
        let days = [daysAgo(0), daysAgo(0, hour: 21), daysAgo(1),
                    now.addingTimeInterval(86_400)] // tomorrow must not count
        XCTAssertEqual(Streaks.currentStreak(dayStarts: days, now: now, calendar: utc), 2)
    }

    // MARK: - Longest streak

    func testLongestStreakFindsTheBestRun() {
        let days = [daysAgo(0), daysAgo(1),
                    daysAgo(4), daysAgo(5), daysAgo(6), daysAgo(7),
                    daysAgo(10)]
        XCTAssertEqual(Streaks.longestStreak(dayStarts: days, calendar: utc), 4)
    }

    func testLongestStreakEmptyIsZero() {
        XCTAssertEqual(Streaks.longestStreak(dayStarts: [], calendar: utc), 0)
    }

    // MARK: - Daily reminder fire date

    func testDailyReminderLaterTodayFiresToday() {
        // now is 08:00 UTC; an 18:30 reminder fires today at 18:30.
        let fire = ReminderSchedule.nextDailyFireDate(hour: 18, minute: 30, now: now, calendar: utc)
        let expected = utc.date(bySettingHour: 18, minute: 30, second: 0, of: now)!
        XCTAssertEqual(fire, expected)
    }

    func testDailyReminderEarlierTodayFiresTomorrow() {
        // 07:00 has already passed today, so the next fire is tomorrow.
        let fire = ReminderSchedule.nextDailyFireDate(hour: 7, minute: 0, now: now, calendar: utc)
        let tomorrow = utc.date(byAdding: .day, value: 1, to: now)!
        let expected = utc.date(bySettingHour: 7, minute: 0, second: 0, of: tomorrow)!
        XCTAssertEqual(fire, expected)
    }

    func testDailyReminderExactlyNowFiresTomorrow() {
        // A fire time equal to now is not strictly ahead: tomorrow.
        let fire = ReminderSchedule.nextDailyFireDate(hour: 8, minute: 0, now: now, calendar: utc)
        let tomorrow = utc.date(byAdding: .day, value: 1, to: now)!
        let expected = utc.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow)!
        XCTAssertEqual(fire, expected)
    }

    // MARK: - Weekly report fire date

    func testWeeklyReminderLandsSundayAtSixPM() {
        // now is Friday 2027-01-15 08:00 UTC. Next fire: Sunday
        // 2027-01-17 18:00 UTC.
        let fire = ReminderSchedule.nextWeeklyFireDate(now: now, calendar: utc)
        let components = utc.dateComponents([.weekday, .hour, .minute], from: fire)
        XCTAssertEqual(components.weekday, 1)
        XCTAssertEqual(components.hour, 18)
        XCTAssertEqual(components.minute, 0)
        XCTAssertTrue(fire > now)
        XCTAssertEqual(utc.component(.day, from: fire), 17)
    }

    func testWeeklyReminderFromSundayEveningRollsAFullWeek() {
        // Sunday 19:00 is past this week's fire time: next is the
        // following Sunday, not today.
        let sundayEvening = utc.date(byAdding: .day, value: 2, to: now)!
        let sunday19 = utc.date(bySettingHour: 19, minute: 0, second: 0, of: sundayEvening)!
        let fire = ReminderSchedule.nextWeeklyFireDate(now: sunday19, calendar: utc)
        XCTAssertEqual(utc.component(.weekday, from: fire), 1)
        XCTAssertEqual(utc.component(.day, from: fire), 24)
    }
}
