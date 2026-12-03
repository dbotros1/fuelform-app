import Foundation
import Combine
import UserNotifications

/// Reminder scheduling math — pure functions, unit tested. The
/// manager below is the only part that talks to the system.
public enum ReminderSchedule {
    /// Next daily fire date for a reminder at hour:minute local:
    /// today if that time is still ahead, otherwise tomorrow.
    public static func nextDailyFireDate(hour: Int, minute: Int, now: Date,
                                         calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = minute
        components.second = 0
        let todayFire = calendar.date(from: components) ?? now
        if todayFire > now { return todayFire }
        return calendar.date(byAdding: .day, value: 1, to: todayFire) ?? todayFire
    }

    /// The weekly report lands Sunday evening, after the week closes.
    public static let weeklyWeekday = 1 // Sunday
    public static let weeklyHour = 18
    public static let weeklyMinute = 0

    /// Next Sunday 18:00 local strictly after `now`.
    public static func nextWeeklyFireDate(now: Date,
                                          calendar: Calendar = .current) -> Date {
        var components = DateComponents()
        components.weekday = weeklyWeekday
        components.hour = weeklyHour
        components.minute = weeklyMinute
        components.second = 0
        return calendar.nextDate(after: now, matching: components,
                                 matchingPolicy: .nextTime) ?? now
    }
}

/// Owns the two local notifications FuelForm can send. Both are off
/// by default and exist only because the user turned them on in
/// Profile → Reminders; authorization is requested at that moment,
/// never at first launch.
@MainActor
public final class ReminderManager: ObservableObject {
    public static let shared = ReminderManager()

    public static let dailyIdentifier = "ff.reminder.daily"
    public static let weeklyIdentifier = "ff.reminder.weeklyReport"

    @Published public private(set) var authorization: UNAuthorizationStatus = .notDetermined

    private init() {}

    public func refreshAuthorization() async {
        authorization = await UNUserNotificationCenter.current()
            .notificationSettings().authorizationStatus
    }

    /// Asks for permission. Returns whether notifications are usable
    /// afterwards (authorized or provisional).
    public func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await refreshAuthorization()
        return authorization == .authorized || authorization == .provisional
    }

    public func applyDailyReminder(enabled: Bool, hour: Int, minute: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.dailyIdentifier])
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "FuelForm"
        content.body = "Log today's food and workouts to keep your deficit number honest."
        content.sound = .default
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        center.add(UNNotificationRequest(identifier: Self.dailyIdentifier,
                                         content: content, trigger: trigger))
    }

    public func applyWeeklyReportReminder(enabled: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.weeklyIdentifier])
        guard enabled else { return }
        let content = UNMutableNotificationContent()
        content.title = "FuelForm"
        content.body = "Your weekly report is ready: intake, protein, workouts, and weight change."
        content.sound = .default
        var components = DateComponents()
        components.weekday = ReminderSchedule.weeklyWeekday
        components.hour = ReminderSchedule.weeklyHour
        components.minute = ReminderSchedule.weeklyMinute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        center.add(UNNotificationRequest(identifier: Self.weeklyIdentifier,
                                         content: content, trigger: trigger))
    }

    /// Removes everything FuelForm scheduled (account deletion).
    public static func removeAll() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(
            withIdentifiers: [dailyIdentifier, weeklyIdentifier])
        center.removeDeliveredNotifications(
            withIdentifiers: [dailyIdentifier, weeklyIdentifier])
    }
}
