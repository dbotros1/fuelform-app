import XCTest
import SwiftData
@testable import FuelForm

/// Verifies durable persistence for TestFlight / App Store device builds,
/// sign-in & onboarding survival across relaunches, CRUD deletions staying
/// deleted after relaunch, and immediate toast feedback.
final class PersistenceAndCrudTests: XCTestCase {

    private func fullSchema() -> Schema {
        Schema([
            UserProfile.self, FoodEntry.self, WorkoutSession.self,
            ExerciseSetEntry.self, WeightEntry.self, MeasurementEntry.self,
            CustomFood.self, SavedMeal.self, Recipe.self,
            WorkoutTemplate.self, ProgressPhoto.self, WhoopDay.self,
        ])
    }

    func testTestFlightAndAppStoreDeviceNeverUsesInMemoryStore() {
        // TestFlight and App Store builds strip embedded.mobileprovision.
        // Real device builds must ALWAYS persist durably on disk.
        let strategy = FuelFormApp.containerStrategy(
            isSimulator: false,
            isRunningTests: false,
            hasEmbeddedProvisioningProfile: false,
            onDiskStoreRequested: false
        )
        XCTAssertEqual(strategy, .cloudKitThenLocalOnDisk)

        // Signed Xcode / Ad Hoc device builds also use durable storage.
        let devStrategy = FuelFormApp.containerStrategy(
            isSimulator: false,
            isRunningTests: false,
            hasEmbeddedProvisioningProfile: true,
            onDiskStoreRequested: false
        )
        XCTAssertEqual(devStrategy, .cloudKitThenLocalOnDisk)
    }

    func testSimulatorTestsStayIsolatedUnlessOnDiskRequested() {
        XCTAssertEqual(
            FuelFormApp.containerStrategy(
                isSimulator: true,
                isRunningTests: true,
                hasEmbeddedProvisioningProfile: false,
                onDiskStoreRequested: false
            ),
            .inMemory
        )
        XCTAssertEqual(
            FuelFormApp.containerStrategy(
                isSimulator: true,
                isRunningTests: false,
                hasEmbeddedProvisioningProfile: false,
                onDiskStoreRequested: true
            ),
            .localOnDisk
        )
    }

    @MainActor
    func testSignInAndOnboardingPersistAcrossSimulatedRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-signin-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        let schema = fullSchema()
        let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)

        // Launch 1: complete onboarding, enter body stats, sign in with Apple.
        do {
            let container = try ModelContainer(for: schema, configurations: [config])
            let ctx = container.mainContext
            let profile = UserProfile()
            profile.age = 34
            profile.sexRaw = SexType.male.rawValue
            profile.heightCm = 180.34
            profile.goalRaw = GoalType.lose.rawValue
            profile.onboardingComplete = true
            profile.healthPromptShown = true
            profile.accountKind = "apple"
            profile.accountEmail = "danny@example.com"
            profile.accountAppleUserID = "001234.abcdef.5678"
            ctx.insert(profile)

            let weight = WeightEntry()
            weight.weightKg = 86.2
            ctx.insert(weight)
            try ctx.save()
        }

        // Launch 2: brand-new container on the same disk URL.
        let relaunched = try ModelContainer(for: schema, configurations: [config])
        let readCtx = relaunched.mainContext
        let profiles = try readCtx.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)]))
        let canonical = try XCTUnwrap(UserProfile.canonical(from: profiles))
        XCTAssertTrue(canonical.onboardingComplete)
        XCTAssertEqual(canonical.age, 34)
        XCTAssertEqual(canonical.heightCm, 180.34, accuracy: 0.01)
        XCTAssertEqual(canonical.goal, .lose)
        XCTAssertEqual(canonical.accountKind, "apple")
        XCTAssertEqual(canonical.accountEmail, "danny@example.com")
        XCTAssertEqual(canonical.accountAppleUserID, "001234.abcdef.5678")

        let weights = try readCtx.fetch(FetchDescriptor<WeightEntry>())
        XCTAssertEqual(weights.count, 1)
        XCTAssertEqual(weights.first?.weightKg ?? 0, 86.2, accuracy: 0.01)
    }

    @MainActor
    func testCrudDeletesPersistAcrossSimulatedRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-crud-delete-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appendingPathComponent("store.sqlite")
        let schema = fullSchema()
        let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)

        // Launch 1: create one of each user-deletable record, then delete them.
        do {
            let container = try ModelContainer(for: schema, configurations: [config])
            let ctx = container.mainContext

            let food = FoodEntry(); food.name = "Chicken"; food.calories = 300
            let water = FoodEntry(); water.name = "Water"; water.setNutrients(NutrientSet(waterML: 250))
            let workout = WorkoutSession(); workout.title = "Push Day"
            let setEntry = ExerciseSetEntry(); setEntry.exerciseName = "Bench"; setEntry.reps = 8; setEntry.session = workout
            let weight = WeightEntry(); weight.weightKg = 84
            let measurement = MeasurementEntry(); measurement.kind = "waist"; measurement.valueCm = 82
            let photo = ProgressPhoto(); photo.imageData = Data([0x01, 0x02, 0x03])

            ctx.insert(food)
            ctx.insert(water)
            ctx.insert(workout)
            ctx.insert(setEntry)
            ctx.insert(weight)
            ctx.insert(measurement)
            ctx.insert(photo)
            try ctx.save()

            ctx.delete(food)
            ctx.delete(water)
            ctx.delete(workout)
            ctx.delete(weight)
            ctx.delete(measurement)
            ctx.delete(photo)
            try ctx.save()
        }

        // Launch 2: verify every deleted record stayed deleted.
        let relaunched = try ModelContainer(for: schema, configurations: [config])
        let readCtx = relaunched.mainContext
        XCTAssertEqual(try readCtx.fetch(FetchDescriptor<FoodEntry>()).count, 0)
        XCTAssertEqual(try readCtx.fetch(FetchDescriptor<WorkoutSession>()).count, 0)
        XCTAssertEqual(try readCtx.fetch(FetchDescriptor<ExerciseSetEntry>()).count, 0)
        XCTAssertEqual(try readCtx.fetch(FetchDescriptor<WeightEntry>()).count, 0)
        XCTAssertEqual(try readCtx.fetch(FetchDescriptor<MeasurementEntry>()).count, 0)
        XCTAssertEqual(try readCtx.fetch(FetchDescriptor<ProgressPhoto>()).count, 0)
    }

    @MainActor
    func testToastSetsAndReplacesFeedbackMessage() {
        let state = AppState.shared
        state.showToast("Workout saved")
        XCTAssertEqual(state.toast?.text, "Workout saved")
        XCTAssertEqual(state.toast?.isError, false)

        state.showToast("WHOOP sync failed", isError: true)
        XCTAssertEqual(state.toast?.text, "WHOOP sync failed")
        XCTAssertEqual(state.toast?.isError, true)
    }
}
