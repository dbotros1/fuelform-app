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

    nonisolated static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["__XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static var hasEmbeddedProvisioningProfile: Bool {
        Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
    }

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
            if let p = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first {
                p.healthPromptShown = true
                try? context.save()
            }
        }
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                try? context.save()
            }
        }
    }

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
