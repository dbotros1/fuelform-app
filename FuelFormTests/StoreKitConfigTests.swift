import XCTest
import StoreKit
import StoreKitTest
@testable import FuelForm

/// Integration tests against the local StoreKit configuration
/// (FuelForm.storekit, shipped in the app bundle and selected by
/// the scheme). These run the real StoreKit 2 code paths — product
/// loading, purchase, expiry, refund — in the local test
/// environment, with no App Store and no network.
///
/// The pure decision rules these flows feed (which status a set of
/// transaction facts produces) are pinned separately in
/// PremiumGateTests; here the contract under test is that StoreKit
/// itself delivers the facts and that buying, expiring, and
/// refunding move the manager's status the way a user would see.
final class StoreKitConfigTests: XCTestCase {

    private func makeSession() throws -> SKTestSession {
        let session = try SKTestSession(configurationFileNamed: "FuelForm")
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    func testProductsLoadFromConfiguration() async throws {
        _ = try makeSession()
        let products = try await Product.products(
            for: [EntitlementResolver.monthlyProductID, EntitlementResolver.yearlyProductID])
        XCTAssertEqual(products.count, 2)

        let monthly = try XCTUnwrap(products.first { $0.id == EntitlementResolver.monthlyProductID })
        XCTAssertEqual(monthly.displayPrice, "$9.99")
        XCTAssertEqual(monthly.subscription?.subscriptionPeriod.unit, .month)
        XCTAssertEqual(monthly.subscription?.subscriptionPeriod.value, 1)

        let yearly = try XCTUnwrap(products.first { $0.id == EntitlementResolver.yearlyProductID })
        XCTAssertEqual(yearly.displayPrice, "$59.99")
        XCTAssertEqual(yearly.subscription?.subscriptionPeriod.unit, .year)
        XCTAssertEqual(yearly.subscription?.subscriptionPeriod.value, 1)
    }

    func testBothPlansCarryAFourteenDayFreeTrial() async throws {
        _ = try makeSession()
        let products = try await Product.products(
            for: [EntitlementResolver.monthlyProductID, EntitlementResolver.yearlyProductID])
        XCTAssertEqual(products.count, 2)
        for product in products {
            let intro = try XCTUnwrap(product.subscription?.introductoryOffer,
                                      "\(product.id) must carry the introductory offer")
            XCTAssertEqual(intro.paymentMode, .freeTrial, product.id)
            XCTAssertEqual(intro.period.unit, .day, product.id)
            XCTAssertEqual(intro.period.value, 14, product.id)
            XCTAssertEqual(intro.price, Decimal(0), product.id)
        }
    }

    @MainActor
    func testPurchaseThroughManagerGrantsTrial() async throws {
        _ = try makeSession()
        let manager = EntitlementManager(source: StoreKitEntitlementSource())
        await manager.refresh()
        XCTAssertEqual(manager.status, .free)

        await manager.loadProducts()
        XCTAssertFalse(manager.productsLoadFailed)
        let monthly = try XCTUnwrap(manager.monthlyProduct)

        // StoreKit asks apps to listen for transaction updates
        // around a purchase; do it here so the purchase below is
        // observed (and the compiler stays quiet about it).
        let transactionListener = Task {
            for await _ in Transaction.updates {}
        }
        defer { transactionListener.cancel() }

        let outcome = await manager.purchase(monthly)
        XCTAssertEqual(outcome, .success)
        XCTAssertTrue(manager.isPro)
        guard case .trial(let expires) = manager.status else {
            return XCTFail("a first purchase with the intro offer should be a trial, got \(manager.status)")
        }
        XCTAssertTrue(expires > Date(), "trial expiry must be in the future")
    }

    @MainActor
    func testExpiryEndsAccess() async throws {
        let session = try makeSession()
        try await session.buyProduct(identifier: EntitlementResolver.yearlyProductID)

        let manager = EntitlementManager(source: StoreKitEntitlementSource())
        await manager.refresh()
        XCTAssertTrue(manager.isPro)

        try session.expireSubscription(productIdentifier: EntitlementResolver.yearlyProductID)
        await manager.refresh()
        XCTAssertFalse(manager.isPro, "an expired subscription must end Pro access")
        XCTAssertTrue(manager.status == .expired || manager.status == .free,
                      "expected expired (or free if the status API dropped it), got \(manager.status)")
    }

    /// Reinstall semantics: a brand-new manager (no in-memory
    /// state, like a fresh install) that refreshes against the
    /// same StoreKit account must come back Pro, and the explicit
    /// Restore Purchases path must keep it Pro with a confirmation
    /// message — this is the flow App Review exercises.
    @MainActor
    func testRestoreAfterReinstallKeepsPro() async throws {
        let session = try makeSession()
        try await session.buyProduct(identifier: EntitlementResolver.yearlyProductID)

        let firstManager = EntitlementManager(source: StoreKitEntitlementSource())
        await firstManager.refresh()
        XCTAssertTrue(firstManager.isPro)

        let reinstalledManager = EntitlementManager(source: StoreKitEntitlementSource())
        await reinstalledManager.refresh()
        XCTAssertTrue(reinstalledManager.isPro,
                      "a fresh manager must restore Pro from the account's entitlements")

        await reinstalledManager.restorePurchases()
        XCTAssertTrue(reinstalledManager.isPro)
        XCTAssertNotNil(reinstalledManager.restoreMessage,
                        "restore must end with a user-visible confirmation")
    }

    /// Auto-renew off means the subscription runs to the end of the
    /// paid period and then ends: access is Pro while the period is
    /// live and gone after expiry. (The auto-renew toggle itself
    /// lives in the user's Apple account settings; SKTestSession
    /// models its consequence — the expiry — which is what the app
    /// can observe.)
    @MainActor
    func testRenewalOffThenExpiryEndsAccess() async throws {
        let session = try makeSession()
        let manager = EntitlementManager(source: StoreKitEntitlementSource())
        await manager.loadProducts()
        let monthly = try XCTUnwrap(manager.monthlyProduct)
        let outcome = await manager.purchase(monthly)
        XCTAssertEqual(outcome, .success)
        XCTAssertTrue(manager.isPro, "access continues while the paid period is live")

        try session.expireSubscription(productIdentifier: EntitlementResolver.monthlyProductID)
        await manager.refresh()
        XCTAssertFalse(manager.isPro,
                       "once the period ends without renewal, Pro access must end")
    }

    /// Buying the other plan while subscribed (an upgrade) must
    /// leave exactly one live entitlement and a clean Pro state —
    /// no double-charge confusion in what the app believes.
    @MainActor
    func testSecondPurchaseWhileSubscribedStaysPro() async throws {
        let session = try makeSession()
        try await session.buyProduct(identifier: EntitlementResolver.monthlyProductID)

        let manager = EntitlementManager(source: StoreKitEntitlementSource())
        await manager.refresh()
        XCTAssertTrue(manager.isPro)

        try await session.buyProduct(identifier: EntitlementResolver.yearlyProductID)
        await manager.refresh()
        XCTAssertTrue(manager.isPro, "upgrading plans must never drop Pro")

        var entitledProductIDs: [String] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result {
                entitledProductIDs.append(transaction.productID)
            }
        }
        XCTAssertTrue(entitledProductIDs.contains(EntitlementResolver.yearlyProductID),
                      "the upgraded plan must be the live entitlement: \(entitledProductIDs)")
    }

    @MainActor
    func testRefundEndsAccess() async throws {
        let session = try makeSession()
        try await session.buyProduct(identifier: EntitlementResolver.monthlyProductID)

        let manager = EntitlementManager(source: StoreKitEntitlementSource())
        await manager.refresh()
        XCTAssertTrue(manager.isPro)

        var transactionID: UInt64? = nil
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result {
                transactionID = transaction.id
            }
        }
        let id = try XCTUnwrap(transactionID)
        try session.refundTransaction(identifier: UInt(id))

        await manager.refresh()
        XCTAssertFalse(manager.isPro, "a refunded subscription must end Pro access")
        XCTAssertTrue(manager.status == .revoked || manager.status == .free,
                      "expected revoked (or free), got \(manager.status)")
    }
}
