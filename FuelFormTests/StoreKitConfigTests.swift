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

    func testBothPlansCarryASevenDayFreeTrial() async throws {
        _ = try makeSession()
        let products = try await Product.products(
            for: [EntitlementResolver.monthlyProductID, EntitlementResolver.yearlyProductID])
        XCTAssertEqual(products.count, 2)
        for product in products {
            let intro = try XCTUnwrap(product.subscription?.introductoryOffer,
                                      "\(product.id) must carry the introductory offer")
            XCTAssertEqual(intro.paymentMode, .freeTrial, product.id)
            XCTAssertEqual(intro.subscriptionPeriod.unit, .day, product.id)
            XCTAssertEqual(intro.subscriptionPeriod.value, 7, product.id)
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
        try session.buyProduct(identifier: EntitlementResolver.yearlyProductID)

        let manager = EntitlementManager(source: StoreKitEntitlementSource())
        await manager.refresh()
        XCTAssertTrue(manager.isPro)

        try session.expireSubscription(productIdentifier: EntitlementResolver.yearlyProductID)
        await manager.refresh()
        XCTAssertFalse(manager.isPro, "an expired subscription must end Pro access")
        XCTAssertTrue(manager.status == .expired || manager.status == .free,
                      "expected expired (or free if the status API dropped it), got \(manager.status)")
    }

    @MainActor
    func testRefundEndsAccess() async throws {
        let session = try makeSession()
        try session.buyProduct(identifier: EntitlementResolver.monthlyProductID)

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
        try session.refundTransaction(identifier: id)

        await manager.refresh()
        XCTAssertFalse(manager.isPro, "a refunded subscription must end Pro access")
        XCTAssertTrue(manager.status == .revoked || manager.status == .free,
                      "expected revoked (or free), got \(manager.status)")
    }
}
