import Foundation

public enum DateHelpers {

    /// The start (midnight, local to the calendar) of the day containing `d`.
    public static func startOfDay(_ d: Date, calendar: Calendar = .current) -> Date {
        return calendar.startOfDay(for: d)
    }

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
