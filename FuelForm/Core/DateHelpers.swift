import Foundation

/// Day-level date helpers built entirely on `Calendar` arithmetic, so they
/// stay correct across daylight-saving changes (a calendar day is not
/// always 86400 seconds long).
public enum DateHelpers {

    /// The start (midnight, local to the calendar) of the day containing `d`.
    public static func startOfDay(_ d: Date, calendar: Calendar = .current) -> Date {
        return calendar.startOfDay(for: d)
    }

    /// The same wall-clock time `n` calendar days after `d` (negative values
    /// move backwards). Across a DST transition the wall-clock time is kept,
    /// so the absolute interval may be 23 or 25 hours instead of 24.
    public static func addDays(_ n: Int, to d: Date, calendar: Calendar = .current) -> Date {
        return calendar.date(byAdding: .day, value: n, to: d) ?? d
    }

    /// Whole calendar days from the day containing `a` to the day
    /// containing `b`; negative when `b` is on an earlier day.
    public static func daysBetween(_ a: Date, _ b: Date, calendar: Calendar = .current) -> Int {
        let startA = calendar.startOfDay(for: a)
        let startB = calendar.startOfDay(for: b)
        return calendar.dateComponents([.day], from: startA, to: startB).day ?? 0
    }

    /// True when both dates fall on the same calendar day.
    public static func isSameDay(_ a: Date, _ b: Date, calendar: Calendar = .current) -> Bool {
        return calendar.isDate(a, inSameDayAs: b)
    }
}
