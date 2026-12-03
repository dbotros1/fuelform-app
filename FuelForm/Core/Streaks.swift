import Foundation

/// Logging streaks, computed from the day buckets of food entries.
/// Pure date math — the caller passes the day starts it has.
public enum Streaks {

    /// Consecutive days with at least one logged entry, counting
    /// back from today. If today has nothing logged yet the streak
    /// is measured through yesterday: the day is not over, so the
    /// streak is not broken. If neither today nor yesterday has an
    /// entry, the streak is 0. Future-dated entries never count.
    public static func currentStreak(dayStarts: [Date], now: Date,
                                     calendar: Calendar = .current) -> Int {
        let days = Set(dayStarts.map { calendar.startOfDay(for: $0) })
        let today = calendar.startOfDay(for: now)
        var cursor = today
        if !days.contains(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else {
                return 0
            }
            cursor = yesterday
        }
        var streak = 0
        while days.contains(cursor), cursor <= today {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    /// The longest run of consecutive logged days anywhere in the
    /// given day buckets.
    public static func longestStreak(dayStarts: [Date],
                                     calendar: Calendar = .current) -> Int {
        let days = Set(dayStarts.map { calendar.startOfDay(for: $0) }).sorted()
        var best = 0
        var run = 0
        var previous: Date? = nil
        for day in days {
            if let p = previous,
               calendar.date(byAdding: .day, value: 1, to: p) == day {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = day
        }
        return best
    }
}
