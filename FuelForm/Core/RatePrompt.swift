import Foundation

/// The weekly logging goal — the positive moment the App Store
/// rating prompt is allowed to follow. A week counts as a goal week
/// when at least 5 of the last 7 days have a log: the same "days
/// logged of 7" the weekly report shows, at the level that means
/// the habit is real but before it has to be perfect.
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

/// When the automatic rating prompt may appear. Every condition
/// must hold; the defaults are conservative on purpose — a prompt
/// that interrupts is worse than no prompt.
///
/// - Never on first launch, and never during the first days: the
///   install must be at least `minimumDaysSinceInstall` old.
/// - Only after a positive moment: a weekly goal was reached at
///   some point (recorded by RatePromptTracker).
/// - Frequency capped: at most once per
///   `minimumDaysBetweenPrompts`, and at most `maximumPrompts`
///   times ever from this mechanism. (Apple additionally caps
///   system review prompts per year; this policy stays well
///   inside that.)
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

/// Persists the rating prompt's small amount of state in
/// UserDefaults: install date, the first weekly-goal date, and the
/// prompt history. No user content is stored here.
///
/// Wiring (see BRANCH-NOTES): something that can see logged days —
/// TodayView already computes them — calls
/// `recordPositiveMomentIfReached(dayStarts:)` whenever they
/// change, and the Help screen (or the same caller) consults
/// `shouldPromptNow` before using the environment's requestReview.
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

    /// Records the first time the weekly goal is reached. Later
    /// goal weeks do not move the date: the policy only needs to
    /// know a positive moment happened, and the earliest one is
    /// what makes the prompt eligible soonest after it.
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
