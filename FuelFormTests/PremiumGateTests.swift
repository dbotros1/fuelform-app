import XCTest
@testable import FuelForm

/// FuelForm Pro gate rules: the resolver that turns App Store
/// transaction facts into one entitlement status, the feature gate
/// on top of it, the free-tier 14-day history window, and the
/// paywall renewal copy. All pure — no StoreKit, no sandbox.
final class PremiumGateTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15T08:00Z
    private var day: TimeInterval { 86_400 }

    private func snapshot(product: String = EntitlementResolver.monthlyProductID,
                          expiresInDays: Double? = nil,
                          revokedDaysAgo: Double? = nil,
                          trial: Bool = false,
                          grace: Bool = false) -> TransactionSnapshot {
        TransactionSnapshot(
            productID: product,
            expirationDate: expiresInDays.map { now.addingTimeInterval($0 * day) },
            revocationDate: revokedDaysAgo.map { now.addingTimeInterval(-$0 * day) },
            isTrial: trial,
            isInGracePeriod: grace)
    }

    // MARK: - Resolver

    func testNoTransactionsIsFree() {
        XCTAssertEqual(EntitlementResolver.status(from: [], now: now), .free)
    }

    func testNonProProductIsIgnored() {
        let other = snapshot(product: "com.example.other", expiresInDays: 30)
        XCTAssertEqual(EntitlementResolver.status(from: [other], now: now), .free)
    }

    func testActiveMonthlyIsSubscribed() {
        let s = snapshot(expiresInDays: 20)
        guard case .subscribed(let expires) = EntitlementResolver.status(from: [s], now: now) else {
            return XCTFail("expected subscribed")
        }
        XCTAssertEqual(expires, now.addingTimeInterval(20 * day))
    }

    func testActiveYearlyIsSubscribed() {
        let s = snapshot(product: EntitlementResolver.yearlyProductID, expiresInDays: 300)
        guard case .subscribed = EntitlementResolver.status(from: [s], now: now) else {
            return XCTFail("expected subscribed")
        }
    }

    func testTrialSnapshotIsTrialWithExpiry() {
        let s = snapshot(expiresInDays: 7, trial: true)
        XCTAssertEqual(EntitlementResolver.status(from: [s], now: now),
                       .trial(expires: now.addingTimeInterval(7 * day)))
    }

    func testGracePeriodSnapshotIsGracePeriod() {
        // Grace: the paid period has technically lapsed but Apple is
        // holding access open while payment retries.
        let s = snapshot(expiresInDays: 16, grace: true)
        guard case .gracePeriod(let expires) = EntitlementResolver.status(from: [s], now: now) else {
            return XCTFail("expected gracePeriod")
        }
        XCTAssertEqual(expires, now.addingTimeInterval(16 * day))
    }

    func testExpiredSnapshotIsExpired() {
        let s = snapshot(expiresInDays: -3)
        XCTAssertEqual(EntitlementResolver.status(from: [s], now: now), .expired)
    }

    func testRevokedSnapshotIsRevoked() {
        // Revocation ends access immediately, even with time left.
        let s = snapshot(expiresInDays: 20, revokedDaysAgo: 1)
        XCTAssertEqual(EntitlementResolver.status(from: [s], now: now), .revoked)
    }

    func testRevokedBeatsExpiredWhenNothingActive() {
        let expired = snapshot(expiresInDays: -10)
        let revoked = snapshot(product: EntitlementResolver.yearlyProductID,
                               expiresInDays: 100, revokedDaysAgo: 2)
        XCTAssertEqual(EntitlementResolver.status(from: [expired, revoked], now: now), .revoked)
    }

    func testActiveBeatsRevokedAndExpired() {
        // An old revoked monthly must not mask a current yearly.
        let revoked = snapshot(expiresInDays: 20, revokedDaysAgo: 1)
        let expired = snapshot(product: EntitlementResolver.yearlyProductID, expiresInDays: -5)
        let active = snapshot(product: EntitlementResolver.yearlyProductID, expiresInDays: 200)
        guard case .subscribed = EntitlementResolver.status(
            from: [revoked, expired, active], now: now) else {
            return XCTFail("expected subscribed")
        }
    }

    func testLongestActiveWins() {
        let monthly = snapshot(expiresInDays: 10)
        let yearly = snapshot(product: EntitlementResolver.yearlyProductID, expiresInDays: 300)
        guard case .subscribed(let expires) = EntitlementResolver.status(
            from: [monthly, yearly], now: now) else {
            return XCTFail("expected subscribed")
        }
        XCTAssertEqual(expires, now.addingTimeInterval(300 * day))
    }

    func testExpiringExactlyNowIsNotActive() {
        let s = snapshot(expiresInDays: 0)
        XCTAssertEqual(EntitlementResolver.status(from: [s], now: now), .expired)
    }

    // MARK: - Gate

    func testEveryFeatureLockedForNonProStatuses() {
        for status in [EntitlementStatus.unknown, .free, .expired, .revoked] {
            for feature in ProFeature.allCases {
                XCTAssertFalse(ProGate.isUnlocked(feature, status: status),
                               "\(feature) must be locked for \(status)")
            }
        }
    }

    func testEveryFeatureUnlockedForProStatuses() {
        let proStatuses: [EntitlementStatus] = [
            .trial(expires: now.addingTimeInterval(7 * day)),
            .subscribed(expires: now.addingTimeInterval(30 * day)),
            .subscribed(expires: nil),
            .gracePeriod(expires: now.addingTimeInterval(16 * day)),
        ]
        for status in proStatuses {
            for feature in ProFeature.allCases {
                XCTAssertTrue(ProGate.isUnlocked(feature, status: status),
                              "\(feature) must be unlocked for \(status)")
            }
        }
    }

    func testIsProFlags() {
        XCTAssertFalse(EntitlementStatus.unknown.isPro)
        XCTAssertFalse(EntitlementStatus.free.isPro)
        XCTAssertFalse(EntitlementStatus.expired.isPro)
        XCTAssertFalse(EntitlementStatus.revoked.isPro)
        XCTAssertTrue(EntitlementStatus.trial(expires: now).isPro)
        XCTAssertTrue(EntitlementStatus.subscribed(expires: nil).isPro)
        XCTAssertTrue(EntitlementStatus.gracePeriod(expires: nil).isPro)
    }

    // MARK: - Free history window (14 days, today included)

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    func testHistoryCutoffIsThirteenDaysBeforeTodayStart() {
        let cutoff = ProGate.freeHistoryCutoff(now: now, calendar: utcCalendar)
        let expected = utcCalendar.date(byAdding: .day, value: -13,
                                        to: utcCalendar.startOfDay(for: now))!
        XCTAssertEqual(cutoff, expected)
    }

    func testTodayIsWithinFreeHistory() {
        XCTAssertTrue(ProGate.isWithinFreeHistory(now, now: now, calendar: utcCalendar))
    }

    func testThirteenDaysAgoIsWithinFreeHistory() {
        let date = now.addingTimeInterval(-13 * day)
        XCTAssertTrue(ProGate.isWithinFreeHistory(date, now: now, calendar: utcCalendar))
    }

    func testFourteenDaysAgoIsOutsideFreeHistory() {
        let date = now.addingTimeInterval(-14 * day)
        XCTAssertFalse(ProGate.isWithinFreeHistory(date, now: now, calendar: utcCalendar))
    }

    func testNinetyDaysAgoIsOutsideFreeHistory() {
        let date = now.addingTimeInterval(-90 * day)
        XCTAssertFalse(ProGate.isWithinFreeHistory(date, now: now, calendar: utcCalendar))
    }

    func testTimeOfDayDoesNotChangeTheWindow() {
        // Late evening "now": an entry from early morning 13 days ago
        // is still inside, because the window is day-based.
        let lateNow = utcCalendar.date(bySettingHour: 23, minute: 59, second: 0, of: now)!
        let earlyEntry = utcCalendar.date(bySettingHour: 0, minute: 1, second: 0,
                                          of: now.addingTimeInterval(-13 * day))!
        XCTAssertTrue(ProGate.isWithinFreeHistory(earlyEntry, now: lateNow, calendar: utcCalendar))
    }

    // MARK: - Renewal copy

    func testRenewalTextWithTrial() {
        let text = ProTerms.renewalText(price: "$2.99", periodLabel: "month", trialDays: 7)
        XCTAssertEqual(text, "Free for 7 days, then $2.99 per month. Renews automatically until cancelled. Cancel anytime in Settings.")
    }

    func testRenewalTextWithoutTrial() {
        let text = ProTerms.renewalText(price: "$29.99", periodLabel: "year", trialDays: nil)
        XCTAssertEqual(text, "$29.99 per year. Renews automatically until cancelled. Cancel anytime in Settings.")
    }

    func testTrialOfferLabelUsesLiveDaysThenFallsBackToCurrentTerms() {
        XCTAssertEqual(ProTerms.trialOfferLabel(trialDays: 14), "14 days free")
        XCTAssertEqual(ProTerms.trialOfferLabel(trialDays: 7), "7 days free")
        XCTAssertEqual(ProTerms.trialOfferLabel(trialDays: nil), "14 days free")
        XCTAssertEqual(ProTerms.trialOfferLabel(trialDays: 0), "14 days free")
    }

    func testPeriodLabels() {
        XCTAssertEqual(ProTerms.periodLabel(unit: "month", value: 1), "month")
        XCTAssertEqual(ProTerms.periodLabel(unit: "year", value: 1), "year")
        XCTAssertEqual(ProTerms.periodLabel(unit: "month", value: 3), "3 months")
        XCTAssertEqual(ProTerms.periodLabel(unit: "week", value: 2), "2 weeks")
    }

    func testPostOnboardingPaywallDecision() {
        XCTAssertTrue(ProGate.shouldShowPostOnboardingPaywall(isPro: false, alreadyShown: false))
        XCTAssertFalse(ProGate.shouldShowPostOnboardingPaywall(isPro: true, alreadyShown: false))
        XCTAssertFalse(ProGate.shouldShowPostOnboardingPaywall(isPro: false, alreadyShown: true))
        XCTAssertFalse(ProGate.shouldShowPostOnboardingPaywall(isPro: true, alreadyShown: true))
    }
}
