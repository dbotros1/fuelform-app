import Foundation

/// Anonymous product analytics for FuelForm.
///
/// Every event the app reports is declared here as a typed case, and
/// the full list (with firing points and parameters) is documented in
/// ~/workspace/fuelform-appstore/TELEMETRY-TAXONOMY.md. The taxonomy
/// is the contract: if an event is not in the taxonomy, it does not
/// ship.
///
/// Privacy rules, enforced by the shape of this API:
/// - No health data, ever. There is no case and no parameter that can
///   carry calories, weight, workouts, food names, or any other user
///   content. Parameters are limited to step indices, plan kinds,
///   fixed source tokens, counts, and durations.
/// - No identity. Events carry no name, email, account ID, or device
///   identifier from us. The analytics provider assigns its own
///   anonymous install ID (see the taxonomy doc).
///
/// Until Danny provides a TelemetryDeck app ID, `track` is a no-op
/// in release builds (and a console line in DEBUG). Call sites are
/// already wired, so turning analytics on later is a one-file change
/// at the plug-in point marked below — no call site changes.
public enum AnalyticsEvent {
    /// The onboarding flow was shown (first screen appeared).
    case onboardingStarted
    /// An onboarding step became visible. Steps: 0 goal, 1 weight,
    /// 2 permissions. Together with the completion and skip events
    /// this gives per-step drop-off.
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
    /// The paywall was presented. Source is a fixed token naming the
    /// entry point ("profile", "todaySources", "onboarding",
    /// "export", "history", "whoop", "weeklyReport", "insights").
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
        FunnelCounter.shared.record(event)
        send(name: event.name, parameters: event.parameters)
    }

    /// True once per install per log kind: the caller fires
    /// `.firstLog` only when this returns true, then the flag is
    /// already set. Stored in UserDefaults (not user data — a single
    /// boolean per kind).
    public static func claimFirstLog(_ kind: AnalyticsEvent.FirstLogKind) -> Bool {
        let key = "ff.analytics.firstLog.\(kind.rawValue)"
        guard !UserDefaults.standard.bool(forKey: key) else { return false }
        UserDefaults.standard.set(true, forKey: key)
        return true
    }

    // ================================================================
    // TELEMETRYDECK PLUG-IN POINT — the only place the SDK goes.
    //
    // To turn analytics on (needs Danny's TelemetryDeck app ID):
    //   1. Add the TelemetryDeck SDK package to the app target.
    //   2. In FuelFormApp.init, before anything can call `track`:
    //        let config = TelemetryDeck.Config(appID: "<APP ID>")
    //        TelemetryDeck.initialize(config: config)
    //   3. Replace the body of `send` below with:
    //        TelemetryDeck.signal(name, parameters: parameters)
    //   4. In the same change, update the privacy disclosures:
    //      FuelForm/PrivacyPolicy.md ("no third-party trackers or
    //      analytics" sentence), PRIVACY-LABELS.md (Usage Data —
    //      not linked to you, app functionality/analytics), and the
    //      App Privacy answers in App Store Connect. The taxonomy
    //      doc lists the exact edits.
    // Nothing outside this function changes.
    // ================================================================
    private static func send(name: String, parameters: [String: String]) {
        #if DEBUG
        let params = parameters
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: " ")
        print("[Analytics] \(name) \(params)")
        #endif
        // Release builds: intentionally no-op until the plug-in
        // steps above are done. Events are cheap to re-derive later
        // only if call sites exist — which is why call sites are
        // wired now and this function is the single switch.
    }
}


/// Snapshot of the four core conversion funnel milestones, counted
/// locally using only UserDefaults (no third-party analytics SDK,
/// no health data, no personal identifiers).
public struct FunnelSnapshot: Equatable, Codable {
    public var firstMealLogged: Int
    public var paywallSeen: Int
    public var trialStarted: Int
    public var paid: Int

    public init(firstMealLogged: Int, paywallSeen: Int, trialStarted: Int, paid: Int) {
        self.firstMealLogged = firstMealLogged
        self.paywallSeen = paywallSeen
        self.trialStarted = trialStarted
        self.paid = paid
    }
}

/// Simple in-app funnel counter backed solely by UserDefaults.
/// Tracks:
///  1. first_meal_logged
///  2. paywall_seen
///  3. trial_started
///  4. paid
public final class FunnelCounter {
    public static let shared = FunnelCounter()

    public enum Key {
        public static let firstMealLogged = "ff.funnel.first_meal_logged"
        public static let paywallSeen = "ff.funnel.paywall_seen"
        public static let trialStarted = "ff.funnel.trial_started"
        public static let paid = "ff.funnel.paid"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func record(_ event: AnalyticsEvent) {
        switch event {
        case .firstLog(let kind) where kind == .food:
            increment(Key.firstMealLogged)
        case .paywallViewed:
            increment(Key.paywallSeen)
        case .trialStarted:
            increment(Key.trialStarted)
        case .trialConverted, .subscriptionStarted:
            increment(Key.paid)
        default:
            break
        }
    }

    public func snapshot() -> FunnelSnapshot {
        FunnelSnapshot(
            firstMealLogged: defaults.integer(forKey: Key.firstMealLogged),
            paywallSeen: defaults.integer(forKey: Key.paywallSeen),
            trialStarted: defaults.integer(forKey: Key.trialStarted),
            paid: defaults.integer(forKey: Key.paid)
        )
    }

    public func reset() {
        defaults.removeObject(forKey: Key.firstMealLogged)
        defaults.removeObject(forKey: Key.paywallSeen)
        defaults.removeObject(forKey: Key.trialStarted)
        defaults.removeObject(forKey: Key.paid)
    }

    private func increment(_ key: String) {
        defaults.set(defaults.integer(forKey: key) + 1, forKey: key)
    }
}
