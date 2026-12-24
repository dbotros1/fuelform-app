import Foundation

public enum AnalyticsEvent {
    /// The onboarding flow was shown (first screen appeared).
    case onboardingStarted
    case onboardingStepViewed(step: Int)
    /// The user advanced past a step with Continue.
    case onboardingStepCompleted(step: Int)
    /// The user skipped a step.
    case onboardingStepSkipped(step: Int)
    /// Onboarding finished and the user reached the main app.
    case onboardingCompleted(durationSeconds: Int, skippedStepCount: Int)
    /// The very first log of a kind in this install. Fires once per
    /// kind per install; the caller checks the persisted flag.
    case firstLog(kind: FirstLogKind)
    case paywallViewed(source: String)
    /// A free trial started. Plan: "monthly" or "yearly".
    case trialStarted(plan: String)
    /// A subscription became active without a trial (direct purchase
    /// or a purchase after a previous subscription lapsed).
    case subscriptionStarted(plan: String)
    /// A trial converted to a paid subscription.
    case trialConverted(plan: String)

    public enum FirstLogKind: String {
        case food, workout, weight, water
    }

    /// The provider-side event name. Stable strings: renaming one
    /// breaks historical comparisons, so names are append-only.
    public var name: String {
        switch self {
        case .onboardingStarted: return "onboardingStarted"
        case .onboardingStepViewed: return "onboardingStepViewed"
        case .onboardingStepCompleted: return "onboardingStepCompleted"
        case .onboardingStepSkipped: return "onboardingStepSkipped"
        case .onboardingCompleted: return "onboardingCompleted"
        case .firstLog: return "firstLog"
        case .paywallViewed: return "paywallViewed"
        case .trialStarted: return "trialStarted"
        case .subscriptionStarted: return "subscriptionStarted"
        case .trialConverted: return "trialConverted"
        }
    }

    /// Non-health parameters only, per the rules above.
    public var parameters: [String: String] {
        switch self {
        case .onboardingStarted:
            return [:]
        case .onboardingStepViewed(let step), .onboardingStepCompleted(let step),
             .onboardingStepSkipped(let step):
            return ["step": String(step)]
        case .onboardingCompleted(let durationSeconds, let skippedStepCount):
            return ["durationSeconds": String(durationSeconds),
                    "skippedSteps": String(skippedStepCount)]
        case .firstLog(let kind):
            return ["kind": kind.rawValue]
        case .paywallViewed(let source):
            return ["source": source]
        case .trialStarted(let plan), .subscriptionStarted(let plan),
             .trialConverted(let plan):
            return ["plan": plan]
        }
    }
}

public enum Analytics {

    /// Report an event. Safe to call from anywhere, on any queue:
    /// delivery is fire-and-forget and never blocks the caller.
    public static func track(_ event: AnalyticsEvent) {
        send(name: event.name, parameters: event.parameters)
    }

    public static func claimFirstLog(_ kind: AnalyticsEvent.FirstLogKind) -> Bool {
        let key = "ff.analytics.firstLog.\(kind.rawValue)"
        guard !UserDefaults.standard.bool(forKey: key) else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return true
    }

    private static func send(name: String, parameters: [String: String]) {
        #if DEBUG
        let params = parameters
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        print("[Analytics] \(name) \(params)")
        #endif
    }
}
