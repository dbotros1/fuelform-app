import XCTest
import HealthKit
@testable import FuelForm

/// A35: account deletion removes the HealthKit samples FuelForm
/// wrote. That deletion is only as good as the write registry, so
/// the registry's bookkeeping is pinned here: registration,
/// de-duplication, malformed-entry tolerance, and removal. The
/// HealthKit calls themselves need a device and stay untested, the
/// same seam the audit accepted for DeleteAccountView.
final class HealthWriteRegistryTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "HealthWriteRegistryTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testRegisterAndEntriesRoundTrip() {
        let workoutUUID = UUID()
        let foodUUID = UUID()
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: workoutUUID, defaults: defaults)
        HealthWriteRegistry.register(
            typeIdentifier: HKQuantityTypeIdentifier.dietaryEnergyConsumed.rawValue,
            uuid: foodUUID, defaults: defaults)

        let entries = HealthWriteRegistry.entries(defaults: defaults)
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.contains {
            $0.typeIdentifier == HealthWriteRegistry.workoutIdentifier && $0.uuid == workoutUUID
        })
        XCTAssertTrue(entries.contains {
            $0.typeIdentifier == HKQuantityTypeIdentifier.dietaryEnergyConsumed.rawValue
                && $0.uuid == foodUUID
        })
    }

    func testRegisterDeduplicates() {
        let uuid = UUID()
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: uuid, defaults: defaults)
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: uuid, defaults: defaults)
        XCTAssertEqual(HealthWriteRegistry.entries(defaults: defaults).count, 1)
    }

    func testEntriesSkipsMalformedStoredValues() {
        defaults.set(["no-separator", "workout|not-a-uuid", "|"],
                     forKey: "ff.health.writtenSamples")
        XCTAssertTrue(HealthWriteRegistry.entries(defaults: defaults).isEmpty)

        let uuid = UUID()
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: uuid, defaults: defaults)
        let entries = HealthWriteRegistry.entries(defaults: defaults)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.uuid, uuid)
    }

    func testRemoveDropsOnlyTheGivenUUIDs() {
        let keep = UUID()
        let drop = UUID()
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: keep, defaults: defaults)
        HealthWriteRegistry.register(
            typeIdentifier: HKQuantityTypeIdentifier.dietaryWater.rawValue,
            uuid: drop, defaults: defaults)

        HealthWriteRegistry.remove(uuids: [drop], defaults: defaults)

        let entries = HealthWriteRegistry.entries(defaults: defaults)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.uuid, keep)
    }

    func testRemoveWithEmptySetIsNoOp() {
        let uuid = UUID()
        HealthWriteRegistry.register(
            typeIdentifier: HealthWriteRegistry.workoutIdentifier,
            uuid: uuid, defaults: defaults)
        HealthWriteRegistry.remove(uuids: [], defaults: defaults)
        XCTAssertEqual(HealthWriteRegistry.entries(defaults: defaults).count, 1)
    }

    func testWorkoutIdentifierIsStable() {
        // DeleteAccountView and the registry share this string; if it
        // ever changed, previously registered workouts would become
        // undeletable.
        XCTAssertEqual(HealthWriteRegistry.workoutIdentifier, "workout")
    }
}
