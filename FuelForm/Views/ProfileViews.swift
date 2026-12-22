import SwiftUI
import SwiftData
import Charts
import AuthenticationServices
import PhotosUI

/// Build-flavor gate for developer features. The WHOOP data-source
/// toggle is visible only in DEBUG or TestFlight builds (sandbox
/// receipt), and even then only after tapping the version row five
/// times. App Store release builds can never show it, and their data
/// source defaults to Live.
enum DeveloperGate {
    static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }
}

/// A Profile row for a Pro feature. Pro users get the normal
/// navigation link; free users get the same row with a Pro badge,
/// and tapping it presents the paywall instead of navigating. The
/// destination screens also lock themselves (ProLockView), so the
/// gate does not depend on this row alone.
struct ProNavRow<Destination: View>: View {
    let title: String
    let systemImage: String
    let feature: ProFeature
    @ViewBuilder var destination: () -> Destination
    @ObservedObject private var entitlements = EntitlementManager.shared

    var body: some View {
        if entitlements.isUnlocked(feature) {
            NavigationLink { destination() } label: {
                Label(title, systemImage: systemImage)
            }
        } else {
            Button {
                Analytics.track(.paywallViewed(source: Self.paywallSource(for: feature)))
                entitlements.presentPaywall()
            } label: {
                HStack {
                    Label(title, systemImage: systemImage)
                        .foregroundStyle(Color.ffTextPrimary)
                    Spacer()
                    Text("Pro")
                        .font(.ff(.footnote, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.ffAccent)
                        .clipShape(Capsule())
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// Analytics source token for this row's feature. The taxonomy
    /// has a fixed token vocabulary; features without their own
    /// token count as Profile entry points, since the row lives in
    /// Profile.
    private static func paywallSource(for feature: ProFeature) -> String {
        switch feature {
        case .whoop: return "whoop"
        case .insights: return "insights"
        case .weeklyReport: return "weeklyReport"
        case .csvExport: return "export"
        case .unlimitedHistory: return "history"
        case .trueDeficit, .adaptiveTargets, .realityCheck: return "profile"
        }
    }
}

struct ProfileView: View {
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    /// Icon column in the Apple Health row; scales with Dynamic
    /// Type (A29) so the symbol grows with the text beside it.
    @ScaledMetric(relativeTo: .body) private var rowIconWidth: CGFloat = 24
    @State private var versionTaps = 0
    @State private var showDeveloper = false
    @State private var showingHealthPermission = false
    @State private var signInError: String? = nil
    @ObservedObject private var entitlements = EntitlementManager.shared

    /// Sign-in labels this profile, so it must be the same
    /// canonical profile RootView gates on: signing in attaches the
    /// account to the existing profile and its data, and to nothing
    /// else. It never touches onboardingComplete, targets, or logs.
    private var profile: UserProfile? { UserProfile.canonical(from: profiles) }

    var body: some View {
        NavigationStack {
            List {
                if let profile {
                    Section("Account") {
                        accountRows(profile: profile)
                    }
                    Section("FuelForm Pro") {
                        proRows()
                    }
                    Section("Goals") {
                        NavigationLink { GoalsEditorView(profile: profile) } label: {
                            Label("Goal and targets", systemImage: "target")
                        }
                    }
                    Section("Connections") {
                        ProNavRow(title: "WHOOP",
                                  systemImage: "waveform.path.ecg",
                                  feature: .whoop) { WhoopConnectView(profile: profile) }
                        // The HealthKit re-request path: the
                        // onboarding permission screen promises
                        // "connect later in Settings", and this row
                        // is that path inside the app — it presents
                        // the same permission view (plain explanation
                        // plus the request), never an error code.
                        Button {
                            showingHealthPermission = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "heart.fill")
                                    .font(.ff(.subheadline, weight: .semibold))
                                    .foregroundStyle(Color.ffAccent)
                                    .frame(width: rowIconWidth)
                                    .accessibilityHidden(true)
                                Text("Apple Health")
                                    .font(.ff(.callout))
                                    .foregroundStyle(Color.ffTextPrimary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.ff(.footnote, weight: .semibold))
                                    .foregroundStyle(Color.ffTextSecondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("profile.appleHealthRow")
                    }
                    Section("More") {
                        NavigationLink { RemindersView(profile: profile) } label: {
                            Label("Reminders", systemImage: "bell.fill")
                        }
                        ProNavRow(title: "Burn source and conservative mode",
                                  systemImage: "flame.fill",
                                  feature: .trueDeficit) { BurnSettingsView(profile: profile) }
                        ProNavRow(title: "Export CSV",
                                  systemImage: "square.and.arrow.up.fill",
                                  feature: .csvExport) { ExportView() }
                        NavigationLink { DeleteAccountView() } label: {
                            Label("Delete account and data", systemImage: "trash.fill")
                                .foregroundStyle(Color.ffWarning)
                        }
                    }
                    if DeveloperGate.isTestBuild && showDeveloper {
                        Section("Developer") {
                            NavigationLink { DeveloperView(profile: profile) } label: {
                                Label("Data source and debug", systemImage: "hammer.fill")
                            }
                        }
                    }
                    Section("About") {
                        NavigationLink { LegalDocumentView(document: .privacyPolicy) } label: {
                            Label("Privacy Policy", systemImage: "hand.raised.fill")
                        }
                        .accessibilityIdentifier("profile.privacyRow")
                        NavigationLink { LegalDocumentView(document: .termsOfUse) } label: {
                            Label("Terms of Use", systemImage: "doc.text.fill")
                        }
                        .accessibilityIdentifier("profile.termsRow")
                        NavigationLink { DiagnosticsView() } label: {
                            Label("Diagnostics", systemImage: "waveform.path.ecg.rectangle.fill")
                        }
                        .accessibilityIdentifier("profile.diagnosticsRow")
                        NavigationLink { HelpFeedbackView() } label: {
                            Label("Help and Feedback", systemImage: "questionmark.circle.fill")
                        }
                        .accessibilityIdentifier("profile.helpRow")
                        Text(LegalNotices.medicalDisclaimer)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                            .accessibilityIdentifier("profile.medicalDisclaimer")
                        Text(LegalNotices.nonAffiliation)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                            .accessibilityIdentifier("profile.nonAffiliation")
                    }
                    Section {
                        Button {
                            versionTaps += 1
                            if versionTaps >= 5 && DeveloperGate.isTestBuild {
                                showDeveloper = true
                            }
                        } label: {
                            HStack {
                                Text("FuelForm")
                                Spacer()
                                // The full version with build,
                                // read from the bundle — the exact
                                // same `versionSummary` string Help
                                // shows, e.g. "1.0 (31)".
                                Text(BugReport.currentContext().versionSummary)
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("FuelForm version \(BugReport.currentContext().versionSummary)")
                    }
                }
            }
            .navigationTitle("Profile")
            .task {
                if entitlements.products.isEmpty {
                    await entitlements.loadProducts()
                }
            }
            .sheet(isPresented: $showingHealthPermission) {
                HealthPermissionView { }
                    .interactiveDismissDisabled(true)
            }
        }
    }

    @ViewBuilder
    private func proRows() -> some View {
        if entitlements.isPro {
            Label("FuelForm Pro is active", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.ffAccent)
            if case .trial(let expires) = entitlements.status {
                Text("Free trial. Renews on \(expires.formatted(date: .abbreviated, time: .omitted)) unless cancelled.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            if case .gracePeriod = entitlements.status {
                Text("There is a problem with your payment method. Update it in your Apple account settings to keep Pro.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffWarning)
            }
            Link(destination: URL(string: "https://apps.apple.com/account/subscriptions")!) {
                Label("Manage subscription", systemImage: "gearshape.fill")
            }
        } else {
            Button {
                Analytics.track(.paywallViewed(source: "profile"))
                entitlements.presentPaywall()
            } label: {
                HStack {
                    Label("See FuelForm Pro plans", systemImage: "flame.fill")
                        .foregroundStyle(Color.ffTextPrimary)
                    Spacer()
                    Text(entitlements.trialOfferLabel)
                        .font(.ff(.footnote, weight: .semibold))
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            .buttonStyle(.plain)
            if case .expired = entitlements.status {
                Text("Your subscription has ended. Renew to turn Pro features back on.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            if case .revoked = entitlements.status {
                Text("Your subscription was refunded, so Pro features are off.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
            }
        }
    }

    @ViewBuilder
    private func accountRows(profile: UserProfile) -> some View {
        if let kind = profile.accountKind {
            HStack {
                Text(kind == "apple" ? "Signed in with Apple" : "Email profile")
                Spacer()
                Text(profile.accountEmail ?? "")
                    .foregroundStyle(Color.ffTextSecondary)
            }
            Button("Sign out") {
                profile.accountKind = nil
                profile.accountEmail = nil
                profile.accountAppleUserID = nil
                try? context.save()
                Haptics.tap()
                AppState.shared.showToast("Signed out")
            }
        } else {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email]
            } onCompletion: { result in
                switch result {
                case .success(let auth):
                    guard let credential = auth.credential as? ASAuthorizationAppleIDCredential else {
                        signInError = "Sign in with Apple did not finish. Try again."
                        return
                    }
                    signInError = nil
                    profile.accountKind = "apple"
                    profile.accountAppleUserID = credential.user
                    // Apple sends email only on the first authorization.
                    // A later sign-in with a nil email must not wipe
                    // the address already stored on this profile.
                    if let email = credential.email, !email.isEmpty {
                        profile.accountEmail = email
                    }
                    try? context.save()
                    Haptics.success()
                    AppState.shared.showToast("Signed in with Apple")
                case .failure:
                    signInError = "Sign in with Apple did not finish. Nothing was changed — try again."
                }
            }
            .signInWithAppleButtonStyle(.white)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            NavigationLink { EmailSignInView(profile: profile) } label: {
                Text("Use email instead")
            }
            Text("Your logs stay on this device and in your iCloud.")
                .font(.ff(.footnote))
                .foregroundStyle(Color.ffTextSecondary)
            if let signInError {
                Text(signInError)
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffWarning)
            }
        }
    }
}

struct EmailSignInView: View {
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var email = ""
    @State private var saveError: String? = nil

    var body: some View {
        Form {
            Section("Email") {
                TextField("you@example.com", text: $email)
                    .accessibilityLabel("Email address")
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
            if let saveError {
                Section {
                    Text(saveError).foregroundStyle(Color.ffWarning)
                }
            }
            Section {
                FFPrimaryButton(title: "Save email profile") {
                    guard email.contains("@"), email.contains(".") else {
                        saveError = "Enter a valid email address, for example you@example.com."
                        return
                    }
                    saveError = nil
                    profile.accountKind = "email"
                    profile.accountEmail = email
                    try? context.save()
                    Haptics.success()
                    AppState.shared.showToast("Email profile saved")
                    dismiss()
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Email profile")
    }
}

// MARK: - Goals

struct GoalsEditorView: View {
    @Bindable var profile: UserProfile
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var entitlements = EntitlementManager.shared
    @Query(sort: \WeightEntry.date, order: .reverse) private var weights: [WeightEntry]
    /// target is nil when there is not enough data to suggest one:
    /// then only the explanation shows, with no button to set it.
    @State private var suggestion: (target: Double?, explanation: String)? = nil
    /// Numeric entry field widths; they scale with Dynamic Type
    /// (A29) so digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var heightFieldWidth: CGFloat = 80
    @ScaledMetric(relativeTo: .body) private var rateFieldWidth: CGFloat = 70
    @ScaledMetric(relativeTo: .body) private var overrideFieldWidth: CGFloat = 90

    private var currentWeightKg: Double { weights.first?.weightKg ?? 80 }

    /// Height in whole inches for the feet-and-inches picker,
    /// clamped to the picker's 4 ft to 8 ft range.
    private var heightInchesBinding: Binding<Int> {
        Binding(
            get: { min(96, max(48, Int((profile.heightCm / 2.54).rounded()))) },
            set: { profile.heightCm = Double($0) * 2.54 }
        )
    }

    /// Set when the typed pace is faster than the safe maximum for
    /// this body weight: says which pace the targets use instead.
    private var cappedPaceText: String? {
        let requested = abs(profile.rateKgPerWeek)
        let maxKg = NutritionMath.maxRateKgPerWeek(goal: profile.goal, weightKg: currentWeightKg)
        guard requested > maxKg + 0.001 else { return nil }
        let shown = WeightUnit.display(fromKg: maxKg, unit: profile.unit).ffOneDecimal
        let unitName = profile.unit == .lb ? "lb" : "kg"
        let share = profile.goal == .lose ? "1 percent" : "half a percent"
        return "Targets use \(shown) \(unitName) per week, about \(share) of your body weight, the upper end of a pace that protects muscle."
    }

    /// One plain line on how each goal's targets are set. General
    /// guidance, not medical advice.
    private var goalGuidance: String {
        let floor = NutritionMath.calorieFloor(sex: profile.sex).ffRounded
        switch profile.goal {
        case .lose:
            return "Losing up to 1 percent of body weight a week, with high protein and regular strength training, helps keep muscle while fat comes off. Calories never go below \(floor)."
        case .gain:
            return "A small surplus, gaining up to half a percent of body weight a week, builds muscle while keeping fat gain small. Pair it with strength training that gets gradually harder."
        case .recomp:
            return "Recomposition eats about 10 percent below maintenance with high protein and strength training that gets gradually harder, to lose fat and build muscle slowly at the same time. Calories never go below \(floor)."
        case .maintain:
            return "Eating at maintenance with steady protein holds your weight while strength training keeps or builds muscle."
        }
    }

    private var targets: AppState.Targets {
        appState.targets(profile: profile, currentWeightKg: currentWeightKg)
    }

    var body: some View {
        Form {
            Section("About you") {
                Stepper(value: $profile.age, in: 13...100) { Text("Age \(profile.age)") }
                Picker("Sex", selection: $profile.sexRaw) {
                    Text("Male").tag(SexType.male.rawValue)
                    Text("Female").tag(SexType.female.rawValue)
                }
                // Height follows the unit preference like weight:
                // feet and inches for a pounds user, centimeters
                // for a kilograms user. Stored in cm either way.
                if profile.unit == .lb {
                    Picker("Height", selection: heightInchesBinding) {
                        ForEach(48...96, id: \.self) { inches in
                            Text("\(inches / 12) ft \(inches % 12) in").tag(inches)
                        }
                    }
                } else {
                    HStack {
                        Text("Height (cm)")
                        Spacer()
                        TextField("178", value: $profile.heightCm, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: heightFieldWidth)
                    }
                }
                Picker("Activity", selection: $profile.activityRaw) {
                    ForEach(ActivityLevel.allCases, id: \.rawValue) { level in
                        Text(level.displayName).tag(level.rawValue)
                    }
                }
                Text(profile.activity.detail)
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            Section("Goal") {
                Picker("Goal", selection: $profile.goalRaw) {
                    ForEach(GoalType.allCases, id: \.rawValue) { g in
                        Text(g.displayName).tag(g.rawValue)
                    }
                }
                // Only losing and gaining have a pace; maintain and
                // recomp targets do not move with one.
                if profile.goal == .lose || profile.goal == .gain {
                    HStack {
                        // The rate is stored in kg per week but
                        // shown and typed in the user's own unit,
                        // like every other weight in the app.
                        Text("Rate (\(profile.unit == .lb ? "lb" : "kg")/week)")
                        Spacer()
                        TextField("0.5", value: Binding(
                            get: {
                                // Rounded to two decimals so a
                                // pounds user sees 1.1, not the raw
                                // conversion of the stored kg value.
                                (WeightUnit.display(fromKg: abs(profile.rateKgPerWeek), unit: profile.unit) * 100).rounded() / 100
                            },
                            set: {
                                let kg = WeightUnit.kg(from: abs($0), unit: profile.unit)
                                profile.rateKgPerWeek = profile.goal == .lose ? -kg : kg
                                try? context.save()
                            }),
                                  format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: rateFieldWidth)
                    }
                    if let capped = cappedPaceText {
                        Text(capped)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
                Text(goalGuidance)
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
                Picker("Weight unit", selection: $profile.unitRaw) {
                    Text("lb").tag(WeightUnit.lb.rawValue)
                    Text("kg").tag(WeightUnit.kg.rawValue)
                }
            }
            Section("Daily targets (calculated)") {
                row("Calories", "\(targets.calories.ffRounded) kcal")
                row("Protein", "\(targets.protein.ffRounded) g")
                row("Carbs", "\(targets.carbs.ffRounded) g")
                row("Fat", "\(targets.fat.ffRounded) g")
                HStack {
                    Text("Override calories")
                    Spacer()
                    TextField("Auto", value: $profile.calorieTargetOverride, format: .number)
                        .accessibilityLabel("Override calories")
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: overrideFieldWidth)
                }
                HStack {
                    Text("Override protein (g)")
                    Spacer()
                    TextField("Auto", value: $profile.proteinTargetOverride, format: .number)
                        .accessibilityLabel("Override protein in grams")
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: overrideFieldWidth)
                }
            }
            Section("Adaptive targets") {
                if entitlements.isUnlocked(.adaptiveTargets) {
                    Text("FuelForm compares your actual weight trend with what you logged and suggests a corrected calorie target. Check once a week. Nothing changes until you tap to set it.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                    Button("Check this week's adjustment") { computeSuggestion() }
                    if let s = suggestion {
                        Text(s.explanation).font(.ff(.subheadline))
                        if let target = s.target {
                            Button("Set my target to \(target.ffRounded) kcal") {
                                profile.calorieTargetOverride = target
                                try? context.save()
                                suggestion = nil
                            }
                            .font(.ff(.callout, weight: .semibold))
                        }
                    }
                } else {
                    Text("Adaptive targets compare your real weight trend with your intake and suggest a corrected target each week. Part of FuelForm Pro.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                    Button("See FuelForm Pro") {
                        Analytics.track(.paywallViewed(source: "profile"))
                        entitlements.presentPaywall()
                    }
                        .font(.ff(.callout, weight: .semibold))
                }
            }
        }
        // Every control above binds straight to the profile, and
        // nothing else in this view ever saved: an edit lived only
        // in memory until some unrelated save happened to land, and
        // on the CloudKit-backed store a sync pass could reconcile
        // an unsaved edit away entirely — the same failure as the
        // onboarding goal bug. Write-through: persist each change
        // as it is made.
        .onChange(of: profile.age) { _, _ in persistGoalChange() }
        .onChange(of: profile.sexRaw) { _, _ in persistGoalChange() }
        .onChange(of: profile.heightCm) { _, _ in persistGoalChange() }
        .onChange(of: profile.activityRaw) { _, _ in persistGoalChange() }
        .onChange(of: profile.goalRaw) { _, _ in persistGoalChange() }
        .onChange(of: profile.unitRaw) { _, _ in persistGoalChange() }
        .onChange(of: profile.calorieTargetOverride) { _, _ in persistGoalChange() }
        .onChange(of: profile.proteinTargetOverride) { _, _ in persistGoalChange() }
        .onChange(of: profile.adaptiveEnabled) { _, _ in persistGoalChange() }
        .navigationTitle("Goal and targets")
    }

    private func persistGoalChange() {
        try? context.save()
        appState.showToast("Settings saved")
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l); Spacer(); Text(v).foregroundStyle(Color.ffTextSecondary) }
    }

    private func computeSuggestion() {
        let series = appState.dayEnergySeries(days: 7, profile: profile,
                                               currentWeightKg: currentWeightKg)
        guard series.count >= 5 else {
            suggestion = (nil, "Not enough logged days yet. Log food on at least 5 of the last 7 days first.")
            return
        }
        let avgIntake = series.map(\.day.eaten).reduce(0, +) / Double(series.count)
        guard let change = appState.smoothedWeightChange(days: 7) else {
            suggestion = (nil, "Weigh in a few more times so FuelForm can see your trend.")
            return
        }
        let weeklyChange = change // series window is 7 days
        let result = NutritionMath.adaptiveAdjustment(
            currentTarget: targets.calories, avgDailyIntake: avgIntake,
            observedWeightChangeKgPerWeek: weeklyChange,
            // The same safe, capped pace the targets use, so the
            // suggestion never chases a pace the plan refuses.
            goal: profile.goal,
            rateKgPerWeek: NutritionMath.safeRateKgPerWeek(goal: profile.goal,
                                                           requested: profile.rateKgPerWeek,
                                                           weightKg: currentWeightKg),
            unit: profile.unit,
            minimumCalories: NutritionMath.calorieFloor(sex: profile.sex))
        suggestion = (result.newTarget, result.explanation)
    }
}

// MARK: - Burn settings + WHOOP

struct BurnSettingsView: View {
    @Bindable var profile: UserProfile
    @Environment(\.modelContext) private var context
    @ObservedObject private var entitlements = EntitlementManager.shared

    var body: some View {
        if entitlements.isUnlocked(.trueDeficit) {
            settingsBody
        } else {
            ProLockView(feature: .trueDeficit)
        }
    }

    private var settingsBody: some View {
        Form {
            Section("Primary burn source") {
                Picker("Source", selection: $profile.burnSourceModeRaw) {
                    Text("Smart Blend").tag(BurnSourceMode.smartBlend.rawValue)
                    Text("WHOOP").tag(BurnSourceMode.whoop.rawValue)
                    Text("Apple Watch").tag(BurnSourceMode.watch.rawValue)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Text("Smart Blend uses WHOOP for your 24-hour total and Apple Watch only for time WHOOP was not worn. WHOOP samples inside Apple Health are always excluded so nothing counts twice.")
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            Section("Conservative mode") {
                Toggle("Count only part of exercise calories", isOn: $profile.conservativeEnabled)
                if profile.conservativeEnabled {
                    Stepper(value: $profile.conservativePercent, in: 50...100, step: 5) {
                        Text("Count \(Int(profile.conservativePercent))% of exercise calories")
                    }
                    Text("Trackers overestimate burn. Conservative mode discounts the exercise portion of your burn, never your resting burn.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        // Write-through saves, the same rule as GoalsEditorView:
        // this view previously never saved at all, so a burn-source
        // or conservative-mode change could be lost — or reconciled
        // away by a store sync — before any later save landed.
        .onChange(of: profile.burnSourceModeRaw) { _, _ in try? context.save() }
        .onChange(of: profile.conservativeEnabled) { _, _ in try? context.save() }
        .onChange(of: profile.conservativePercent) { _, _ in try? context.save() }
        .navigationTitle("Calorie burn")
    }
}

struct WhoopConnectView: View {
    @Bindable var profile: UserProfile
    @EnvironmentObject private var appState: AppState
    @State private var status: String = ""
    @State private var busy = false
    @State private var connected = false
    @ObservedObject private var entitlements = EntitlementManager.shared
    private let api = WhoopAPI()

    var body: some View {
        if entitlements.isUnlocked(.whoop) {
            connectBody
        } else {
            ProLockView(feature: .whoop)
        }
    }

    private var connectBody: some View {
        Form {
            Section {
                if !WhoopConfig.isConfigured {
                    Label("WHOOP connection is not set up yet", systemImage: "exclamationmark.circle")
                    Text("FuelForm needs a free WHOOP developer app (client ID and secret) before anyone can connect. Once those exist, connecting here takes one sign-in. The app works fully without WHOOP.")
                        .font(.ff(.subheadline)).foregroundStyle(Color.ffTextSecondary)
                } else if connected {
                    Label("Connected to WHOOP", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.ffAccent)
                    if appState.whoopSyncing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Syncing WHOOP…")
                                .font(.ff(.subheadline))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    } else if let synced = appState.whoopLastSyncAt {
                        Text("Last synced \(synced.formatted(date: .omitted, time: .shortened))")
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    if let error = appState.whoopLastError {
                        Text(error)
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffWarning)
                    }
                    Button("Sync now") {
                        busy = true
                        Task {
                            await appState.syncWhoop()
                            connected = await api.isConnected
                            await appState.refreshWhoopConnectionFlag()
                            if appState.whoopLastError == nil {
                                status = "WHOOP is up to date."
                                Haptics.success()
                                appState.showToast("WHOOP synced")
                            } else {
                                let msg = appState.whoopLastError ?? "WHOOP sync failed."
                                status = msg
                                appState.showToast(msg, isError: true)
                            }
                            busy = false
                        }
                    }
                    .disabled(busy || appState.whoopSyncing)
                    Button("Disconnect WHOOP", role: .destructive) {
                        Task {
                            await api.disconnect()
                            connected = false
                            await appState.refreshWhoopConnectionFlag()
                            status = ""
                            Haptics.tap()
                            appState.showToast("WHOOP disconnected")
                        }
                    }
                } else {
                    Text("See recovery, sleep, and your real daily burn.")
                        .font(.ff(.subheadline)).foregroundStyle(Color.ffTextSecondary)
                    FFPrimaryButton(title: "Connect WHOOP") { connect() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                if busy { ProgressView() }
                if !status.isEmpty {
                    Text(status).font(.ff(.subheadline)).foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        .navigationTitle("WHOOP")
        .task {
            connected = await api.isConnected
            await appState.refreshWhoopConnectionFlag()
            if connected { await appState.syncWhoop() }
            connected = await api.isConnected
        }
    }

    private func connect() {
        busy = true
        status = ""
        Task {
            do {
                let coordinator = WhoopAuthCoordinator()
                let authorization = try await coordinator.connectWithPKCE()
                try await api.exchangeCode(authorization.code,
                                           codeVerifier: authorization.codeVerifier)
                await appState.refreshWhoopConnectionFlag()
                await appState.syncWhoop()
                connected = await api.isConnected
                await appState.refreshWhoopConnectionFlag()
                if let error = appState.whoopLastError {
                    status = error
                    appState.showToast(error, isError: true)
                } else {
                    status = "Connected. WHOOP data is up to date."
                    Haptics.success()
                    appState.showToast("WHOOP connected")
                }
            } catch WhoopAuthCoordinator.AuthError.cancelled {
                status = "WHOOP sign-in was cancelled."
            } catch WhoopError.notConfigured {
                status = "WHOOP connection is not configured on this build."
                appState.showToast(status, isError: true)
            } catch WhoopError.unauthorized {
                status = "WHOOP authorization was rejected. Tap Connect WHOOP to try again."
                appState.showToast(status, isError: true)
            } catch WhoopError.rateLimited {
                status = "WHOOP is rate-limiting requests right now. Try again in a minute."
                appState.showToast(status, isError: true)
            } catch WhoopError.network {
                status = "Could not reach WHOOP. Check your connection and try again."
                appState.showToast(status, isError: true)
            } catch {
                status = "WHOOP sign-in did not finish. Nothing was changed — try again."
                appState.showToast(status, isError: true)
            }
            busy = false
        }
    }
}

// MARK: - Developer (gated)

struct DeveloperView: View {
    @Bindable var profile: UserProfile
    @Query(sort: \WhoopDay.dayStart, order: .reverse) private var whoopDays: [WhoopDay]
    @State private var source: WhoopDataSource = WhoopConfig.dataSource

    var body: some View {
        Form {
            Section("Data source") {
                Picker("WHOOP data source", selection: $source) {
                    Text("Mock WHOOP").tag(WhoopDataSource.mock)
                    Text("Live WHOOP").tag(WhoopDataSource.live)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: source) { _, new in WhoopConfig.dataSource = new }
                Text("Release builds (TestFlight and App Store) default to Live WHOOP, api.prod.whoop.com. Mock WHOOP is demo data for a 30-year-old woman — use it for testing only. This switch exists only in debug and TestFlight builds; App Store builds always use Live. Switching needs no code changes — endpoints and credentials come from config.")
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            Section("Latest WHOOP day (raw)") {
                if source == .mock {
                    Text("Sample data: the day below is the demo user's, not yours.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffWarning)
                }
                if let d = whoopDays.first {
                    row("Day", d.dayStart.formatted(date: .abbreviated, time: .omitted))
                    row("Kilojoules", d.kilojoules.map { "\($0.ffRounded) kJ" } ?? "—")
                    row("Kilocalories", d.kcal.map { "\($0.ffRounded) kcal" } ?? "—")
                    row("Conversion", "kcal = kJ ÷ 4.184")
                    row("Strain", d.strain.map { $0.ffOneDecimal } ?? "—")
                    row("Coverage", "\(Int((d.coverageFraction * 100).rounded()))%")
                    row("Recovery", d.recoveryScore.map { "\(Int($0.rounded()))%" } ?? "—")
                    row("HRV", d.hrvMs.map { "\($0.ffRounded) ms" } ?? "—")
                } else {
                    Text("No WHOOP days synced yet.")
                }
            }
        }
        .navigationTitle("Developer")
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l); Spacer(); Text(v).foregroundStyle(Color.ffTextSecondary) }
    }
}

// MARK: - Trends, photos, report, export, delete

struct TrendsView: View {
    @Query(sort: \WeightEntry.date) private var weights: [WeightEntry]
    @Query(sort: \MeasurementEntry.date, order: .reverse) private var measurements: [MeasurementEntry]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @State private var range: Int = 30
    @State private var measureKind = "waist"
    @State private var measureValue = ""
    @State private var measureError = ""
    @State private var editingWeight: WeightEntry? = nil
    @ObservedObject private var entitlements = EntitlementManager.shared

    /// Free users see the last 14 days of trend, matching the free
    /// history window; longer ranges are part of Pro.
    private var effectiveRange: Int {
        entitlements.isUnlocked(.unlimitedHistory) ? range : min(range, ProGate.freeHistoryDays)
    }

    private var unit: WeightUnit { profiles.first?.unit ?? .lb }
    private var lengthUnitName: String { unit == .lb ? "in" : "cm" }

    private var smoothed: [(date: Date, kg: Double)] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -effectiveRange, to: Date()) ?? Date()
        let slice = weights.filter { $0.date >= cutoff }
        return slice.map { entry in
            let window = weights.filter {
                $0.date <= entry.date &&
                $0.date >= Calendar.current.date(byAdding: .day, value: -7, to: entry.date)!
            }
            let avg = window.reduce(0) { $0 + $1.weightKg } / Double(max(1, window.count))
            return (entry.date, avg)
        }
    }

    var body: some View {
        List {
            Section("Weight trend (7-day smoothed)") {
                Picker("Range", selection: $range) {
                    if entitlements.isUnlocked(.unlimitedHistory) {
                        Text("7d").tag(7); Text("30d").tag(30); Text("90d").tag(90); Text("1y").tag(365)
                    } else {
                        Text("7d").tag(7); Text("14d").tag(14)
                    }
                }
                .pickerStyle(.segmented)
                if !entitlements.isUnlocked(.unlimitedHistory) {
                    Button {
                        Analytics.track(.paywallViewed(source: "history"))
                        entitlements.presentPaywall()
                    } label: {
                        HStack {
                            Text("90-day and 1-year trends are part of FuelForm Pro")
                                .font(.ff(.subheadline))
                                .foregroundStyle(Color.ffTextPrimary)
                            Spacer()
                            Text("Pro")
                                .font(.ff(.footnote, weight: .semibold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.ffAccent)
                                .clipShape(Capsule())
                        }
                    }
                    .buttonStyle(.plain)
                }
                if smoothed.count > 1 {
                    Chart(smoothed, id: \.date) { point in
                        // Stored in kg; the axis shows the user's
                        // own unit, converted at display time.
                        LineMark(x: .value("Date", point.date),
                                 y: .value(unit == .lb ? "Weight lb" : "Weight kg",
                                           WeightUnit.display(fromKg: point.kg, unit: unit)))
                            .foregroundStyle(Color.ffAccent)
                        PointMark(x: .value("Date", point.date),
                                  y: .value(unit == .lb ? "Weight lb" : "Weight kg",
                                            WeightUnit.display(fromKg: point.kg, unit: unit)))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    .frame(height: 180)
                    .accessibilityLabel("Smoothed weight trend")
                } else {
                    Text("Log your weight a few times to see the trend.")
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            // Body measurements follow the unit preference like
            // weight and height: inches for a pounds user,
            // centimeters for a kilograms user. Stored in cm.
            Section("Add measurement (\(lengthUnitName))") {
                Picker("Kind", selection: $measureKind) {
                    ForEach(["waist", "chest", "arm", "thigh", "hip", "neck"], id: \.self) {
                        Text($0.capitalized).tag($0)
                    }
                }
                HStack {
                    TextField(unit == .lb ? "Value in inches" : "Value in cm", text: $measureValue)
                        .keyboardType(.decimalPad)
                    Button("Add") {
                        guard let typed = measureValue.ffNumber, typed > 0 else {
                            measureError = "Enter a measurement above 0 \(lengthUnitName)."
                            return
                        }
                        let v = unit == .lb ? typed * 2.54 : typed
                        guard v < 500 else {
                            measureError = "Enter a measurement above 0 \(lengthUnitName)."
                            return
                        }
                        measureError = ""
                        let m = MeasurementEntry()
                        m.date = Date(); m.kind = measureKind; m.valueCm = v
                        context.insert(m)
                        try? context.save()
                        measureValue = ""
                    }
                }
                if !measureError.isEmpty {
                    Text(measureError)
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffWarning)
                }
            }
            // Every weigh-in, newest first: tap to correct a typo,
            // swipe to delete. The latest weight drives targets, so
            // a wrong entry must be fixable.
            Section {
                if weights.isEmpty {
                    Text("No weigh-ins yet.").foregroundStyle(Color.ffTextSecondary)
                }
                ForEach(weightHistory, id: \.id) { w in
                    Button { editingWeight = w } label: {
                        HStack {
                            Text("\(WeightUnit.display(fromKg: w.weightKg, unit: unit).ffOneDecimal) \(unit == .lb ? "lb" : "kg")")
                                .foregroundStyle(Color.ffTextPrimary)
                            if let bf = w.bodyFatPct {
                                Text("\((bf * 100).ffOneDecimal)% fat")
                                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                            }
                            Spacer()
                            Text(w.date, format: .dateTime.month().day().year())
                                .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint("Edit this weigh-in")
                }
                .onDelete { idx in
                    idx.map { weightHistory[$0] }.forEach { context.delete($0) }
                    try? context.save()
                    Haptics.tap()
                    AppState.shared.showToast("Weigh-in deleted")
                }
            } header: {
                Text("Weight history")
            } footer: {
                if !weights.isEmpty { Text("Tap to edit. Swipe left to delete.") }
            }
            Section {
                let recentMeasurements = Array(measurements.prefix(12))
                if recentMeasurements.isEmpty {
                    Text("No measurements yet.").foregroundStyle(Color.ffTextSecondary)
                }
                ForEach(recentMeasurements, id: \.id) { m in
                    HStack {
                        Text(m.kind.capitalized)
                        Spacer()
                        Text("\((unit == .lb ? m.valueCm / 2.54 : m.valueCm).ffOneDecimal) \(lengthUnitName)")
                            .foregroundStyle(Color.ffTextSecondary)
                        Text(m.date, format: .dateTime.month().day())
                            .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                    }
                }
                .onDelete { idx in
                    let recentMeasurements = Array(measurements.prefix(12))
                    idx.map { recentMeasurements[$0] }.forEach { context.delete($0) }
                    try? context.save()
                    Haptics.tap()
                    AppState.shared.showToast("Measurement deleted")
                }
            } header: {
                Text("Recent measurements")
            } footer: {
                if !measurements.isEmpty { Text("Swipe left to delete.") }
            }
        }
        .navigationTitle("Trends")
        .sheet(item: $editingWeight) { w in EditWeightView(entry: w, unit: unit) }
    }

    private var weightHistory: [WeightEntry] { Array(weights.reversed().prefix(60)) }
}

/// Corrects one weigh-in. Back with changes asks first.
struct EditWeightView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    private let entry: WeightEntry
    private let unit: WeightUnit
    private let originalText: String
    private let originalFat: String
    @State private var weightText: String
    @State private var bodyFatText: String
    @State private var date: Date
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false

    init(entry: WeightEntry, unit: WeightUnit) {
        self.entry = entry
        self.unit = unit
        let w = WeightUnit.display(fromKg: entry.weightKg, unit: unit).ffOneDecimal
        let f = entry.bodyFatPct.map { ($0 * 100).ffOneDecimal } ?? ""
        originalText = w
        originalFat = f
        _weightText = State(initialValue: w)
        _bodyFatText = State(initialValue: f)
        _date = State(initialValue: entry.date)
    }

    private var hasChanges: Bool {
        weightText != originalText || bodyFatText != originalFat || date != entry.date
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Weight (\(unit == .lb ? "lb" : "kg"))") {
                    TextField("Weight", text: $weightText)
                        .keyboardType(.decimalPad)
                        .accessibilityLabel("Weight")
                }
                Section("Body fat % (optional)") {
                    TextField("Body fat", text: $bodyFatText)
                        .keyboardType(.decimalPad)
                }
                Section {
                    DatePicker("Date", selection: $date, in: ...Date())
                }
                if let saveError {
                    Section { Text(saveError).foregroundStyle(Color.ffWarning) }
                }
                Section {
                    FFPrimaryButton(title: "Save changes") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    Button("Delete this weigh-in", role: .destructive) {
                        context.delete(entry)
                        try? context.save()
                        Haptics.tap()
                        AppState.shared.showToast("Weigh-in deleted")
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") {
                        if hasChanges { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            }
            .interactiveDismissDisabled(hasChanges)
        }
        .tint(Color.ffTextPrimary)
    }

    private func save() {
        guard let value = weightText.ffNumber, value > 0 else {
            saveError = "Enter a weight above 0."
            return
        }
        let kg = WeightUnit.kg(from: value, unit: unit)
        guard kg >= 20, kg <= 450 else {
            saveError = "That weight looks off. Check the number."
            return
        }
        var fat: Double? = nil
        if !bodyFatText.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let bf = bodyFatText.ffNumber, bf > 0, bf < 80 else {
                saveError = "Enter body fat as a percent between 1 and 79, or leave it empty."
                return
            }
            fat = bf / 100
        }
        entry.weightKg = kg
        entry.bodyFatPct = fat
        entry.date = date
        try? context.save()
        Haptics.success()
        AppState.shared.showToast("Weigh-in updated")
        dismiss()
    }
}

struct ProgressPhotosView: View {
    @Query(sort: \ProgressPhoto.date, order: .reverse) private var photos: [ProgressPhoto]
    @Environment(\.modelContext) private var context
    @State private var pickerItem: PhotosPickerItem? = nil
    @State private var photoToDelete: ProgressPhoto? = nil

    private let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Progress photos are private. They are stored with the rest of your FuelForm data on your devices and in your own private iCloud. They are never shared with anyone.")
                    .font(.ff(.subheadline)).foregroundStyle(Color.ffTextSecondary)
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Add progress photo", systemImage: "plus")
                        .font(.ff(.headline))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Color.ffAccent).foregroundStyle(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                if !photos.isEmpty {
                    Text("Tap any photo to delete it.")
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(photos, id: \.id) { p in
                        if let data = p.imageData, let img = UIImage(data: data) {
                            Image(uiImage: img)
                                .resizable().scaledToFill()
                                .frame(height: 110)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                                .onTapGesture { photoToDelete = p }
                                .contextMenu {
                                    Button("Delete photo", systemImage: "trash", role: .destructive) {
                                        deletePhoto(p)
                                    }
                                }
                                .accessibilityLabel("Progress photo from \(p.date.formatted(date: .abbreviated, time: .omitted))")
                                .accessibilityHint("Tap to delete")
                        }
                    }
                }
            }
            .padding(20)
        }
        .ffScreen()
        .navigationTitle("Progress photos")
        .confirmationDialog(
            "Delete this progress photo?",
            isPresented: Binding(
                get: { photoToDelete != nil },
                set: { if !$0 { photoToDelete = nil } }
            )
        ) {
            Button("Delete photo", role: .destructive) {
                if let target = photoToDelete {
                    deletePhoto(target)
                }
                photoToDelete = nil
            }
            Button("Cancel", role: .cancel) { photoToDelete = nil }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    let p = ProgressPhoto()
                    p.date = Date()
                    p.imageData = data
                    context.insert(p)
                    try? context.save()
                    Haptics.success()
                    AppState.shared.showToast("Progress photo saved")
                }
                pickerItem = nil
            }
        }
    }

    private func deletePhoto(_ photo: ProgressPhoto) {
        context.delete(photo)
        try? context.save()
        Haptics.tap()
        AppState.shared.showToast("Photo deleted")
    }
}

struct WeeklyReportView: View {
    @Query(sort: \FoodEntry.date) private var allFood: [FoodEntry]
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var workouts: [WorkoutSession]
    @Query(sort: \WeightEntry.date) private var weights: [WeightEntry]
    @EnvironmentObject private var appState: AppState
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @ObservedObject private var entitlements = EntitlementManager.shared

    var body: some View {
        if entitlements.isUnlocked(.weeklyReport) {
            reportBody
        } else {
            ProLockView(feature: .weeklyReport)
        }
    }

    private var reportBody: some View {
        let cal = Calendar.current
        // Today plus the six days before it: exactly seven calendar
        // days. A rolling 7 x 24 h window also caught part of an
        // eighth day and could read "8 of 7".
        let weekAgo = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: Date())) ?? Date()
        // Water alone does not make a day "logged".
        let weekFood = allFood.filter { $0.date >= weekAgo && !$0.isWaterOnly }
        let daysLogged = Set(weekFood.map { cal.startOfDay(for: $0.date) }).count
        let avgCal = daysLogged > 0 ? weekFood.reduce(0) { $0 + $1.calories } / Double(daysLogged) : 0
        let weekWorkouts = workouts.filter { $0.startDate >= weekAgo }
        let targets = profiles.first.map {
            appState.targets(profile: $0, currentWeightKg: weights.last?.weightKg ?? 80)
        }
        let proteinDays = Set(weekFood.filter { $0.protein > 0 }.map { cal.startOfDay(for: $0.date) })
        let proteinByDay: [Date: Double] = Dictionary(grouping: weekFood, by: { cal.startOfDay(for: $0.date) })
            .mapValues { $0.reduce(0) { $0 + $1.protein } }
        let proteinHits = proteinByDay.values.filter { targets != nil && $0 >= (targets?.protein ?? 0) * 0.9 }.count
        let sleepAvg = appState.health.snapshot.sleepHours
        let weightChange: Double? = {
            // First and last weigh-in inside this week only; with
            // fewer than two this week there is no weekly change.
            let week = weights.filter { $0.date >= weekAgo }
            guard let first = week.first, let last = week.last,
                  first.id != last.id else { return nil }
            return last.weightKg - first.weightKg
        }()
        let unit = profiles.first?.unit ?? .lb
        return List {
            Section("Last 7 days") {
                row("Average calories", daysLogged > 0 ? "\(avgCal.ffRounded) kcal" : "—")
                if let t = targets, daysLogged > 0 {
                    row("Calorie target", "\(t.calories.ffRounded) kcal")
                    row("Days within 10% of target",
                        "\(caloriesByDay(weekFood).values.filter { abs($0 - t.calories) <= t.calories * 0.1 }.count) of \(daysLogged)")
                }
                row("Days logged", "\(daysLogged) of 7")
                row("Protein target hit", "\(proteinHits) of \(max(proteinDays.count, proteinByDay.count)) days")
                row("Workouts completed", "\(weekWorkouts.count)")
                row("Weight change", weightChange.map { "\($0 >= 0 ? "+" : "")\(WeightUnit.display(fromKg: $0, unit: unit).ffOneDecimal) \(unit == .lb ? "lb" : "kg")" } ?? "—")
                row("Sleep (last night)", sleepAvg.map { "\($0.ffOneDecimal) h" } ?? "Connect Apple Health")
            }
        }
        .navigationTitle("Weekly report")
    }

    private func caloriesByDay(_ food: [FoodEntry]) -> [Date: Double] {
        let cal = Calendar.current
        return Dictionary(grouping: food, by: { cal.startOfDay(for: $0.date) })
            .mapValues { $0.reduce(0) { $0 + $1.calories } }
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l); Spacer(); Text(v).foregroundStyle(Color.ffTextSecondary) }
    }
}

/// Monthly averages: for each calendar month, the average daily net
/// calories and the average daily protein, carbs and fat. Averages
/// count only days with food logged, so an untracked day never drags
/// a month toward zero.
struct MonthlyAveragesView: View {
    @Query(sort: \FoodEntry.date) private var allFood: [FoodEntry]
    @Query(sort: \WeightEntry.date, order: .reverse) private var weights: [WeightEntry]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @EnvironmentObject private var appState: AppState
    @State private var months: [MonthAverages] = []
    @State private var loaded = false

    var body: some View {
        List {
            if loaded && months.isEmpty {
                Section {
                    Text("Log food for a day and its month shows up here.")
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            ForEach(months) { m in
                Section {
                    row("Daily net calories", netText(m.averageDailyNet))
                    row("Daily calories eaten", "\(m.averageCalories.ffRounded) kcal")
                    row("Daily protein", "\(m.averageProtein.ffRounded) g")
                    row("Daily carbs", "\(m.averageCarbs.ffRounded) g")
                    row("Daily fat", "\(m.averageFat.ffRounded) g")
                    row("Days logged", "\(m.foodDays)")
                } header: {
                    Text(m.monthStart.formatted(.dateTime.month(.wide).year()))
                }
            }
            if !months.isEmpty {
                Section {
                    EmptyView()
                } footer: {
                    Text("Averages per day with food logged. Net is calories burned minus calories eaten.")
                }
            }
        }
        .navigationTitle("Monthly averages")
        .task { await load() }
    }

    private func netText(_ net: Double?) -> String {
        guard let net else { return "—" }
        if abs(net) < 0.5 { return "0 kcal" }
        return net > 0 ? "\(net.ffRounded) kcal deficit" : "\(abs(net).ffRounded) kcal surplus"
    }

    private func load() async {
        let food = allFood.filter { !$0.isWaterOnly }
            .map { (day: $0.dayStart, calories: $0.calories, protein: $0.protein, carbs: $0.carbs, fat: $0.fat) }
        var energy: [DayEnergy] = []
        if let profile = profiles.first {
            let kg = weights.first?.weightKg ?? appState.health.snapshot.weightKg ?? 80
            let cal = Calendar.current
            let oldest = allFood.first.map { cal.startOfDay(for: $0.dayStart) } ?? Date()
            let span = (cal.dateComponents([.day], from: oldest, to: cal.startOfDay(for: Date())).day ?? 0) + 1
            energy = appState.dayEnergySeries(days: max(span, 1), profile: profile, currentWeightKg: kg).map(\.day)
            let today = cal.startOfDay(for: Date())
            let eatenToday = food.filter { cal.isDate($0.day, inSameDayAs: today) }.reduce(0) { $0 + $1.calories }
            if eatenToday > 0 {
                let burn = await appState.todayBurn(profile: profile, currentWeightKg: kg)
                energy.append(DayEnergy(date: today, burned: burn.totalKcal, eaten: eatenToday))
            }
        }
        months = DeficitEngine.monthlyAverages(energy: energy, food: food)
        loaded = true
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l); Spacer(); Text(v).foregroundStyle(Color.ffTextSecondary) }
    }
}

/// Reminder settings. All reminders are off by default, the times
/// are the user's, and notification permission is requested only
/// when a toggle is turned on — never at first launch. The daily
/// and weekly settings live on the profile; the water and
/// affirmation settings live in user defaults, with the same
/// off-by-default rule.
struct RemindersView: View {
    @Bindable var profile: UserProfile
    @Environment(\.modelContext) private var context
    @ObservedObject private var reminders = ReminderManager.shared

    @AppStorage("ff.waterReminderEnabled") private var waterEnabled = false
    @AppStorage("ff.waterReminderStartHour") private var waterStartHour = 8
    @AppStorage("ff.waterReminderStartMinute") private var waterStartMinute = 0
    @AppStorage("ff.waterReminderEndHour") private var waterEndHour = 21
    @AppStorage("ff.waterReminderEndMinute") private var waterEndMinute = 0
    @AppStorage("ff.waterReminderIntervalHours") private var waterIntervalHours = 2
    @AppStorage("ff.affirmationEnabled") private var affirmationEnabled = false
    @AppStorage("ff.affirmationHour") private var affirmationHour = 7
    @AppStorage("ff.affirmationMinute") private var affirmationMinute = 30

    private var dailyToggle: Binding<Bool> {
        Binding(
            get: { profile.dailyReminderEnabled },
            set: { newValue in
                if newValue {
                    Task {
                        if await reminders.requestAuthorization() {
                            profile.dailyReminderEnabled = true
                            try? context.save()
                            reminders.applyDailyReminder(
                                enabled: true,
                                hour: profile.dailyReminderHour,
                                minute: profile.dailyReminderMinute)
                        }
                    }
                } else {
                    profile.dailyReminderEnabled = false
                    try? context.save()
                    reminders.applyDailyReminder(
                        enabled: false,
                        hour: profile.dailyReminderHour,
                        minute: profile.dailyReminderMinute)
                }
            })
    }

    private var dailyTime: Binding<Date> {
        Binding(
            get: {
                var components = DateComponents()
                components.hour = profile.dailyReminderHour
                components.minute = profile.dailyReminderMinute
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { newValue in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                profile.dailyReminderHour = components.hour ?? 8
                profile.dailyReminderMinute = components.minute ?? 0
                try? context.save()
                reminders.applyDailyReminder(
                    enabled: profile.dailyReminderEnabled,
                    hour: profile.dailyReminderHour,
                    minute: profile.dailyReminderMinute)
            })
    }

    private var weeklyToggle: Binding<Bool> {
        Binding(
            get: { profile.weeklyReportReminderEnabled },
            set: { newValue in
                if newValue {
                    Task {
                        if await reminders.requestAuthorization() {
                            profile.weeklyReportReminderEnabled = true
                            try? context.save()
                            reminders.applyWeeklyReportReminder(enabled: true)
                        }
                    }
                } else {
                    profile.weeklyReportReminderEnabled = false
                    try? context.save()
                    reminders.applyWeeklyReportReminder(enabled: false)
                }
            })
    }

    private func applyWater() {
        reminders.applyWaterReminders(
            enabled: waterEnabled,
            startHour: waterStartHour, startMinute: waterStartMinute,
            endHour: waterEndHour, endMinute: waterEndMinute,
            intervalHours: waterIntervalHours)
    }

    private var waterToggle: Binding<Bool> {
        Binding(
            get: { waterEnabled },
            set: { newValue in
                if newValue {
                    Task {
                        if await reminders.requestAuthorization() {
                            waterEnabled = true
                            applyWater()
                        }
                    }
                } else {
                    waterEnabled = false
                    applyWater()
                }
            })
    }

    private func timeBinding(hour: Binding<Int>, minute: Binding<Int>,
                             onChange: @escaping () -> Void) -> Binding<Date> {
        Binding(
            get: {
                var components = DateComponents()
                components.hour = hour.wrappedValue
                components.minute = minute.wrappedValue
                return Calendar.current.date(from: components) ?? Date()
            },
            set: { newValue in
                let components = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                hour.wrappedValue = components.hour ?? 8
                minute.wrappedValue = components.minute ?? 0
                onChange()
            })
    }

    private var waterStartTime: Binding<Date> {
        timeBinding(hour: Binding(get: { waterStartHour }, set: { waterStartHour = $0 }),
                    minute: Binding(get: { waterStartMinute }, set: { waterStartMinute = $0 }),
                    onChange: applyWater)
    }

    private var waterEndTime: Binding<Date> {
        timeBinding(hour: Binding(get: { waterEndHour }, set: { waterEndHour = $0 }),
                    minute: Binding(get: { waterEndMinute }, set: { waterEndMinute = $0 }),
                    onChange: applyWater)
    }

    private var waterInterval: Binding<Int> {
        Binding(get: { waterIntervalHours },
                set: { waterIntervalHours = $0; applyWater() })
    }

    private func applyAffirmation() {
        reminders.applyAffirmationReminder(
            enabled: affirmationEnabled,
            hour: affirmationHour, minute: affirmationMinute)
    }

    private var affirmationToggle: Binding<Bool> {
        Binding(
            get: { affirmationEnabled },
            set: { newValue in
                if newValue {
                    Task {
                        if await reminders.requestAuthorization() {
                            affirmationEnabled = true
                            applyAffirmation()
                        }
                    }
                } else {
                    affirmationEnabled = false
                    applyAffirmation()
                }
            })
    }

    private var affirmationTime: Binding<Date> {
        timeBinding(hour: Binding(get: { affirmationHour }, set: { affirmationHour = $0 }),
                    minute: Binding(get: { affirmationMinute }, set: { affirmationMinute = $0 }),
                    onChange: applyAffirmation)
    }

    var body: some View {
        Form {
            Section("Daily logging reminder") {
                Toggle("Remind me to log", isOn: dailyToggle)
                if profile.dailyReminderEnabled {
                    DatePicker("Time", selection: dailyTime, displayedComponents: .hourAndMinute)
                }
                Text("One short reminder at the time you pick. Off unless you turn it on.")
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            Section("Weekly report") {
                Toggle("Weekly report reminder", isOn: weeklyToggle)
                Text("Sundays at 6 PM, when your weekly report is ready.")
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            Section("Water reminders") {
                Toggle("Remind me to drink water", isOn: waterToggle)
                if waterEnabled {
                    DatePicker("From", selection: waterStartTime, displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: waterEndTime, displayedComponents: .hourAndMinute)
                    Picker("Every", selection: waterInterval) {
                        Text("1 hour").tag(1)
                        Text("2 hours").tag(2)
                        Text("3 hours").tag(3)
                        Text("4 hours").tag(4)
                    }
                }
                Text("Short reminders through the day, between the times you set. Off unless you turn it on.")
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            Section("Daily affirmation") {
                Toggle("Send a daily affirmation", isOn: affirmationToggle)
                if affirmationEnabled {
                    DatePicker("Time", selection: affirmationTime, displayedComponents: .hourAndMinute)
                }
                Text("One calm line a day, at the time you pick. Off unless you turn it on.")
                    .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
            }
            if reminders.authorization == .denied {
                Section {
                    Text("Notifications are turned off for FuelForm. To allow them, open the Settings app, choose FuelForm, then Notifications.")
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        .navigationTitle("Reminders")
        .task {
            await reminders.refreshAuthorization()
            // Affirmations are scheduled a set number of days ahead;
            // opening this screen tops the schedule back up.
            if affirmationEnabled { applyAffirmation() }
        }
    }
}

struct ExportView: View {
    @Query(sort: \FoodEntry.date) private var food: [FoodEntry]
    @Query(sort: \WorkoutSession.startDate) private var workouts: [WorkoutSession]
    @Query(sort: \WeightEntry.date) private var weights: [WeightEntry]
    @ObservedObject private var entitlements = EntitlementManager.shared

    var body: some View {
        if entitlements.isUnlocked(.csvExport) {
            exportBody
        } else {
            ProLockView(feature: .csvExport)
        }
    }

    private var exportBody: some View {
        List {
            Section("Your data, as CSV files") {
                shareRow("Food log CSV", CSVExport.foodCSV(entries: food), "fuelform-food.csv")
                shareRow("Workouts CSV", CSVExport.workoutsCSV(sessions: workouts), "fuelform-workouts.csv")
                shareRow("Weights CSV", CSVExport.weightsCSV(entries: weights), "fuelform-weights.csv")
            }
            Text("Exports are created on your device. Nothing is uploaded.")
                .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
        }
        .navigationTitle("Export")
    }

    @ViewBuilder
    private func shareRow(_ title: String, _ csv: String, _ name: String) -> some View {
        if let url = CSVExport.writeTempFile(name: name, contents: csv) {
            ShareLink(item: url) { Label(title, systemImage: "doc.text.fill") }
        } else {
            // Never render a row that looks tappable but does nothing.
            Label("\(title) — export failed, reopen this screen to retry",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(Color.ffTextSecondary)
        }
    }
}

struct DeleteAccountView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @Query(sort: \WorkoutSession.startDate) private var sessions: [WorkoutSession]
    @State private var confirmText = ""
    @State private var deleted = false
    @State private var deleting = false

    var body: some View {
        Form {
            Section {
                Text("This permanently deletes your FuelForm profile, food logs, workouts, weights, photos, custom foods, recipes, and WHOOP connection from this device and your private iCloud database. It also removes the workouts, food, water, and weight entries FuelForm wrote into Apple Health from this phone. Entries written by the FuelForm Watch app stay in Apple Health, where you can remove them in the Health app.")
                    .font(.ff(.subheadline))
            }
            Section("Type DELETE to confirm") {
                TextField("DELETE", text: $confirmText)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
            }
            Section {
                Button("Delete everything", role: .destructive) {
                    guard confirmText == "DELETE" else { return }
                    deleting = true
                    Task { await deleteAll() }
                }
                .disabled(confirmText != "DELETE" || deleting)
            }
            if deleted {
                Text("Deleted. FuelForm will restart with a fresh profile.")
            }
        }
        .navigationTitle("Delete account")
    }

    private func deleteAll() async {
        // A35: remove what FuelForm wrote into Apple Health before
        // the local wipe. Workouts logged on this phone (typed or
        // manual) carry their HealthKit UUID on the session, which
        // also covers workouts written before the write registry
        // existed; the registry covers the food, water, and weight
        // samples, which have no model object to hold an ID.
        let ownWorkoutIDs = sessions
            .filter { $0.source == "typed" || $0.source == "manual" }
            .compactMap(\.externalID)
        await appState.health.deleteWorkouts(uuidStrings: ownWorkoutIDs)
        await appState.health.deleteOwnHealthData()
        // The wipe itself lives in AccountWipe so it is covered by
        // unit tests; what stays here is view/AppState business:
        // telling the Watch, and starting over with a fresh profile.
        await AccountWipe.wipeAll(context: context)
        // Clear the shared nutrition values and the Watch's copies.
        appState.phoneLink.sendAccountDeletedContext()
        let fresh = UserProfile()
        context.insert(fresh)
        SeedData.seedTemplatesIfNeeded(context: context)
        try? context.save()
        deleting = false
        deleted = true
        // Leave this screen immediately. RootView watches
        // showingFreshOnboarding and swaps to onboarding on the
        // same turn, so the user is not left on a "restarting" line.
        appState.beginFreshOnboarding()
    }
}


/// Crash and hang reports MetricKit delivered to the app, kept on
/// the device (see CrashDiagnostics.swift). The count and a share
/// option live here; nothing is sent anywhere automatically.
struct DiagnosticsView: View {
    @State private var payloadURLs: [URL] = CrashLogStore.savedPayloadURLs()

    var body: some View {
        List {
            Section {
                LabeledContent("Recorded reports", value: "\(payloadURLs.count)")
                    .accessibilityIdentifier("diagnostics.count")
            } footer: {
                Text("When iOS detects a crash or hang, it hands FuelForm a report on a later launch. Reports stay on this device unless you share one.")
            }
            if !payloadURLs.isEmpty {
                Section("Reports") {
                    ForEach(payloadURLs, id: \.self) { url in
                        ShareLink(item: url) {
                            Label("Share report", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share crash report")
                    }
                }
                Section {
                    Button("Delete all reports", role: .destructive) {
                        CrashLogStore.removeAll()
                        payloadURLs = []
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { payloadURLs = CrashLogStore.savedPayloadURLs() }
    }
}
