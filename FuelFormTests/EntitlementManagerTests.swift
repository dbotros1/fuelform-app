import XCTest
@testable import FuelForm

/// EntitlementManager state handling against a fake snapshot source:
/// refresh maps snapshots through the resolver, and the updates
/// stream moves the status live (renewal, expiry, revocation)
/// without any StoreKit involvement.
final class EntitlementManagerTests: XCTestCase {

    /// In-memory EntitlementSource. `set` swaps the current snapshots
    /// and pushes them to any live updates subscriber, the way a
    /// Transaction.updates event would.
    private final class FakeSource: EntitlementSource, @unchecked Sendable {
        private let lock = NSLock()
        private var snapshots: [TransactionSnapshot]
        private var continuations: [UUID: AsyncStream<[TransactionSnapshot]>.Continuation] = [:]

        init(_ snapshots: [TransactionSnapshot] = []) {
            self.snapshots = snapshots
        }

        func set(_ newSnapshots: [TransactionSnapshot]) {
            lock.lock()
            snapshots = newSnapshots
            let targets = Array(continuations.values)
            lock.unlock()
            for continuation in targets { continuation.yield(newSnapshots) }
        }

        func currentSnapshots() async -> [TransactionSnapshot] {
            lockedSnapshots()
        }

        /// The locked read, in a synchronous helper: NSLock must
        /// not be locked or unlocked from an async context, so the
        /// async protocol requirement above forwards here. The
        /// lock protects exactly the same `snapshots` read as
        /// before.
        private func lockedSnapshots() -> [TransactionSnapshot] {
            lock.lock()
            defer { lock.unlock() }
            return snapshots
        }

        func snapshotUpdates() -> AsyncStream<[TransactionSnapshot]> {
            AsyncStream { continuation in
                let id = UUID()
                lock.lock()
                continuations[id] = continuation
                lock.unlock()
                continuation.onTermination = { [weak self] _ in
                    guard let self else { return }
                    self.lock.lock()
                    self.continuations[id] = nil
                    self.lock.unlock()
                }
            }
        }
    }

    private func activeMonthly(trial: Bool = false) -> TransactionSnapshot {
        TransactionSnapshot(
            productID: EntitlementResolver.monthlyProductID,
            expirationDate: Date().addingTimeInterval(20 * 86_400),
            isTrial: trial)
    }

    @MainActor
    func testRefreshWithNoSnapshotsIsFree() async {
        let manager = EntitlementManager(source: FakeSource())
        await manager.refresh()
        XCTAssertEqual(manager.status, .free)
        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(manager.isUnlocked(.whoop))
    }

    @MainActor
    func testRefreshWithActiveSnapshotIsSubscribed() async {
        let manager = EntitlementManager(source: FakeSource([activeMonthly()]))
        await manager.refresh()
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(manager.isUnlocked(.csvExport))
        guard case .subscribed = manager.status else {
            return XCTFail("expected subscribed, got \(manager.status)")
        }
    }

    @MainActor
    func testRefreshWithTrialSnapshotIsTrial() async {
        let manager = EntitlementManager(source: FakeSource([activeMonthly(trial: true)]))
        await manager.refresh()
        guard case .trial = manager.status else {
            return XCTFail("expected trial, got \(manager.status)")
        }
        XCTAssertTrue(manager.isPro)
    }

    @MainActor
    func testStatusStartsUnknownBeforeRefresh() {
        let manager = EntitlementManager(source: FakeSource([activeMonthly()]))
        XCTAssertEqual(manager.status, .unknown)
        XCTAssertFalse(manager.isPro, "unknown must not unlock Pro before the first refresh")
    }

    @MainActor
    func testUpdatesStreamMovesStatusLive() async {
        let source = FakeSource()
        let manager = EntitlementManager(source: source)
        await manager.refresh()
        XCTAssertEqual(manager.status, .free)

        manager.beginUpdatesListener()
        // Let the listener subscribe before emitting.
        try? await Task.sleep(nanoseconds: 100_000_000)

        source.set([activeMonthly()])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(manager.isPro, "renewal/purchase update should unlock Pro")

        // Revocation lands while the app runs: access ends.
        var revoked = activeMonthly()
        revoked.revocationDate = Date()
        source.set([revoked])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(manager.status, .revoked)
        XCTAssertFalse(manager.isPro)
    }

    @MainActor
    func testExpiryUpdateLocksFeaturesAgain() async {
        let source = FakeSource([activeMonthly()])
        let manager = EntitlementManager(source: source)
        await manager.refresh()
        XCTAssertTrue(manager.isUnlocked(.weeklyReport))

        manager.beginUpdatesListener()
        try? await Task.sleep(nanoseconds: 100_000_000)

        var expired = activeMonthly()
        expired.expirationDate = Date().addingTimeInterval(-3_600)
        source.set([expired])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(manager.status, .expired)
        XCTAssertFalse(manager.isUnlocked(.weeklyReport))
    }

    @MainActor
    func testBeginUpdatesListenerIsIdempotent() async {
        let manager = EntitlementManager(source: FakeSource())
        manager.beginUpdatesListener()
        manager.beginUpdatesListener()
        await manager.refresh()
        XCTAssertEqual(manager.status, .free)
    }
}
