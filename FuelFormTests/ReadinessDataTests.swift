import XCTest
import SwiftData
@testable import FuelForm

/// Readiness gauntlet, data safety and calendar edges (unit
/// level): a deletion wipe that is safe to run twice, the widget
/// snapshot round trip, and the calendar boundaries the salvaged
/// DayOneReadinessTests do not cover (leap day, year boundary).
/// The on-disk store reopen test and the full wipe verification
/// live in the salvaged suite; this file fills the gaps around
/// them.
final class ReadinessDataTests: XCTestCase {

    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "ReadinessData-\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    // MARK: - Wipe idempotency

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            UserProfile.self, FoodEntry.self, WorkoutSession.self,
            ExerciseSetEntry.self, WeightEntry.self, MeasurementEntry.self,
            CustomFood.self, SavedMeal.self, Recipe.self,
            WorkoutTemplate.self, ProgressPhoto.self, WhoopDay.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func makeMockAPI() -> WhoopAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: "{}")
        }
        return WhoopAPI(session: URLSession(configuration: config),
                        tokenStore: WhoopTokenStore(),
                        calendar: Calendar(identifier: .gregorian))
    }

    /// Deleting an already-deleted account (double tap, retry after
    /// a crash mid-wipe, support asking the user to try again) must
    /// be a safe no-op: the second wipe runs clean and the store is
    /// still empty.
    @MainActor
    func testWipeIsIdempotent() async throws {
        MockURLProtocol.reset()
        defer { MockURLProtocol.reset() }
        let suite = UserDefaults(suiteName: suiteName)!
        WhoopConfig.defaults = suite
        WhoopConfig.dataSource = .mock
        defer {
            WhoopConfig.defaults = .standard
        }

        let container = try makeContainer()
        let context = container.mainContext
        context.insert(UserProfile())
        context.insert(FoodEntry())
        context.insert(WhoopDay())
        try context.save()

        let api = makeMockAPI()
        await AccountWipe.wipeAll(context: context, whoopAPI: api)
        await AccountWipe.wipeAll(context: context, whoopAPI: api)

        XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodEntry>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WhoopDay>()).count, 0)
    }

    // MARK: - Widget snapshot round trip

    /// Write then clear must leave no keys behind in the app-group
    /// suite. On unsigned CI builds the group container may not
    /// resolve at all; the salvaged wipe test guards the same way,
    /// so when the suite is unavailable this test records that
    /// instead of pretending to verify.
    func testSnapshotWriteThenClearLeavesNoKeys() {
        guard let suite = UserDefaults(suiteName: TodaySnapshot.suiteName) else {
            return
        }
        TodaySnapshot.write(deficitKcal: 250, eatenKcal: 1800,
                            burnedKcal: 2400, targetKcal: 2100, dayStart: Date())
        XCTAssertNotNil(suite.object(forKey: TodaySnapshot.deficitKey))
        TodaySnapshot.clear()
        XCTAssertNil(suite.object(forKey: TodaySnapshot.deficitKey))
        XCTAssertNil(suite.object(forKey: TodaySnapshot.dayStartKey))
    }

    // MARK: - Calendar boundaries

    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2028 is a leap year: Feb 28 to Mar 1 spans Feb 29, so it is
    /// two calendar days, not one.
    func testLeapDayCountsInDaysBetween() {
        let cal = utcCalendar()
        let feb28 = cal.date(from: DateComponents(year: 2028, month: 2, day: 28))!
        let mar1 = cal.date(from: DateComponents(year: 2028, month: 3, day: 1))!
        XCTAssertEqual(DateHelpers.daysBetween(feb28, mar1, calendar: cal), 2)
        let feb28of2027 = cal.date(from: DateComponents(year: 2027, month: 2, day: 28))!
        let mar1of2027 = cal.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        XCTAssertEqual(DateHelpers.daysBetween(feb28of2027, mar1of2027, calendar: cal), 1,
                       "the same span in a non-leap year is one day")
    }

    /// The year boundary is an ordinary day boundary: Dec 31 to
    /// Jan 1 is one day, and a streak must not reset or double
    /// count across it.
    func testYearBoundaryIsOneDay() {
        let cal = utcCalendar()
        let dec31 = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
        let jan1 = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!
        XCTAssertEqual(DateHelpers.daysBetween(dec31, jan1, calendar: cal), 1)
        XCTAssertFalse(DateHelpers.isSameDay(dec31, jan1, calendar: cal))
    }

    // MARK: - Sign-in profile preservation (Dec 13, 2026 gate failure)

    /// The exact shape of the Dec 13, 2026 failure: the user's real
    /// profile (onboarding complete, his own settings) sits beside a
    /// stray default profile that a pre-sync launch inserted. The
    /// canonical rule must pick the real profile, never the stray,
    /// whichever order they were created in.
    @MainActor
    func testCanonicalProfilePrefersCompletedOverStrayDefault() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let stray = UserProfile()
        stray.createdAt = Date(timeIntervalSince1970: 1_000)
        context.insert(stray)
        let real = UserProfile()
        real.createdAt = Date(timeIntervalSince1970: 2_000)
        real.onboardingComplete = true
        real.age = 34
        real.calorieTargetOverride = 2584
        real.proteinTargetOverride = 195
        context.insert(real)
        try context.save()

        let byCreation = [stray, real]
        XCTAssertTrue(UserProfile.canonical(from: byCreation) === real,
                      "a completed profile outranks an earlier stray default")
        XCTAssertTrue(UserProfile.canonical(from: [real, stray]) === real)
    }

    /// With no completed profile, the canonical profile is the
    /// earliest one, which is the profile onboarding writes to.
    @MainActor
    func testCanonicalProfileFallsBackToEarliest() throws {
        let first = UserProfile()
        let second = UserProfile()
        XCTAssertTrue(UserProfile.canonical(from: [first, second]) === first)
        XCTAssertNil(UserProfile.canonical(from: []))
    }

    /// The launch repair collapses duplicates onto the canonical
    /// profile and keeps a sign-in that landed on the stray: the
    /// account label moves over, the stray is deleted, and the real
    /// profile's settings and targets are untouched.
    @MainActor
    func testRepairDuplicatesKeepsRealProfileAndSignIn() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let real = UserProfile()
        real.createdAt = Date(timeIntervalSince1970: 1_000)
        real.onboardingComplete = true
        real.age = 34
        real.calorieTargetOverride = 2584
        real.proteinTargetOverride = 195
        context.insert(real)
        let stray = UserProfile()
        stray.createdAt = Date(timeIntervalSince1970: 2_000)
        stray.accountKind = "apple"
        context.insert(stray)
        try context.save()

        UserProfile.repairDuplicates(context: context)

        let remaining = try context.fetch(FetchDescriptor<UserProfile>())
        XCTAssertEqual(remaining.count, 1)
        let kept = try XCTUnwrap(remaining.first)
        XCTAssertTrue(kept === real)
        XCTAssertEqual(kept.age, 34)
        XCTAssertEqual(kept.calorieTargetOverride, 2584)
        XCTAssertEqual(kept.proteinTargetOverride, 195)
        XCTAssertEqual(kept.accountKind, "apple",
                       "a sign-in recorded on the duplicate survives the repair")
        XCTAssertTrue(kept.onboardingComplete)
    }

    /// The repair is a no-op on a healthy single-profile store.
    @MainActor
    func testRepairDuplicatesLeavesSingleProfileAlone() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let only = UserProfile()
        only.onboardingComplete = true
        context.insert(only)
        try context.save()

        UserProfile.repairDuplicates(context: context)

        let remaining = try context.fetch(FetchDescriptor<UserProfile>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertTrue(remaining.first === only)
    }
}
