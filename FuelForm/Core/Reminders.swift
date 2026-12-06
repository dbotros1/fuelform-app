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

    /// Fire times for water reminders: the start time, then every
    /// `intervalHours` hours, up to and including the end time.
    /// Returned as (hour, minute) pairs in order. If the end is not
    /// after the start, only the start time is returned.
    public static func waterTimes(startHour: Int, startMinute: Int,
                                  endHour: Int, endMinute: Int,
                                  intervalHours: Int) -> [(hour: Int, minute: Int)] {
        let start = startHour * 60 + startMinute
        let end = endHour * 60 + endMinute
        let step = max(1, intervalHours) * 60
        guard end > start else { return [(hour: startHour, minute: startMinute)] }
        var times: [(hour: Int, minute: Int)] = []
        var t = start
        while t <= end {
            times.append((hour: t / 60, minute: t % 60))
            t += step
        }
        return times
    }
}

/// Daily affirmations. Calm, plain lines, rotated by day so the
/// same one does not come back for a month. No hype by design.
public enum Affirmations {
    public static let all: [String] = [
        "You do not have to be perfect. You only have to keep going.",
        "One honest day is enough for today.",
        "Small steps, taken daily, add up.",
        "Your body works hard for you. Thank it with care.",
        "Progress is quiet. It still counts.",
        "You are allowed to go at your own pace.",
        "Rest is part of the work.",
        "A single good choice can start the day well.",
        "You have done hard things before. You can do this too.",
        "Be patient with the process. It takes the time it takes.",
        "Drink some water. Take a breath. Begin again.",
        "Consistency matters more than intensity.",
        "You do not need to earn your food or your rest.",
        "Today is a fresh page. Write something kind on it.",
        "Strong is built one ordinary day at a time.",
        "It is okay to start small. Starting is what matters.",
        "Your worth is not a number on a scale.",
        "Listen to your body. It usually knows.",
        "A missed day is not a failed week.",
        "You are building habits that will carry you.",
        "Slow progress is still progress.",
        "Take the next step, not the whole staircase.",
        "You can be proud of quiet effort.",
        "Care for the body you have today.",
        "One meal, one walk, one choice at a time.",
        "You are more than your hardest day.",
        "Keep showing up. That is enough.",
        "There is no deadline on becoming well.",
        "Gentle and steady beats hard and fast.",
        "You deserve the same patience you give others.",
    ]

    /// The affirmation for a given day. The rotation is by day
    /// number, so it is stable: the same day always shows the same
    /// line, and refreshing the schedule never shuffles the order.
    public static func text(on date: Date, calendar: Calendar = .current) -> String {
        let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return all[day % all.count]
    }
}

/// Owns the local notifications FuelForm can send: the daily
/// logging reminder, the weekly report reminder, water reminders
/// through the day, and a daily affirmation. All are off by default
/// and exist only because the user turned them on in
/// Profile → Reminders; authorization is requested at that moment,
/// never at first launch.
@MainActor
public final class ReminderManager: ObservableObject {
    public static let shared = ReminderManager()

    public static let dailyIdentifier = "ff.reminder.daily"
    public static let weeklyIdentifier = "ff.reminder.weeklyReport"
    public static let waterIdentifierPrefix = "ff.reminder.water."
    public static let affirmationIdentifierPrefix = "ff.reminder.affirmation."
    /// Water reminders get one request per fire time; the interval
    /// settings can produce at most this many in a day.
    public static let maxWaterSlots = 16
    /// A repeating trigger cannot change its text, so affirmations
    /// are scheduled as one-shot requests this many days ahead and
    /// topped up whenever the reminder settings are applied or
    /// opened. Together with the water slots and the two repeating
    /// reminders this stays under the system's pending limit.
    public static let affirmationDaysAhead = 30

    private static var waterIdentifiers: [String] {
        (0..<maxWaterSlots).map { waterIdentifierPrefix + "\($0)" }
    }

    private static var affirmationIdentifiers: [String] {
        (0..<affirmationDaysAhead).map { affirmationIdentifierPrefix + "\($0)" }
    }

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

    /// Water reminders through the waking hours the user picked:
    /// one repeating request per fire time from
    /// `ReminderSchedule.waterTimes`.
    public func applyWaterReminders(enabled: Bool, startHour: Int, startMinute: Int,
                                    endHour: Int, endMinute: Int, intervalHours: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Self.waterIdentifiers)
        guard enabled else { return }
        let times = ReminderSchedule.waterTimes(startHour: startHour, startMinute: startMinute,
                                                endHour: endHour, endMinute: endMinute,
                                                intervalHours: intervalHours)
        for (index, time) in times.prefix(Self.maxWaterSlots).enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "FuelForm"
            content.body = "Time for some water. A glass now helps the day along."
            content.sound = .default
            var components = DateComponents()
            components.hour = time.hour
            components.minute = time.minute
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            center.add(UNNotificationRequest(
                identifier: Self.waterIdentifierPrefix + "\(index)",
                content: content, trigger: trigger))
        }
    }

    /// The daily affirmation: one notification a day at the user's
    /// time, with the text rotating by day. Scheduled as one-shot
    /// requests `affirmationDaysAhead` days out, because a repeating
    /// trigger always shows the same text.
    public func applyAffirmationReminder(enabled: Bool, hour: Int, minute: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Self.affirmationIdentifiers)
        guard enabled else { return }
        let calendar = Calendar.current
        var fire = ReminderSchedule.nextDailyFireDate(hour: hour, minute: minute,
                                                      now: Date(), calendar: calendar)
        for index in 0..<Self.affirmationDaysAhead {
            let content = UNMutableNotificationContent()
            content.title = "FuelForm"
            content.body = Affirmations.text(on: fire, calendar: calendar)
            content.sound = .default
            var components = calendar.dateComponents([.year, .month, .day], from: fire)
            components.hour = hour
            components.minute = minute
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            center.add(UNNotificationRequest(
                identifier: Self.affirmationIdentifierPrefix + "\(index)",
                content: content, trigger: trigger))
            fire = calendar.date(byAdding: .day, value: 1, to: fire) ?? fire
        }
    }

    /// Removes everything FuelForm scheduled (account deletion).
    public static func removeAll() {
        let center = UNUserNotificationCenter.current()
        let identifiers = [dailyIdentifier, weeklyIdentifier]
            + waterIdentifiers + affirmationIdentifiers
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}
