import XCTest
import SwiftData
@testable import FuelForm

/// Day-one readiness coverage (Dec 2, 2026): the conditions a real
/// user's first week throws at the app that the feature-focused
/// suites do not — DST and time-zone boundaries, a WHOOP sync that
/// dies halfway and must leave no trace, food lookups with the
/// network down, drafts that survive a kill, an on-disk store that
/// survives a relaunch, a deletion wipe that leaves nothing behind,
/// and the bundled legal documents App Review reads.

private func nyCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York")!
    return calendar
}

private func utcCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

private func utc(_ iso: String) -> Date {
    WhoopDateParser.date(from: iso)!
}

// MARK: - DST, time zones, midnight

final class DayBoundaryTests: XCTestCase {

    func testSpringForwardDayIs23HoursLong() {
        let cal = nyCalendar()
        let mar8 = cal.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let mar9 = cal.date(from: DateComponents(year: 2026, month: 3, day: 9))!
        XCTAssertEqual(mar9.timeIntervalSince(mar8), 23 * 3600, accuracy: 1,
                       "the spring-forward calendar day must be 23 absolute hours")
        XCTAssertEqual(DateHelpers.daysBetween(mar8, mar9, calendar: cal), 1,
                       "and still exactly one calendar day")
    }

    func testFallBackDayIs25HoursLong() {
        let cal = nyCalendar()
        let nov1 = cal.date(from: DateComponents(year: 2026, month: 11, day: 1))!
        let nov2 = cal.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        XCTAssertEqual(nov2.timeIntervalSince(nov1), 25 * 3600, accuracy: 1,
                       "the fall-back calendar day must be 25 absolute hours")
    }

    func testDaysBetweenAcrossFallBack() {
        let cal = nyCalendar()
        let nov1Noon = cal.date(from: DateComponents(
            year: 2026, month: 11, day: 1, hour: 12))!
        let nov2Noon = cal.date(from: DateComponents(
            year: 2026, month: 11, day: 2, hour: 12))!
        XCTAssertEqual(DateHelpers.daysBetween(nov1Noon, nov2Noon, calendar: cal), 1)
        XCTAssertEqual(DateHelpers.daysBetween(nov2Noon, nov1Noon, calendar: cal), -1)
    }

    func testTimezoneChangeMovesTheDayBoundary() {
        // 2026-09-03T02:30Z is Sep 3 in UTC but still Sep 2 in
        // New York: the same instant belongs to different days
        // depending on the calendar's time zone, which is exactly
        // what happens when a user flies across zones.
        let instant = utc("2026-09-03T02:30:00Z")
        XCTAssertEqual(DateHelpers.startOfDay(instant, calendar: utcCalendar()),
                       utc("2026-09-03T00:00:00Z"))
        XCTAssertEqual(DateHelpers.startOfDay(instant, calendar: nyCalendar()),
                       utc("2026-09-02T04:00:00Z"))
        XCTAssertTrue(DateHelpers.isSameDay(instant, utc("2026-09-02T12:00:00Z"),
                                            calendar: nyCalendar()))
        XCTAssertFalse(DateHelpers.isSameDay(instant, utc("2026-09-02T12:00:00Z"),
                                             calendar: utcCalendar()))
    }

    func testMidnightRolloverSplitsDays() {
        let cal = nyCalendar()
        let beforeMidnight = utc("2026-09-03T03:59:59Z") // Sep 2, 23:59:59 EDT
        let atMidnight = utc("2026-09-03T04:00:00Z")     // Sep 3, 00:00:00 EDT
        XCTAssertFalse(DateHelpers.isSameDay(beforeMidnight, atMidnight, calendar: cal))
        XCTAssertEqual(DateHelpers.daysBetween(beforeMidnight, atMidnight, calendar: cal), 1)
        XCTAssertTrue(DateHelpers.isSameDay(atMidnight, atMidnight.addingTimeInterval(3600),
                                            calendar: cal),
                      "the hour after midnight is the new day, not the old one")
    }
}

// MARK: - WHOOP sync under failure, end to end

final class WhoopSyncResilienceTests: XCTestCase {

    private var suiteName: String!
    private var testDefaults: UserDefaults!
    private var tokenStore: WhoopTokenStore!

    override func setUp() {
        super.setUp()
        suiteName = "WhoopSyncResilience-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
        WhoopConfig.defaults = testDefaults
        WhoopConfig.dataSource = .mock
        tokenStore = WhoopTokenStore()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        testDefaults.removePersistentDomain(forName: suiteName)
        WhoopConfig.defaults = .standard
        super.tearDown()
    }

    private static let emptyPage = #"{ "records": [], "next_token": null }"#

    private static let cyclePage1 = #"""
    { "records": [
      { "id": 938274, "user_id": 12345,
        "created_at": "2026-09-03T04:31:12.123Z",
        "updated_at": "2026-09-03T12:00:00.000Z",
        "start": "2026-09-03T04:31:12.123Z",
        "end": "2026-09-04T04:29:55.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 14.2, "kilojoules": 10460.0,
                   "average_heart_rate": 118, "max_heart_rate": 178 } }
    ], "next_token": "page2" }
    """#

    private static let cyclePage2 = #"""
    { "records": [
      { "id": 938275, "user_id": 12345,
        "created_at": "2026-09-04T04:30:01.000Z",
        "updated_at": "2026-09-04T12:00:00.000Z",
        "start": "2026-09-04T04:30:01.000Z",
        "end": "2026-09-05T04:28:10.000Z",
        "timezone_offset": "-04:00",
        "score_state": "SCORED",
        "score": { "strain": 11.0, "kilojoules": 9200.0,
                   "average_heart_rate": 109, "max_heart_rate": 165 } }
    ], "next_token": null }
    """#

    private final class FlagBox { var failSecondPage = true }

    private func makeAPI(calendar: Calendar) -> WhoopAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return WhoopAPI(session: URLSession(configuration: config),
                        tokenStore: tokenStore, calendar: calendar)
    }

    private func installHandler(flag: FlagBox) {
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                if query.contains("nextToken=page2") {
                    if flag.failSecondPage {
                        return MockURLProtocol.response(request, status: 500, json: "{}")
                    }
                    return MockURLProtocol.response(request, json: Self.cyclePage2)
                }
                return MockURLProtocol.response(request, json: Self.cyclePage1)
            }
            return MockURLProtocol.response(request, json: Self.emptyPage)
        }
    }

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

    /// Signal loss halfway through pagination: the fetch is atomic,
    /// so the store must be exactly as it was; the retry then lands
    /// both days, and a third sync changes nothing (no duplicates).
    @MainActor
    func testMidPaginationFailureLeavesStoreUntouchedThenRetryDedupes() async throws {
        await tokenStore.save(accessToken: "seed-access",
                              refreshToken: "seed-refresh",
                              expiry: Date().addingTimeInterval(3600))
        let flag = FlagBox()
        installHandler(flag: flag)
        let api = makeAPI(calendar: utcCalendar())

        let container = try makeContainer()
        let context = container.mainContext
        let previous = AppState.shared.modelContext
        AppState.shared.modelContext = context
        defer { AppState.shared.modelContext = previous }

        await AppState.shared.syncWhoop(days: 30, api: api)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WhoopDay>()).count, 0,
                       "a sync that fails mid-pagination must store nothing")
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).count, 0)

        flag.failSecondPage = false
        await AppState.shared.syncWhoop(days: 30, api: api)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WhoopDay>()).count, 2,
                       "the retry must land both paginated days")

        await AppState.shared.syncWhoop(days: 30, api: api)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WhoopDay>()).count, 2,
                       "re-syncing the same days must upsert, never duplicate")
    }

    /// A cycle that starts at 00:30 local on the spring-forward day
    /// belongs to that local day, bucketed by the API's calendar.
    func testFetchDaysBucketsCycleOnSpringForwardDay() async throws {
        await tokenStore.save(accessToken: "seed-access",
                              refreshToken: "seed-refresh",
                              expiry: Date().addingTimeInterval(3600))
        MockURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/developer/v2/cycle") {
                return MockURLProtocol.response(request, json: #"""
                { "records": [
                  { "id": 938300, "user_id": 12345,
                    "created_at": "2026-03-08T05:31:00.000Z",
                    "updated_at": "2026-03-08T12:00:00.000Z",
                    "start": "2026-03-08T05:30:00.000Z",
                    "end": "2026-03-09T04:30:00.000Z",
                    "timezone_offset": "-05:00",
                    "score_state": "SCORED",
                    "score": { "strain": 10.0, "kilojoules": 9000.0,
                               "average_heart_rate": 110, "max_heart_rate": 160 } }
                ], "next_token": null }
                """#)
            }
            return MockURLProtocol.response(request, json: Self.emptyPage)
        }
        let cal = nyCalendar()
        let api = makeAPI(calendar: cal)
        let bundles = try await api.fetchDays(start: utc("2026-03-08T05:00:00Z"),
                                              end: utc("2026-03-09T05:00:00Z"))
        XCTAssertEqual(bundles.count, 1)
        let mar8 = cal.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        XCTAssertTrue(cal.isDate(bundles[0].date, inSameDayAs: mar8),
                      "the 00:30 EST cycle belongs to March 8 local, got \(bundles[0].date)")
    }
}

// MARK: - Food lookup with the network down

final class FoodLookupFailureTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        FoodAPI.session = .shared
        super.tearDown()
    }

    private func useMockSession() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        FoodAPI.session = URLSession(configuration: config)
    }

    /// Airplane mode: both providers unreachable. Search must throw
    /// (the search UI answers a throw with its manual-entry path) —
    /// never return fabricated results and never hang.
    func testSearchThrowsWhenBothProvidersAreDown() async {
        useMockSession()
        MockURLProtocol.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }
        do {
            let results = try await FoodAPI.search(query: "apple")
            XCTFail("search must throw when both providers fail, got \(results.count) results")
        } catch {
            // Any error is the contract: the UI falls back to manual entry.
        }
    }

    /// One provider down: the other's results still come back.
    func testSearchReturnsOtherProviderWhenOneIsDown() async throws {
        useMockSession()
        MockURLProtocol.handler = { request in
            let host = request.url?.host ?? ""
            if host.contains("usda.gov") {
                throw URLError(.notConnectedToInternet)
            }
            return MockURLProtocol.response(request, json: #"""
            { "products": [
              { "product_name": "Mock Apple Sauce", "code": "1234567890123",
                "nutriments": { "energy-kcal_100g": 68, "proteins_100g": 0.3,
                                "carbohydrates_100g": 17, "fat_100g": 0.1 } }
            ] }
            """#)
        }
        let results = try await FoodAPI.search(query: "apple sauce")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.name, "Mock Apple Sauce")
    }
}

// MARK: - Input abuse: parsers and nutrient math

final class InputAbuseTests: XCTestCase {

    /// In many locales "1,5" means one and a half — but in this
    /// parser the comma is a list separator, so the text reads as
    /// two chunks: "1" (no food, dropped) and "5 kg" (an unknown
    /// food named Kg, quantity 5, zero nutrients — never invented
    /// numbers, never a crash).
    func testCommaDecimalParsesByTheListRule() {
        let items = FoodParser.parse("1,5 kg")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name, "Kg")
        XCTAssertEqual(items.first?.quantity, 5)
        XCTAssertEqual(items.first?.confidence, 0)
        XCTAssertEqual(items.first?.nutrients.calories, 0)
    }

    /// Emoji wrapped around real food: the food is still found; the
    /// leading emoji blocks the quantity scan, so the quantity
    /// falls back to 1 rather than absorbing the "2".
    func testEmojiAroundFoodStillFindsTheFood() throws {
        let items = FoodParser.parse("🍕 2 eggs 🍕")
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.name, "Egg")
        XCTAssertEqual(item.nutrients.calories, 70, accuracy: 0.001)
    }

    /// A billion eggs: the quantity clamps at 999 instead of
    /// storing an absurd count.
    func testBillionQuantityClamps() throws {
        let items = FoodParser.parse("1000000000 eggs")
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.quantity, 999)
        XCTAssertEqual(item.nutrients.calories, 69_930, accuracy: 0.001)
        XCTAssertTrue(item.nutrients.calories.isFinite)
    }

    /// Zero is a legal parse: one item, zero of everything.
    func testZeroQuantityParsesToZero() {
        let items = FoodParser.parse("0 eggs")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.quantity, 0)
        XCTAssertEqual(items.first?.nutrients.calories, 0)
    }

    /// A 500-character food name is stored whole (title-cased),
    /// flagged unknown with zero nutrients — no truncation, no crash.
    func testFiveHundredCharacterNameIsKeptAndFlaggedUnknown() {
        let name = String(repeating: "a", count: 500)
        let items = FoodParser.parse(name)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name.count, 500)
        XCTAssertEqual(items.first?.confidence, 0)
        XCTAssertEqual(items.first?.nutrients.calories, 0)
    }

    /// Nutrient scaling abuse: negative or NaN gram amounts clamp
    /// to zero; a billion grams stays finite arithmetic.
    func testNutrientScalingClampsNegativeAndNaN() {
        let per100 = NutrientSet(calories: 200, protein: 10, carbs: 20, fat: 5)
        XCTAssertEqual(FoodAPI.nutrients(per100g: per100, grams: -50).calories, 0)
        XCTAssertEqual(FoodAPI.nutrients(per100g: per100, grams: .nan).calories, 0)
        let huge = FoodAPI.nutrients(per100g: per100, grams: 1e9)
        XCTAssertTrue(huge.calories.isFinite)
        XCTAssertEqual(huge.calories, 200 * 1e7, accuracy: 1)
    }
}

// MARK: - Persistence across relaunch

final class PersistenceTests: XCTestCase {

    private func fullSchema() -> Schema {
        Schema([
            UserProfile.self, FoodEntry.self, WorkoutSession.self,
            ExerciseSetEntry.self, WeightEntry.self, MeasurementEntry.self,
            CustomFood.self, SavedMeal.self, Recipe.self,
            WorkoutTemplate.self, ProgressPhoto.self, WhoopDay.self,
        ])
    }

    /// The store one launch writes must reopen under a brand-new
    /// container with identical counts — the unit-level stand-in
    /// for "my data survived the update / relaunch".
    @MainActor
    func testOnDiskStoreReopensWithIdenticalCounts() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        let schema = fullSchema()
        let config = ModelConfiguration(schema: schema, url: storeURL)

        let first = try ModelContainer(for: schema, configurations: [config])
        let writeContext = first.mainContext
        let profile = UserProfile(); writeContext.insert(profile)
        for index in 0..<3 {
            let entry = FoodEntry()
            entry.name = "Persisted \(index)"
            writeContext.insert(entry)
        }
        let day = WhoopDay(); writeContext.insert(day)
        try writeContext.save()

        let second = try ModelContainer(for: schema, configurations: [config])
        let readContext = second.mainContext
        XCTAssertEqual(try readContext.fetch(FetchDescriptor<UserProfile>()).count, 1)
        XCTAssertEqual(try readContext.fetch(FetchDescriptor<FoodEntry>()).count, 3)
        XCTAssertEqual(try readContext.fetch(FetchDescriptor<WhoopDay>()).count, 1)
        XCTAssertEqual(try readContext.fetch(FetchDescriptor<FoodEntry>())
            .map { $0.name }.sorted(),
                       ["Persisted 0", "Persisted 1", "Persisted 2"])
    }

    /// The editor screens (Goals, Burn settings, Reminders) write
    /// straight into the profile and now save on every change; this
    /// is the unit-level stand-in for "my edit survived": write the
    /// fields those screens own exactly the way they write them —
    /// mutate, then save — reopen the store under a new container,
    /// and read the values back.
    @MainActor
    func testEditorProfileWritesPersistAcrossReopen() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-editor-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        let schema = fullSchema()
        let config = ModelConfiguration(schema: schema, url: storeURL)

        let first = try ModelContainer(for: schema, configurations: [config])
        let writeContext = first.mainContext
        let profile = UserProfile(); writeContext.insert(profile)
        // GoalsEditorView's fields.
        profile.age = 41
        profile.sexRaw = SexType.female.rawValue
        profile.heightCm = 165
        profile.activityRaw = ActivityLevel.active.rawValue
        profile.goalRaw = GoalType.gain.rawValue
        profile.rateKgPerWeek = 0.25
        profile.unitRaw = WeightUnit.kg.rawValue
        profile.calorieTargetOverride = 2800
        profile.proteinTargetOverride = 150
        profile.adaptiveEnabled = false
        // BurnSettingsView's fields.
        profile.burnSourceModeRaw = BurnSourceMode.whoop.rawValue
        profile.conservativeEnabled = true
        profile.conservativePercent = 80
        // RemindersView's fields.
        profile.dailyReminderEnabled = true
        profile.dailyReminderHour = 7
        profile.dailyReminderMinute = 30
        profile.weeklyReportReminderEnabled = true
        try writeContext.save()

        let second = try ModelContainer(for: schema, configurations: [config])
        let read = try XCTUnwrap(try second.mainContext
            .fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(read.age, 41)
        XCTAssertEqual(read.sex, .female)
        XCTAssertEqual(read.heightCm, 165, accuracy: 0.0001)
        XCTAssertEqual(read.activity, .active)
        XCTAssertEqual(read.goal, .gain)
        XCTAssertEqual(read.rateKgPerWeek, 0.25, accuracy: 0.0001)
        XCTAssertEqual(read.unit, .kg)
        XCTAssertEqual(read.calorieTargetOverride, 2800)
        XCTAssertEqual(read.proteinTargetOverride, 150)
        XCTAssertFalse(read.adaptiveEnabled)
        XCTAssertEqual(read.burnSourceModeRaw, BurnSourceMode.whoop.rawValue)
        XCTAssertTrue(read.conservativeEnabled)
        XCTAssertEqual(read.conservativePercent, 80, accuracy: 0.0001)
        XCTAssertTrue(read.dailyReminderEnabled)
        XCTAssertEqual(read.dailyReminderHour, 7)
        XCTAssertEqual(read.dailyReminderMinute, 30)
        XCTAssertTrue(read.weeklyReportReminderEnabled)
    }

    /// A saved meal remembers the meal it was captured from, so
    /// re-logging files it under that meal; a meal saved before the
    /// field existed keeps the historical behavior (lunch).
    @MainActor
    func testSavedMealMealRawPersistsAcrossReopen() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-meal-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        let schema = fullSchema()
        let config = ModelConfiguration(schema: schema, url: storeURL)

        let first = try ModelContainer(for: schema, configurations: [config])
        let writeContext = first.mainContext
        let captured = SavedMeal()
        captured.name = "Usual breakfast"
        captured.mealRaw = MealType.breakfast.rawValue
        writeContext.insert(captured)
        let legacy = SavedMeal()
        legacy.name = "Old saved meal"
        writeContext.insert(legacy)
        try writeContext.save()

        let second = try ModelContainer(for: schema, configurations: [config])
        let meals = try second.mainContext.fetch(FetchDescriptor<SavedMeal>())
        XCTAssertEqual(meals.first { $0.name == "Usual breakfast" }?.meal, .breakfast)
        XCTAssertEqual(meals.first { $0.name == "Old saved meal" }?.meal, .lunch)
    }
}

// MARK: - Account deletion wipe

final class AccountWipeTests: XCTestCase {

    private var suiteName: String!
    private var testDefaults: UserDefaults!
    private var tokenStore: WhoopTokenStore!

    override func setUp() {
        super.setUp()
        suiteName = "AccountWipe-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
        WhoopConfig.defaults = testDefaults
        WhoopConfig.dataSource = .mock
        tokenStore = WhoopTokenStore()
        MockURLProtocol.reset()
    }

    override func tearDown() {
        MockURLProtocol.reset()
        WhoopConfig.defaults = .standard
        testDefaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    @MainActor
    func testWipeLeavesNothingBehind() async throws {
        let schema = Schema([
            UserProfile.self, FoodEntry.self, WorkoutSession.self,
            ExerciseSetEntry.self, WeightEntry.self, MeasurementEntry.self,
            CustomFood.self, SavedMeal.self, Recipe.self,
            WorkoutTemplate.self, ProgressPhoto.self, WhoopDay.self,
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext

        // One row of every entity the wipe is responsible for.
        context.insert(UserProfile())
        context.insert(FoodEntry())
        context.insert(WorkoutSession())
        context.insert(ExerciseSetEntry())
        context.insert(WeightEntry())
        context.insert(MeasurementEntry())
        context.insert(CustomFood())
        context.insert(SavedMeal())
        context.insert(Recipe())
        context.insert(WorkoutTemplate())
        context.insert(ProgressPhoto())
        context.insert(WhoopDay())
        try context.save()

        // WHOOP tokens, preference flags, widget snapshot.
        await tokenStore.save(accessToken: "wipe-access",
                              refreshToken: "wipe-refresh",
                              expiry: Date().addingTimeInterval(3600))
        let standard = UserDefaults.standard
        standard.set(true, forKey: "ff.health.requested")
        standard.set("mock", forKey: "ff.whoop.dataSource")
        standard.set(true, forKey: "ff.paywall.postOnboardingShown")
        TodaySnapshot.write(deficitKcal: 100, eatenKcal: 500,
                            burnedKcal: 2000, targetKcal: 2100, dayStart: Date())

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockURLProtocol.self]
        MockURLProtocol.handler = { request in
            MockURLProtocol.response(request, json: "{}")
        }
        let api = WhoopAPI(session: URLSession(configuration: sessionConfig),
                           tokenStore: tokenStore, calendar: utcCalendar())

        await AccountWipe.wipeAll(context: context, whoopAPI: api)

        XCTAssertEqual(try context.fetch(FetchDescriptor<UserProfile>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodEntry>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseSetEntry>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WeightEntry>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<MeasurementEntry>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<CustomFood>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SavedMeal>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Recipe>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutTemplate>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ProgressPhoto>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WhoopDay>()).count, 0)

        let access = await tokenStore.loadAccessToken()
        XCTAssertNil(access, "WHOOP access token must be gone")
        let refresh = await tokenStore.loadRefreshToken()
        XCTAssertNil(refresh, "WHOOP refresh token must be gone")

        XCTAssertNil(standard.object(forKey: "ff.health.requested"))
        XCTAssertNil(standard.object(forKey: "ff.whoop.dataSource"))
        XCTAssertNil(standard.object(forKey: "ff.paywall.postOnboardingShown"))
        if let suite = UserDefaults(suiteName: TodaySnapshot.suiteName) {
            XCTAssertNil(suite.object(forKey: TodaySnapshot.deficitKey),
                         "the widget snapshot must be removed")
            XCTAssertNil(suite.object(forKey: TodaySnapshot.dayStartKey))
        }
    }
}

// MARK: - Crash log store

final class CrashLogStoreTests: XCTestCase {

    func testSaveCountAndRemoveAll() {
        let before = CrashLogStore.count
        let url = CrashLogStore.save(payloadData: Data(#"{"test":true}"#.utf8))
        XCTAssertNotNil(url)
        XCTAssertEqual(CrashLogStore.count, before + 1)
        XCTAssertTrue(CrashLogStore.savedPayloadURLs().contains { $0.lastPathComponent.hasPrefix("diagnostic-") })
        CrashLogStore.removeAll()
        XCTAssertEqual(CrashLogStore.count, 0)
    }
}

// MARK: - Bundled legal documents

final class LegalDocumentTests: XCTestCase {

    func testPrivacyPolicyShipsInTheBundle() {
        let text = LegalDocument.privacyPolicy.text
        XCTAssertNotNil(text, "PrivacyPolicy.md must be a bundled app resource")
        XCTAssertTrue(text?.contains("FuelForm has no server of its own") == true)
    }

    func testTermsShipInTheBundle() {
        let text = LegalDocument.termsOfUse.text
        XCTAssertNotNil(text, "TermsOfUse.md must be a bundled app resource")
        XCTAssertTrue(text?.contains("$5.99 per month") == true)
        XCTAssertTrue(text?.contains("14-day free trial") == true)
    }

    /// Build 31 (audit check 14): the support email must be
    /// readable as text in the Terms of Use contact area, not
    /// hidden behind the Contact support link.
    func testTermsShowSupportEmailAsText() {
        let text = LegalDocument.termsOfUse.text
        XCTAssertTrue(text?.contains("daniel.samir1@gmail.com") == true,
                      "Terms of Use must print the support email in its Contact section")
        XCTAssertEqual(SupportContact.email, "daniel.samir1@gmail.com")
    }

    /// The in-app copies must never carry draft markers or
    /// fill-in-later placeholders — App Review reads these screens.
    func testBundledLegalTextHasNoPlaceholders() {
        for document in LegalDocument.allCases {
            let text = document.text ?? ""
            for marker in ["NEEDS-FROM-DANNY", "TODO", "TBD", "Lorem", "DRAFT"] {
                XCTAssertFalse(text.contains(marker),
                               "\(document.title) must not contain '\(marker)'")
            }
        }
    }
}
