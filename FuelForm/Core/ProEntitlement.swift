import Foundation

// FuelForm Pro entitlement logic — pure value types and decision
// functions, deliberately free of StoreKit so every rule is unit
// testable without a purchase sandbox. EntitlementManager feeds real
// StoreKit data through these types; tests feed snapshots.
//
// One paid tier: FuelForm Pro. Free keeps food logging, workout
// logging, Apple Health sync, and the basic Today screen. Pro unlocks
// everything in ProFeature.

// MARK: - Features

public enum ProFeature: String, CaseIterable, Sendable {
    case whoop
    case trueDeficit
    case adaptiveTargets
    case realityCheck
    case insights
    case weeklyReport
    case csvExport
    case unlimitedHistory

    public var title: String {
        switch self {
        case .whoop: return "WHOOP integration"
        case .trueDeficit: return "True Deficit with source reconciliation"
        case .adaptiveTargets: return "Adaptive targets"
        case .realityCheck: return "Weight-trend reality check"
        case .insights: return "Pattern insights"
        case .weeklyReport: return "Weekly report"
        case .csvExport: return "CSV export"
        case .unlimitedHistory: return "Full history"
        }
    }

    public var detail: String {
        switch self {
        case .whoop:
            return "Recovery, strain, sleep, and total burn from your WHOOP, counted once."
        case .trueDeficit:
            return "Every calorie source reconciled, with the breakdown behind each number."
        case .adaptiveTargets:
            return "Targets that adjust from your real weight trend, explained before they change."
        case .realityCheck:
            return "A warning when your trackers and your scale disagree, with a corrected target."
        case .insights:
            return "Patterns across your food, sleep, strain, and recovery, from 14 days of data."
        case .weeklyReport:
            return "A calm summary of your week: intake, protein, workouts, and weight change."
        case .csvExport:
            return "Your food, workouts, and weights as CSV files, created on your device."
        case .unlimitedHistory:
            return "Every day you have ever logged. Free keeps the last 14 days."
        }
    }
}

// MARK: - Entitlement status

public enum EntitlementStatus: Equatable, Sendable {
    /// Not yet resolved (app just launched, StoreKit not consulted).
    case unknown
    /// No Pro transaction on file.
    case free
    /// Inside the free introductory trial; expires on the date.
    case trial(expires: Date)
    /// Paid and current. Expiry is nil for non-renewing or lifetime
    /// style transactions, which these products never produce, but
    /// the resolver stays honest if one appears.
    case subscribed(expires: Date?)
    /// Payment failed but Apple is holding the subscription open
    /// during the billing grace period. Access continues.
    case gracePeriod(expires: Date?)
    /// Was subscribed; the period ended without renewal.
    case expired
    /// Refunded or revoked by Apple. Access ended immediately.
    case revoked

    public var isPro: Bool {
        switch self {
        case .trial, .subscribed, .gracePeriod: return true
        case .unknown, .free, .expired, .revoked: return false
        }
    }
}

// MARK: - Transaction snapshots

/// The entitlement-relevant facts of one App Store transaction,
/// flattened so the resolver can run on plain values in tests.
public struct TransactionSnapshot: Equatable, Sendable {
    public var productID: String
    public var expirationDate: Date?
    public var revocationDate: Date?
    /// True when the transaction came from an introductory offer.
    /// This app's only introductory offer is the 14-day free trial,
    /// so introductory here means in-trial.
    public var isTrial: Bool
    public var isInGracePeriod: Bool

    public init(productID: String, expirationDate: Date? = nil,
                revocationDate: Date? = nil, isTrial: Bool = false,
                isInGracePeriod: Bool = false) {
        self.productID = productID
        self.expirationDate = expirationDate
        self.revocationDate = revocationDate
        self.isTrial = isTrial
        self.isInGracePeriod = isInGracePeriod
    }

    /// Entitled right now: not revoked, and not past expiration.
    public func isActive(now: Date) -> Bool {
        if revocationDate != nil { return false }
        if let exp = expirationDate, exp <= now { return false }
        return true
    }
}

// MARK: - Resolver

public enum EntitlementResolver {
    public static let monthlyProductID = "com.fuelformapp.app.pro.monthly"
    public static let yearlyProductID = "com.fuelformapp.app.pro.yearly"
    public static let proProductIDs: [String] = [monthlyProductID, yearlyProductID]

    /// Maps transaction snapshots to one entitlement status.
    /// An active transaction always wins over expired or revoked
    /// ones (a user can hold an old revoked monthly and a current
    /// yearly). Among active ones the longest-running wins, and
    /// grace period outranks trial outranks plain subscribed,
    /// because that is the order in which the user needs to hear
    /// about them.
    public static func status(from snapshots: [TransactionSnapshot], now: Date) -> EntitlementStatus {
        let pro = snapshots.filter { proProductIDs.contains($0.productID) }
        guard !pro.isEmpty else { return .free }

        let active = pro.filter { $0.isActive(now: now) }
        if let best = active.max(by: {
            ($0.expirationDate ?? .distantFuture) < ($1.expirationDate ?? .distantFuture)
        }) {
            if best.isInGracePeriod { return .gracePeriod(expires: best.expirationDate) }
            if best.isTrial, let exp = best.expirationDate { return .trial(expires: exp) }
            return .subscribed(expires: best.expirationDate)
        }
        if pro.contains(where: { $0.revocationDate != nil }) { return .revoked }
        return .expired
    }
}

// MARK: - Gate

public enum ProGate {
    /// Free tier history window, in days, today included.
    public static let freeHistoryDays = 14

    /// Every Pro feature shares the single Pro tier: unlocked exactly
    /// when the entitlement status carries access.
    public static func isUnlocked(_ feature: ProFeature, status: EntitlementStatus) -> Bool {
        status.isPro
    }

    /// Start of the earliest day a free user can see: today minus
    /// (freeHistoryDays - 1) days, at start of day.
    public static func freeHistoryCutoff(now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(freeHistoryDays - 1), to: today) ?? today
    }

    public static func isWithinFreeHistory(_ date: Date, now: Date,
                                            calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: date) >= freeHistoryCutoff(now: now, calendar: calendar)
    }

    /// Whether the post-onboarding paywall should be shown: once per
    /// install, only to someone who is not already Pro, and only at
    /// the moment onboarding completes (the caller supplies that).
    public static func shouldShowPostOnboardingPaywall(
        isPro: Bool, alreadyShown: Bool
    ) -> Bool {
        !isPro && !alreadyShown
    }
}

// MARK: - Paywall copy helpers

public enum ProTerms {
    /// The renewal line shown under the subscribe button. Plain,
    /// complete, and identical in structure for both plans: what the
    /// trial costs, what renewal costs, how to cancel.
    public static func renewalText(price: String, periodLabel: String, trialDays: Int?) -> String {
        let cancel = "Renews automatically until cancelled. Cancel anytime in Settings."
        if let trialDays, trialDays > 0 {
            return "Free for \(trialDays) days, then \(price) per \(periodLabel). \(cancel)"
        }
        return "\(price) per \(periodLabel). \(cancel)"
    }

    /// Short Profile / Progress label. Uses the live StoreKit
    /// introductory offer when products have loaded; otherwise the
    /// current App Store terms (14-day free trial).
    public static func trialOfferLabel(trialDays: Int?) -> String {
        if let trialDays, trialDays > 0 {
            return "\(trialDays) days free"
        }
        return "14 days free"
    }

    public static func periodLabel(unit: String, value: Int) -> String {
        switch (unit, value) {
        case ("month", 1): return "month"
        case ("year", 1): return "year"
        case ("week", 1): return "week"
        case ("day", 1): return "day"
        case ("month", let v): return "\(v) months"
        case ("year", let v): return "\(v) years"
        case ("week", let v): return "\(v) weeks"
        case ("day", let v): return "\(v) days"
        default: return "period"
        }
    }
}


// MARK: - Profit-round paywall and navigation rules

/// Ensures the paywall never appears at the door: a brand-new user
/// logs their first meal and sees their first deficit number before
/// any value-moment upgrade prompt appears.
public enum ValueMomentPaywallGate {
    public static func shouldShowValuePrompt(
        hasLoggedFirstMeal: Bool,
        hasDeficitNumber: Bool,
        isPro: Bool
    ) -> Bool {
        !isPro && hasLoggedFirstMeal && hasDeficitNumber
    }
}

/// Presentation contract for the FuelForm Pro paywall:
/// leads with the 14-day free trial and marks Yearly as Best value.
public enum PaywallPresentationSpec {
    public static let defaultProductID = EntitlementResolver.yearlyProductID
    public static let yearlyBadgeText = "Best value"

    public static func trialLeadLine(trialDays: Int?) -> String {
        let days = (trialDays ?? 14) > 0 ? (trialDays ?? 14) : 14
        return "Start with a \(days)-day free trial. Cancel anytime."
    }

    public static func trialCTATitle(trialDays: Int?) -> String {
        if let days = trialDays, days > 0 {
            return "Start free trial"
        }
        return "Subscribe"
    }
}

/// Navigation contract for Today screen shortcuts.
public enum TodayNavigationContract {
    /// Connecting WHOOP is reachable in 1 tap from Today (<= 2 taps).
    public static let whoopTapDepthFromToday: Int = 1
}
