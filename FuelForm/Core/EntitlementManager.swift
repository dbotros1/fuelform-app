import Foundation
import Combine
import StoreKit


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
                for await _ in Transaction.updates {
                    let snapshots = await self.currentSnapshots()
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
                self.applyStatus(from: snapshots)
            }
        }
    }

    public func refresh() async {
        if appliesPersonaOverride, let override = Self.testPersonaOverride() {
            status = override
            return
        }
        let snapshots = await source.currentSnapshots()
        applyStatus(from: snapshots)
    }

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
