import Foundation

public enum WeeklyGoal {
    public static let daysInWindow = 7
    public static let daysRequired = 5

    public static func isReached(dayStarts: [Date], now: Date,
                                 calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .day,
                                              value: -(daysInWindow - 1),
                                              to: today) else { return false }
        let loggedDays = Set(dayStarts
            .map { calendar.startOfDay(for: $0) }
            .filter { $0 >= windowStart && $0 <= today })
        return loggedDays.count >= daysRequired
    }
}

public enum RatePromptPolicy {
    public static let minimumDaysSinceInstall = 3
    public static let minimumDaysBetweenPrompts = 120
    public static let maximumPrompts = 3

    public static func shouldPrompt(installDate: Date,
                                    positiveMomentDate: Date?,
                                    lastPromptDate: Date?,
                                    promptCount: Int,
                                    now: Date,
                                    calendar: Calendar = .current) -> Bool {
        guard promptCount < maximumPrompts else { return false }
        guard let positiveMomentDate, positiveMomentDate <= now else { return false }
        let daysSinceInstall = calendar.dateComponents([.day], from: installDate, to: now).day ?? 0
        guard daysSinceInstall >= minimumDaysSinceInstall else { return false }
        if let lastPromptDate {
            let daysSincePrompt = calendar.dateComponents([.day], from: lastPromptDate, to: now).day ?? 0
            guard daysSincePrompt >= minimumDaysBetweenPrompts else { return false }
        }
        return true
    }
}

public final class RatePromptTracker {
    public static let shared = RatePromptTracker()

    private let defaults: UserDefaults
    private let installKey = "ff.ratePrompt.installDate"
    private let positiveMomentKey = "ff.ratePrompt.positiveMomentDate"
    private let lastPromptKey = "ff.ratePrompt.lastPromptDate"
    private let promptCountKey = "ff.ratePrompt.promptCount"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: installKey) == nil {
            defaults.set(Date(), forKey: installKey)
        }
    }

    public var installDate: Date {
        defaults.object(forKey: installKey) as? Date ?? Date()
    }

    public var positiveMomentDate: Date? {
        defaults.object(forKey: positiveMomentKey) as? Date
    }

    public func recordPositiveMomentIfReached(dayStarts: [Date], now: Date = Date()) {
        guard positiveMomentDate == nil else { return }
        if WeeklyGoal.isReached(dayStarts: dayStarts, now: now) {
            defaults.set(now, forKey: positiveMomentKey)
        }
    }

    public func shouldPromptNow(now: Date = Date()) -> Bool {
        RatePromptPolicy.shouldPrompt(
            installDate: installDate,
            positiveMomentDate: positiveMomentDate,
            lastPromptDate: defaults.object(forKey: lastPromptKey) as? Date,
            promptCount: defaults.integer(forKey: promptCountKey),
            now: now)
    }

    public func markPrompted(now: Date = Date()) {
        defaults.set(now, forKey: lastPromptKey)
        defaults.set(defaults.integer(forKey: promptCountKey) + 1, forKey: promptCountKey)
    }
}
