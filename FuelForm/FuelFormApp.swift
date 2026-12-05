import SwiftUI
import SwiftData

@main
struct FuelFormApp: App {
    let container: ModelContainer
    @StateObject private var appState = AppState.shared
    @ObservedObject private var entitlements = EntitlementManager.shared

    init() {
        // MetricKit crash/hang payloads are persisted locally for
        // the Profile Diagnostics row (see CrashDiagnostics.swift).
        CrashDiagnosticsSubscriber.register()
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
    ///
    /// Normal-launch fallback chain: CloudKit → on-disk local →
    /// in-memory, so a store problem degrades persistence instead of
    /// crashing the app at launch.
    private static func makeContainer(schema: Schema) -> ModelContainer {
        if isRunningTests {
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
        SeedData.seedTemplatesIfNeeded(context: context)
        if ProcessInfo.processInfo.arguments.contains("-seedHistory") {
            SeedData.seedHistory(context: context)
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
        }
    }
}

struct RootView: View {
    @Query private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    @State private var selectedTab = 0
    @State private var showQuickLog = false
    @State private var showHealthPrompt = false

    private var profile: UserProfile? { profiles.first }

    var body: some View {
        Group {
            if let profile, profile.onboardingComplete {
                mainTabs(profile: profile)
            } else {
                OnboardingView()
            }
        }
        .sheet(isPresented: $showHealthPrompt, onDismiss: showPostOnboardingPaywallIfNeeded) {
            HealthPermissionView { }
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
        }
    }

    /// The paywall is offered once, right after onboarding, when the
    /// Health prompt closes — the first moment the user has targets
    /// and can judge what Pro adds. It is never auto-shown again;
    /// after this it appears only when the user taps a Pro feature
    /// or the Pro row in Profile. The flag is set even for Pro users
    /// so a later lapse does not resurrect the onboarding offer.
    private func showPostOnboardingPaywallIfNeeded() {
        let key = "ff.paywall.postOnboardingShown"
        let defaults = UserDefaults.standard
        let alreadyShown = defaults.bool(forKey: key)
        defaults.set(true, forKey: key)
        if ProGate.shouldShowPostOnboardingPaywall(
            isPro: EntitlementManager.shared.isPro, alreadyShown: alreadyShown) {
            Analytics.track(.paywallViewed(source: "onboarding"))
            EntitlementManager.shared.presentPaywall()
        }
    }

    private func mainTabs(profile: UserProfile) -> some View {
        ZStack(alignment: .bottomTrailing) {
            TabView(selection: $selectedTab) {
                TodayView()
                    .tabItem { Label("Today", systemImage: "flame.fill") }
                    .tag(0)
                LogView()
                    .tabItem { Label("Log", systemImage: "plus.circle.fill") }
                    .tag(1)
                WorkoutsView()
                    .tabItem { Label("Workouts", systemImage: "dumbbell.fill") }
                    .tag(2)
                NutritionView()
                    .tabItem { Label("Nutrition", systemImage: "fork.knife") }
                    .tag(3)
                ProfileView()
                    .tabItem { Label("Profile", systemImage: "person.crop.circle.fill") }
                    .tag(4)
            }
            .tint(Color.ffAccent)

            Button {
                Haptics.tap()
                showQuickLog = true
            } label: {
                Image(systemName: "plus")
                    .font(.ff(.title2, weight: .bold))
                    .foregroundStyle(Color.black)
                    .frame(width: 56, height: 56)
                    .background(Color.ffAccent)
                    .clipShape(Circle())
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            }
            .padding(.trailing, 20)
            .padding(.bottom, 76)
            .accessibilityLabel("Quick log")
        }
        .sheet(isPresented: $showQuickLog) {
            QuickLogSheet()
                .presentationDetents([.medium, .large])
        }
    }
}
