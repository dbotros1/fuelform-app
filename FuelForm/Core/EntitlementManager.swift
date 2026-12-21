import Foundation
import Combine
import StoreKit

// StoreKit 2 entitlement management for FuelForm Pro.
//
// EntitlementManager owns the live status, the loaded products, the
// paywall presentation flag, and the purchase flow. All decisions run
// through EntitlementResolver on TransactionSnapshots, so the rules
// are unit-testable with a fake source and no sandbox.
//
// Data sources:
// - Transaction.currentEntitlements for what is active now.
// - Each Pro product's subscription status for states the
//   entitlements stream no longer reports (grace period, expired,
//   revoked), so the status can say "expired" instead of silently
//   flipping to "free".
// - Transaction.updates for renewals, refunds, and revocations that
//   land while the app is running.

/// Supplies entitlement snapshots and a stream of replacements.
/// The live implementation reads StoreKit; tests inject a fake.
public protocol EntitlementSource: Sendable {
    func currentSnapshots() async -> [TransactionSnapshot]
    func snapshotUpdates() -> AsyncStream<[TransactionSnapshot]>
}

// MARK: - StoreKit source

public struct StoreKitEntitlementSource: EntitlementSource {
    public init() {}

    public func currentSnapshots() async -> [TransactionSnapshot] {
        // Subscription statuses first: they are the only place grace
        // period, expired, and revoked states remain visible once a
        // transaction leaves currentEntitlements.
        var byTransactionID: [UInt64: TransactionSnapshot] = [:]
        var graceProductIDs: Set<String> = []

        let products = (try? await Product.products(
            for: EntitlementResolver.proProductIDs)) ?? []
        for product in products {
            guard let subscription = product.subscription else { continue }
            guard let statuses = try? await subscription.status else { continue }
            for status in statuses {
                if status.state == .inGracePeriod {
                    graceProductIDs.insert(product.id)
                }
                guard case .verified(let transaction) = status.transaction else { continue }
                byTransactionID[transaction.id] = Self.snapshot(
                    from: transaction, grace: status.state == .inGracePeriod)
            }
        }

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            guard EntitlementResolver.proProductIDs.contains(transaction.productID) else { continue }
            byTransactionID[transaction.id] = Self.snapshot(
                from: transaction, grace: graceProductIDs.contains(transaction.productID))
        }
        return Array(byTransactionID.values)
    }

    public func snapshotUpdates() -> AsyncStream<[TransactionSnapshot]> {
        AsyncStream { continuation in
            let task = Task {
                for await update in Transaction.updates {
                    var snapshots = await self.currentSnapshots()
                    // Include the transaction StoreKit just delivered.
                    // Its entitlement reads can lag behind the update
                    // (for example right after a purchase, an Ask to
                    // Buy approval, or a renewal), and dropping it
                    // would resolve "free" for a paying user.
                    if case .verified(let transaction) = update,
                       EntitlementResolver.proProductIDs.contains(transaction.productID) {
                        let delivered = Self.snapshot(from: transaction, grace: false)
                        let alreadyActive = snapshots.contains {
                            $0.productID == delivered.productID && $0.isActive(now: Date())
                        }
                        if delivered.isActive(now: Date()), !alreadyActive {
                            snapshots.append(delivered)
                        }
                    }
                    continuation.yield(snapshots)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func snapshot(from transaction: Transaction, grace: Bool) -> TransactionSnapshot {
        TransactionSnapshot(
            productID: transaction.productID,
            expirationDate: transaction.expirationDate,
            revocationDate: transaction.revocationDate,
            // The app's only introductory offer is the free trial,
            // so an introductory transaction is a trial transaction.
            isTrial: transaction.offerType == .introductory,
            isInGracePeriod: grace)
    }
}

// MARK: - Manager

@MainActor
public final class EntitlementManager: ObservableObject {
    public static let shared = EntitlementManager(
        source: StoreKitEntitlementSource(), appliesPersonaOverride: true)

    @Published public private(set) var status: EntitlementStatus = .unknown
    @Published public private(set) var products: [Product] = []
    @Published public private(set) var productsLoadFailed = false
    /// Views set this (via presentPaywall) from anywhere; RootView
    /// binds the paywall sheet to it.
    @Published public var paywallPresented = false
    @Published public private(set) var purchasePhase: PurchasePhase = .idle
    @Published public private(set) var restoreMessage: String? = nil

    public enum PurchasePhase: Equatable {
        case idle
        case purchasing
        case pending
        case failed(String)
    }

    public enum PurchaseOutcome: Equatable {
        case success
        case userCancelled
        case pending
        case failed(String)
    }

    private let source: EntitlementSource
    private let appliesPersonaOverride: Bool
    private var updatesTask: Task<Void, Never>? = nil
    /// A just-completed purchase, held until StoreKit's own
    /// entitlement reads report it. Right after `product.purchase()`
    /// returns, `Transaction.currentEntitlements` and the
    /// subscription status can still lag (common in sandbox and
    /// TestFlight), and a refresh in that window used to resolve
    /// "free" and undo the purchase. While this is held, refreshes
    /// merge it in, so Pro stays on.
    private var recentPurchase: TransactionSnapshot? = nil

    public init(source: EntitlementSource, appliesPersonaOverride: Bool = false) {
        self.source = source
        self.appliesPersonaOverride = appliesPersonaOverride
    }

    public var isPro: Bool { status.isPro }

    public func isUnlocked(_ feature: ProFeature) -> Bool {
        ProGate.isUnlocked(feature, status: status)
    }

    // MARK: Lifecycle

    /// Called once from app bootstrap. Safe to call again.
    public func start() {
        if appliesPersonaOverride, let override = Self.testPersonaOverride() {
            status = override
            Task { await loadProducts() }
            return
        }
        Task { await refresh() }
        Task { await loadProducts() }
        beginUpdatesListener()
    }

    public func beginUpdatesListener() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            guard let self else { return }
            for await snapshots in self.source.snapshotUpdates() {
                self.applyResolved(snapshots)
            }
        }
    }

    public func refresh() async {
        if appliesPersonaOverride, let override = Self.testPersonaOverride() {
            status = override
            return
        }
        let snapshots = await source.currentSnapshots()
        applyResolved(snapshots)
    }

    /// Resolves status from StoreKit's current snapshots, merged
    /// with a purchase (or transaction update) StoreKit has not
    /// reported yet. A held purchase is dropped once StoreKit lists
    /// it, once it expires, or once StoreKit reports that product
    /// revoked, so refunds and expirations still lock Pro again.
    private func applyResolved(_ snapshots: [TransactionSnapshot]) {
        let now = Date()
        var merged = snapshots

        func storeReportsActive(_ productID: String) -> Bool {
            snapshots.contains {
                $0.productID == productID && $0.isActive(now: now)
            }
        }
        func storeReportsRevoked(_ held: TransactionSnapshot) -> Bool {
            // Same product and same period end: this is the held
            // purchase itself, refunded. An older revoked period
            // has a different end date and does not count.
            snapshots.contains {
                $0.productID == held.productID && $0.revocationDate != nil
                    && $0.expirationDate == held.expirationDate
            }
        }

        if let held = recentPurchase {
            if storeReportsActive(held.productID) || !held.isActive(now: now)
                || storeReportsRevoked(held) {
                recentPurchase = nil
            } else {
                merged.append(held)
            }
        }
        applyStatus(from: merged)
    }

    /// Records the verified transaction returned by
    /// `product.purchase()` and flips Pro on immediately, without
    /// waiting for StoreKit's entitlement reads to catch up.
    func noteVerifiedPurchase(_ snapshot: TransactionSnapshot) {
        guard EntitlementResolver.proProductIDs.contains(snapshot.productID) else { return }
        recentPurchase = snapshot
        let resolved = EntitlementResolver.status(from: [snapshot], now: Date())
        if resolved.isPro {
            status = resolved
        }
    }

    /// Applies a resolver status computed from StoreKit snapshots
    /// and reports subscription lifecycle transitions to Analytics:
    /// a trial starting from a resolved free/expired/revoked state,
    /// a direct subscription starting the same way, and a trial
    /// converting to paid. The initial resolution from `.unknown`
    /// reports nothing — it is the app learning the state, not a
    /// transition — and the persona-override paths assign `status`
    /// directly, so test builds never reach here.
    private func applyStatus(from snapshots: [TransactionSnapshot]) {
        let newStatus = EntitlementResolver.status(from: snapshots, now: Date())
        if let plan = Self.planToken(from: snapshots) {
            let wasTrial: Bool = { if case .trial = status { return true }; return false }()
            let wasResolvedNonPro: Bool = {
                switch status {
                case .free, .expired, .revoked: return true
                default: return false
                }
            }()
            switch newStatus {
            case .trial:
                if !wasTrial && wasResolvedNonPro {
                    Analytics.track(.trialStarted(plan: plan))
                }
            case .subscribed:
                if wasTrial {
                    Analytics.track(.trialConverted(plan: plan))
                } else if wasResolvedNonPro {
                    Analytics.track(.subscriptionStarted(plan: plan))
                }
            default:
                break
            }
        }
        status = newStatus
    }

    /// "monthly" or "yearly" for the snapshot holding a current Pro
    /// transaction, or nil when no Pro transaction is active.
    private static func planToken(from snapshots: [TransactionSnapshot]) -> String? {
        let candidates = snapshots.filter {
            $0.revocationDate == nil
                && EntitlementResolver.proProductIDs.contains($0.productID)
        }
        // Subscription statuses keep expired transactions visible;
        // prefer a snapshot whose period has not ended.
        let now = Date()
        guard let active = candidates.first(where: {
            $0.expirationDate.map { $0 > now } ?? true
        }) ?? candidates.first else { return nil }
        if active.productID == EntitlementResolver.monthlyProductID { return "monthly" }
        if active.productID == EntitlementResolver.yearlyProductID { return "yearly" }
        return nil
    }

    // MARK: Products

    public func loadProducts() async {
        do {
            let loaded = try await Product.products(for: EntitlementResolver.proProductIDs)
            // Yearly first: it is the better value and the plan most
            // people keep. Sorting is by period, not by price games.
            products = loaded.sorted { a, b in
                (a.subscription?.subscriptionPeriod.unit == .year)
                    && (b.subscription?.subscriptionPeriod.unit != .year)
            }
            productsLoadFailed = false
        } catch {
            productsLoadFailed = true
        }
    }

    public var monthlyProduct: Product? {
        products.first { $0.id == EntitlementResolver.monthlyProductID }
    }

    public var yearlyProduct: Product? {
        products.first { $0.id == EntitlementResolver.yearlyProductID }
    }

    /// Trial length from the loaded yearly (then monthly) product.
    /// Nil when StoreKit has not loaded or the offer is not a free trial.
    public var loadedTrialDays: Int? {
        let product = yearlyProduct ?? monthlyProduct ?? products.first
        guard let intro = product?.subscription?.introductoryOffer,
              intro.paymentMode == .freeTrial else { return nil }
        let period = intro.period
        switch period.unit {
        case .day: return period.value
        case .week: return period.value * 7
        case .month: return period.value * 30
        case .year: return period.value * 365
        @unknown default: return nil
        }
    }

    public var trialOfferLabel: String {
        ProTerms.trialOfferLabel(trialDays: loadedTrialDays)
    }

    // MARK: Purchase + restore

    public func purchase(_ product: Product) async -> PurchaseOutcome {
        purchasePhase = .purchasing
        restoreMessage = nil
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    // Unlock Pro from the purchase result itself,
                    // before finishing and re-reading StoreKit, so
                    // the paywall, Today, and Progress update the
                    // moment the trial or subscription starts.
                    if !(appliesPersonaOverride && Self.testPersonaOverride() != nil) {
                        noteVerifiedPurchase(
                            StoreKitEntitlementSource.snapshot(from: transaction, grace: false))
                    }
                    await transaction.finish()
                    await refresh()
                    purchasePhase = .idle
                    return .success
                case .unverified:
                    purchasePhase = .failed("The purchase could not be verified. You have not been charged.")
                    return .failed("The purchase could not be verified. You have not been charged.")
                }
            case .userCancelled:
                purchasePhase = .idle
                return .userCancelled
            case .pending:
                purchasePhase = .pending
                return .pending
            @unknown default:
                purchasePhase = .idle
                return .userCancelled
            }
        } catch {
            purchasePhase = .failed("The purchase did not complete. You have not been charged.")
            return .failed("The purchase did not complete. You have not been charged.")
        }
    }

    /// Restore Purchases: re-syncs with the App Store, then re-reads
    /// entitlements. Reports plainly either way.
    public func restorePurchases() async {
        restoreMessage = nil
        do {
            try await AppStore.sync()
        } catch {
            restoreMessage = "Restore did not finish. Check your connection and try again."
            return
        }
        await refresh()
        restoreMessage = isPro
            ? "FuelForm Pro is active on this account."
            : "No FuelForm Pro subscription was found for this Apple account."
    }

    // MARK: Paywall presentation

    public func presentPaywall() {
        paywallPresented = true
    }

    // MARK: Test persona seam

    /// XCTest-only persona override, mirroring the model-container
    /// seam in FuelFormApp: UI tests launch with -seedHistory and run
    /// as Pro subscribers (they exercise Pro surfaces), unless they
    /// pass -ffFreeTier to run as a free user. Production launches
    /// contain neither the XCTest environment nor these arguments,
    /// so production always resolves from real StoreKit state.
    /// Only the shared instance applies this (unit tests inject fake
    /// sources into their own instances and are never overridden).
    public static func testPersonaOverride() -> EntitlementStatus? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ffFreeTier") { return .free }
        let environment = ProcessInfo.processInfo.environment
        let underXCTest = environment["XCTestConfigurationFilePath"] != nil
            || environment["__XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        if underXCTest || arguments.contains("-seedHistory") {
            return .subscribed(expires: nil)
        }
        return nil
    }
}
