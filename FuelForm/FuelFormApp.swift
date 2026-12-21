import SwiftUI
import SwiftData
import AuthenticationServices

@main
struct FuelFormApp: App {
    let container: ModelContainer
    @StateObject private var appState = AppState.shared
    @ObservedObject private var entitlements = EntitlementManager.shared

    init() {
        // MetricKit crash/hang payloads are persisted locally for
        // the Profile Diagnostics row (see CrashDiagnostics.swift).
        CrashDiagnosticsSubscriber.register()
        // Tests start clean: an unfinished workout left by one test
        // must not reopen in the next. The restore test relaunches
        // with -keepWorkoutDraft to prove the real behavior.
        if Self.isRunningTests && !ProcessInfo.processInfo.arguments.contains("-keepWorkoutDraft") {
            LiveDraftStore.clear()
        }
        let schema = Schema([
            UserProfile.self, FoodEntry.self, WorkoutSession.self,
            ExerciseSetEntry.self, WeightEntry.self, MeasurementEntry.self,
            CustomFood.self, SavedMeal.self, Recipe.self,
            WorkoutTemplate.self, ProgressPhoto.self, WhoopDay.self,
        ])
        container = Self.makeContainer(schema: schema)
    }

    /// True when the process was launched by XCTest — either as a
    /// unit-test host (XCTest is linked into the process) or as the
    /// app under a UI test (XCTestConfigurationFilePath is present in
    /// the launched app's environment).
    nonisolated static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["__XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// True when the binary carries an embedded provisioning profile.
    /// Every signed build (device, TestFlight, App Store, Xcode run)
    /// has one. An unsigned build (CI: CODE_SIGNING_ALLOWED=NO) has
    /// none — and no entitlements either, so attempting a
    /// CloudKit-backed store there traps the process.
    static var hasEmbeddedProvisioningProfile: Bool {
        Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
    }

    /// Builds the app's ModelContainer without ever trapping.
    ///
    /// The CloudKit-backed store is attempted only outside XCTest
    /// launches. CI builds run with code signing disabled, so the app
    /// binary carries no iCloud entitlement; initializing a
    /// CloudKit-backed container there traps the process inside
    /// ModelContainer creation (a trap is not a thrown error, so
    /// `try?` cannot catch it) and the app dies before the test
    /// bundle can connect. Under XCTest an in-memory store is used
    /// instead: every launch starts from a clean, deterministic
    /// state, and no test depends on the host app's on-disk store
    /// (the audit tests wire in their own in-memory containers).
    /// The one XCTest exception is the -ffOnDiskStore launch
    /// argument (used by the check-03 proof recording): it opts the
    /// launch into the same on-disk path a normal launch takes, so
    /// a terminate-and-relaunch inside one test keeps its data —
    /// the behavior a signed build has always had.
    ///
    /// A plain local (non-CloudKit) store needs no entitlement,
    /// so an unsigned launch CAN use the on-disk local store —
    /// but only when it asks with -ffOnDiskStore. Before build 31
    /// every unsigned launch fell through to the in-memory last
    /// resort and lost everything on a kill, which is why check
    /// 3's close-and-relaunch could not be proven on the simulator
    /// at all. Making on-disk the unsigned DEFAULT was tried
    /// first and reverted the same day: the XCTest environment
    /// flag is not set inside the app process during UI tests, so
    /// the app cannot tell a UI-test launch from a normal one, and
    /// a persistent store leaked one test's profile into every
    /// later "fresh install" test in the suite (build 31 test run
    /// 80: every onboarding test failed). The opt-in keeps UI
    /// tests isolated exactly as before, while the check-03
    /// recording exercises the same on-disk configuration a
    /// signed build uses.
    ///
    /// Normal-launch fallback chain: CloudKit → on-disk local →
    /// in-memory, so a store problem degrades persistence instead of
    /// crashing the app at launch.
    private static func makeContainer(schema: Schema) -> ModelContainer {
        let onDiskStoreRequested = ProcessInfo.processInfo.arguments.contains("-ffOnDiskStore")
        if isRunningTests && !onDiskStoreRequested {
            let memoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            if let c = try? ModelContainer(for: schema, configurations: [memoryConfig]) {
                return c
            }
        } else if hasEmbeddedProvisioningProfile {
            let cloudConfig = ModelConfiguration(
                schema: schema,
                cloudKitDatabase: .private("iCloud.com.fuelform.app"))
            if let c = try? ModelContainer(for: schema, configurations: [cloudConfig]) {
                return c
            }
            // Fall back to local-only storage (e.g. CloudKit unavailable).
            let localConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            if let c = try? ModelContainer(for: schema, configurations: [localConfig]) {
                return c
            }
        }
        if !hasEmbeddedProvisioningProfile && onDiskStoreRequested {
            // The -ffOnDiskStore seam on an unsigned launch: there
            // is no CloudKit entitlement to trap on, and a plain
            // local store needs none, so take the on-disk store.
            // This is what lets the check-03 recording keep its
            // data across a terminate-and-relaunch (build 31) —
            // the same local configuration the signed fallback
            // above uses when CloudKit is unavailable.
            let localConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            if let c = try? ModelContainer(for: schema, configurations: [localConfig]) {
                return c
            }
        }
        // Last resort: an in-memory container has no file or CloudKit
        // dependency, so creating one cannot fail for a valid schema.
        // The app launches fully functional; data just does not
        // persist for this run.
        let memoryConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try! ModelContainer(for: schema, configurations: [memoryConfig])
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .preferredColorScheme(nil)
                .sheet(isPresented: $entitlements.paywallPresented) {
                    PaywallView()
                }
                .task { await bootstrap() }
        }
        .modelContainer(container)
    }

    @MainActor
    private func bootstrap() async {
        // Resolve FuelForm Pro status (and start the transaction
        // listener) before the first refresh reads it. Under XCTest
        // this resolves to the test persona instead of StoreKit.
        EntitlementManager.shared.start()
        let context = container.mainContext
        appState.modelContext = context
        if (try? context.fetch(FetchDescriptor<UserProfile>()))?.first == nil {
            context.insert(UserProfile())
            try? context.save()
        }
        // The insert above can create a duplicate: on a
        // CloudKit-backed store, a launch that happens before the
        // sync import of the existing profile lands sees an empty
        // fetch and adds a fresh default profile next to the real
        // one. Collapse any duplicates before anything reads a
        // profile, so the stray can never be mistaken for the user
        // (the Dec 13, 2026 sign-in gate failure).
        UserProfile.repairDuplicates(context: context)
        SeedData.seedTemplatesIfNeeded(context: context)
        if ProcessInfo.processInfo.arguments.contains("-seedHistory") {
            SeedData.seedHistory(context: context)
            // Screenshot mode (App Store listing captures only): the
            // seeded persona's today gets a fixed, typical WHOOP burn
            // of about 3,100 kcal, so the Today shot always shows a
            // deficit instead of whatever the seeded random day gives.
            if ProcessInfo.processInfo.arguments.contains("-ffScreenshotMode") {
                let today = Calendar.current.startOfDay(for: Date())
                let days = (try? context.fetch(FetchDescriptor<WhoopDay>())) ?? []
                days.first { Calendar.current.isDate($0.dayStart, inSameDayAs: today) }?
                    .kilojoules = 12_970
                try? context.save()
            }
            if let p = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first {
                p.onboardingComplete = true
                p.healthPromptShown = true
                try? context.save()
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-seedNoHealth") {
            // Persona: user who declines Apple Health. The permission
            // sheet is suppressed and authorization is never requested,
            // so every HealthKit value reads as empty — the app must
            // still fully work (manual logs, WHOOP, estimates).
            if let p = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first {
                p.healthPromptShown = true
                try? context.save()
            }
        }
        // Under XCTest the app binary has no HealthKit entitlement
        // (CI builds are unsigned), so HealthKit work is skipped
        // entirely: every HealthKit value reads as empty, which is
        // exactly the state the test personas are designed against.
        if !Self.isRunningTests {
            await appState.health.refreshToday()
            await appState.importHealthWorkouts()
            await appState.syncWhoop()
            await appState.refreshWhoopConnectionFlag()
        }
    }
}

struct RootView: View {
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    /// An unfinished workout from before the app closed opens the
    /// Workouts tab on launch, where it reopens as it was left.
    @State private var selectedTab = LiveDraftStore.load() != nil ? 2 : 0
    @State private var showHealthPrompt = false

    /// The gate must judge the same profile every other screen
    /// uses, and a completed profile always outranks a stray
    /// incomplete one: this view used to read an unsorted
    /// profiles.first, which is how a sign-in could drop a fully
    /// set-up user back into onboarding on a default profile while
    /// his real profile, targets, and logs sat untouched beside it.
    private var profile: UserProfile? { UserProfile.canonical(from: profiles) }

    var body: some View {
        Group {
            if let profile, profile.onboardingComplete, !appState.showingFreshOnboarding {
                mainTabs(profile: profile)
            } else {
                OnboardingView()
            }
        }
        .sheet(isPresented: $showHealthPrompt) {
            HealthPermissionView { }
                .interactiveDismissDisabled(true)
        }
        .ffUpdateCheck()
        .onChange(of: profile?.onboardingComplete) { _, done in
            if done == true, let p = profile, !p.healthPromptShown {
                p.healthPromptShown = true
                try? context.save()
                showHealthPrompt = true
            }
        }
        // Safety net behind every screen's write-through save:
        // when the app leaves the foreground, persist whatever the
        // main context is still holding, so no edit made anywhere
        // can be lost to a termination — or reconciled away by a
        // store sync — while it sits unsaved.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                try? context.save()
            }
            // Returning from another app, or relaunching after a
            // force-quit, must refresh Health / Watch / WHOOP.
            // Sign-in is stored on the profile and is never cleared
            // just because the app left the foreground.
            if phase == .active {
                Task { await appState.resumeFromBackground() }
                // Re-read FuelForm Pro on every return to the app,
                // so a purchase, renewal, or refund that landed
                // while the app was away is reflected right away.
                Task { await EntitlementManager.shared.refresh() }
            }
        }
        .task { await confirmAppleSignInIfNeeded() }
    }

    /// If Sign in with Apple was revoked in iOS Settings, drop only
    /// the account label. Logs and targets stay. A missing network
    /// or a still-authorized credential leaves the user signed in.
    @MainActor
    private func confirmAppleSignInIfNeeded() async {
        guard let profile, profile.accountKind == "apple",
              let userID = profile.accountAppleUserID, !userID.isEmpty else { return }
        let state: ASAuthorizationAppleIDProvider.CredentialState = await withCheckedContinuation { continuation in
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: userID) { state, _ in
                continuation.resume(returning: state)
            }
        }
        if state == .revoked {
            profile.accountKind = nil
            profile.accountEmail = nil
            profile.accountAppleUserID = nil
            try? context.save()
        }
    }

    private func mainTabs(profile: UserProfile) -> some View {
        // Four tabs, one job each: Today is the day at a glance and
        // the one place with the quick-log (+) button; Food holds
        // every way to log food and the day's meals; Workouts holds
        // every way to train; Profile is settings. The + used to
        // float over every tab and offered only food, even on
        // workout screens (owner's report, Dec 6, 2026); the
        // separate Log tab repeated the Food actions.
        TabView(selection: $selectedTab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "flame.fill") }
                .tag(0)
            NutritionView()
                .tabItem { Label("Food", systemImage: "fork.knife") }
                .tag(1)
            WorkoutsView()
                .tabItem { Label("Workouts", systemImage: "dumbbell.fill") }
                .tag(2)
            ProfileView()
                .tabItem { Label("Profile", systemImage: "person.crop.circle.fill") }
                .tag(3)
        }
        .tint(Color.ffAccent)
        .onReceive(NotificationCenter.default.publisher(for: WorkoutStartRequest.notification)) { _ in
            selectedTab = 2
        }
    }
}
