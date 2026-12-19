import SwiftUI
import SwiftData
import HealthKit

/// First-run setup, rebuilt for the launch bar: three screens, then
/// the app. Goal → weight → permissions, one ask per screen, a
/// one-line reason under each ask, and every screen skippable — a
/// new user can be logging their first meal in well under a minute.
///
/// The weight step also asks sex, age, and height: calorie and
/// protein targets depend on all three (Mifflin St Jeor, the sex
/// specific calorie floor, the BMI capped protein weight). They are
/// pickers prefilled with typical values, so Continue still works
/// with no typing, and each change writes straight to the profile,
/// so Back never loses one. Activity stays in Profile → Goals.
/// Weight is asked because targets are calculated from it — and it
/// is still skippable: Today works without it (it falls back until
/// the first weight is logged) and the Log tab takes a weight in two
/// taps.
///
/// State for every step lives in this view (not in the steps), so
/// going Back never deletes anything the user typed.
struct OnboardingView: View {
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @State private var step = 0
    @State private var weightText = ""
    @State private var weightError = ""
    @State private var healthRequesting = false
    @State private var healthHandled = false
    @State private var startedAt = Date()
    @State private var skippedSteps: Set<Int> = []
    /// The goal step's selection, held by this view and written
    /// through to the profile on every tap. The checkmark renders
    /// from this state, not from a read-back of the model: on a
    /// real device the profile lives in a CloudKit-backed store,
    /// and a sync pass reconciling the store can land between the
    /// tap and the row's re-render, leaving the checkmark on the
    /// old goal even though the user tapped a new one (tester
    /// report, Dec 5, 2026: "Gain muscle" would not select and
    /// "Maintain" stayed checked). View state cannot be reconciled
    /// away, and the write-through plus immediate save in the tap
    /// action keep the stored goal — and therefore the calorie
    /// target — in agreement with what the user sees selected.
    @State private var goalSelection: GoalType? = nil
    /// Display pieces keep their design sizes and scale with
    /// Dynamic Type relative to a text style (A29): the step header
    /// icons, the hero headline, and the permissions headline.
    @ScaledMetric(relativeTo: .largeTitle) private var headerIconSize: CGFloat = 40
    @ScaledMetric(relativeTo: .largeTitle) private var heroTitleSize: CGFloat = 30
    @ScaledMetric(relativeTo: .title2) private var sectionTitleSize: CGFloat = 24

    /// Onboarding writes to the canonical profile only. RootView
    /// shows this view only when no profile has finished
    /// onboarding, so the canonical rule lands on the earliest
    /// profile, the one every onboarding write has always gone to.
    private var profile: UserProfile? { UserProfile.canonical(from: profiles) }

    private static let stepCount = 3

    var body: some View {
        ZStack {
            Color.ffBackground.ignoresSafeArea()
            if let profile {
                VStack(spacing: 0) {
                    ProgressView(value: Double(step + 1), total: Double(Self.stepCount))
                        .tint(Color.ffAccent)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    Group {
                        switch step {
                        case 0: goalStep(profile: profile)
                        case 1: weightStep(profile: profile)
                        default: permissionsStep(profile: profile)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                    bottomBar(profile: profile)
                        .padding(20)
                }
                .animation(.easeInOut(duration: 0.2), value: step)
            }
        }
        .foregroundStyle(Color.ffTextPrimary)
        .onAppear {
            Analytics.track(.onboardingStarted)
            Analytics.track(.onboardingStepViewed(step: 0))
        }
    }

    // MARK: - Step 1: goal

    private func goalStep(profile: UserProfile) -> some View {
        let selected = goalSelection ?? profile.goal
        return List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: headerIconSize))
                        .foregroundStyle(Color.ffAccent)
                        .accessibilityHidden(true)
                    Text("Know your deficit.")
                        .font(.system(size: heroTitleSize, weight: .bold))
                    Text("What is your goal?")
                        .font(.ff(.title2, weight: .semibold))
                    Text("Your goal sets your daily calorie target.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            ForEach(GoalType.allCases, id: \.rawValue) { g in
                Button {
                    goalSelection = g
                    profile.goalRaw = g.rawValue
                    if g == .lose && profile.rateKgPerWeek >= 0 { profile.rateKgPerWeek = -0.5 }
                    if g == .gain && profile.rateKgPerWeek <= 0 { profile.rateKgPerWeek = 0.25 }
                    if g == .maintain || g == .recomp { profile.rateKgPerWeek = 0 }
                    // Commit the choice now, not at the end of
                    // onboarding: an unsaved edit is exactly what a
                    // store sync can overwrite before the choice
                    // ever reaches the calorie target.
                    try? context.save()
                    Haptics.tap()
                } label: {
                    HStack {
                        Text(g.displayName)
                            .font(.ff(.headline))
                            .foregroundStyle(Color.ffTextPrimary)
                        Spacer()
                        if selected == g {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.ffAccent)
                                .accessibilityHidden(true)
                        }
                    }
                    // The whole row must be the hit area. With
                    // .buttonStyle(.plain) inside a List, hit
                    // testing follows the label's drawn content:
                    // the empty middle of the row and the trailing
                    // space where the checkmark sits on the selected
                    // row are not tappable, so on a real device most
                    // of an unselected row swallows the tap and the
                    // selection never changes (user report, Dec 6,
                    // 2026: only the selected row, "Maintain",
                    // responded). The frame makes the label span the
                    // row and contentShape makes all of it tappable.
                    // The vertical padding is part of the label, so
                    // the full height of the bar selects too: the
                    // owner's rule is that tapping any part of a
                    // goal bar selects that goal.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.goal.\(g.rawValue)")
                .accessibilityAddTraits(selected == g ? .isSelected : [])
            }
            if selected == .lose || selected == .gain {
                // The pace is stored in kg per week, but it is
                // shown and stepped in the user's own unit: pounds
                // per week for a pounds user, on a quarter-pound
                // grid, so the number on screen is always the
                // number that gets stored (owner report, Dec 6,
                // 2026: the screen showed "0.9 kg per week" to a
                // pounds user). A kg user keeps the 0.05 grid.
                let unit = profile.unit
                let paceStep = unit == .lb ? 0.25 : 0.05
                let paceDisplay = (WeightUnit.display(fromKg: abs(profile.rateKgPerWeek), unit: unit) / paceStep).rounded() * paceStep
                // Gaining tops out lower than losing: a lean gain
                // is up to about half a percent of body weight a
                // week, a muscle-sparing loss up to about 1 percent.
                let maxKg = selected == .gain ? 0.5 : 1.0
                let paceRange = unit == .lb
                    ? 0.25...(selected == .gain ? 1.0 : 2.25)
                    : 0.1...maxKg
                Section("How fast?") {
                    HStack {
                        Text("\(paceText(paceDisplay)) \(unit == .lb ? "lb" : "kg") per week")
                        Spacer()
                        Stepper("", value: Binding(
                            get: { paceDisplay },
                            set: {
                                // Convert the displayed pace back to
                                // kg exactly, clamped to the allowed
                                // range, so what he sees is what is
                                // stored.
                                let kg = min(maxKg, max(0.1, WeightUnit.kg(from: $0, unit: unit)))
                                profile.rateKgPerWeek = selected == .lose ? -kg : kg
                                // Same write-through rule as the goal
                                // tap above: commit the rate now, not
                                // at the end of onboarding.
                                try? context.save()
                            }),
                                in: paceRange, step: paceStep)
                        .labelsHidden()
                    }
                    Text(paceCaption(displayPace: paceDisplay, unit: unit, goal: selected))
                        .font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear { if goalSelection == nil { goalSelection = profile.goal } }
    }

    /// A pace value with up to two decimals and no trailing
    /// zeros: 2 renders "2", 1.5 renders "1.5", 1.25 renders
    /// "1.25". Quarter-pound steps need the second decimal; a
    /// one-decimal format would show 1.25 as "1.2" while the
    /// stepper holds 1.25.
    private func paceText(_ value: Double) -> String {
        var s = String(format: "%.2f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// The caption under the pace stepper describes the pace
    /// actually selected, tiered by its size. Tiers are judged on
    /// the kg pace the display value converts back to, so both
    /// units land in the same tiers.
    private func paceCaption(displayPace: Double, unit: WeightUnit, goal: GoalType) -> String {
        let kg = WeightUnit.kg(from: displayPace, unit: unit)
        if goal == .gain {
            switch kg {
            case ...0.25: return "A lean pace that keeps fat gain small."
            default: return "The upper end of a lean gain. Faster than this adds mostly fat."
            }
        }
        switch kg {
        case ...0.25: return "A gentle pace that is easy to keep up."
        case ...0.5: return "A steady pace most people can keep up."
        case ...0.75: return "A strong, sustainable pace for most people."
        default: return "The fastest pace FuelForm uses. It takes real commitment."
        }
    }

    // MARK: - Step 2: weight

    private func weightStep(profile: UserProfile) -> some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What do you weigh?")
                        .font(.ff(.title2, weight: .bold))
                    Text("Your targets are calculated from your weight. It stays on your device.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            }
            Section("Current weight (\(profile.unit == .lb ? "lb" : "kg"))") {
                // The prompt must read as an empty field, never as a
                // typed value. A numeric placeholder ("180" / "82")
                // rendered in the same semibold title3 as real input,
                // so it looked pre-filled and Continue silently
                // skipped weight. "Enter weight" in muted regular
                // type is unmistakably a prompt; typed digits stay
                // semibold primary text.
                TextField(
                    text: $weightText,
                    prompt: Text("Enter weight")
                        .font(.ff(.title3, weight: .regular))
                        .foregroundStyle(Color.ffTextSecondary)
                ) {
                    Text("Current weight")
                }
                .keyboardType(.decimalPad)
                .font(.ff(.title3, weight: .semibold))
                .accessibilityLabel("Current weight")
                .accessibilityIdentifier("onboarding.weightField")
                .onChange(of: weightText) { _, _ in weightError = "" }
            }
            Section("Units") {
                Picker("Weight unit", selection: Binding(
                    get: { profile.unitRaw },
                    set: {
                        profile.unitRaw = $0
                        try? context.save()
                    })) {
                    Text("lb").tag(WeightUnit.lb.rawValue)
                    Text("kg").tag(WeightUnit.kg.rawValue)
                }
                .pickerStyle(.segmented)
            }
            if !weightError.isEmpty {
                Section {
                    Text(weightError)
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffWarning)
                }
            }
            Section {
                Picker("Sex", selection: aboutBinding(profile, \.sexRaw)) {
                    Text("Male").tag(SexType.male.rawValue)
                    Text("Female").tag(SexType.female.rawValue)
                }
                .accessibilityIdentifier("onboarding.sex")
                Picker("Age", selection: aboutBinding(profile, \.age)) {
                    ForEach(13...100, id: \.self) { Text("\($0)").tag($0) }
                }
                .accessibilityIdentifier("onboarding.age")
                // Feet and inches for a pounds user, centimeters for
                // a kilograms user; stored in cm either way.
                if profile.unit == .lb {
                    Picker("Height", selection: Binding(
                        get: { min(96, max(48, Int((profile.heightCm / 2.54).rounded()))) },
                        set: {
                            profile.heightCm = Double($0) * 2.54
                            try? context.save()
                        })) {
                        ForEach(48...96, id: \.self) { inches in
                            Text("\(inches / 12) ft \(inches % 12) in").tag(inches)
                        }
                    }
                    .accessibilityIdentifier("onboarding.height")
                } else {
                    Picker("Height", selection: Binding(
                        get: { min(245, max(120, Int(profile.heightCm.rounded()))) },
                        set: {
                            profile.heightCm = Double($0)
                            try? context.save()
                        })) {
                        ForEach(120...245, id: \.self) { Text("\($0) cm").tag($0) }
                    }
                    .accessibilityIdentifier("onboarding.height")
                }
            } header: {
                Text("About you")
            } footer: {
                Text("Used for your calorie and protein targets. Activity level can be set later in Profile.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            Section {
                Text("Everything here can be changed later in Profile.")
                    .font(.ff(.footnote))
                    .foregroundStyle(Color.ffTextSecondary)
            }
        }
        .scrollContentBackground(.hidden)
    }

    /// A binding to one profile field that saves on every change,
    /// the same write-through the goal step uses.
    private func aboutBinding<T>(_ profile: UserProfile,
                                 _ keyPath: ReferenceWritableKeyPath<UserProfile, T>) -> Binding<T> {
        Binding(
            get: { profile[keyPath: keyPath] },
            set: {
                profile[keyPath: keyPath] = $0
                try? context.save()
            })
    }

    /// The parsed weight in kg, or nil when the field is empty or
    /// holds something implausible. Accepts a comma decimal
    /// separator, as many locales type one.
    private func parsedWeightKg(profile: UserProfile) -> Double? {
        let cleaned = weightText
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(cleaned), value > 0 else { return nil }
        let kg = WeightUnit.kg(from: value, unit: profile.unit)
        guard kg >= 30, kg <= 400 else { return nil }
        return kg
    }

    private func weightIsValid(profile: UserProfile) -> Bool {
        if weightText.trimmingCharacters(in: .whitespaces).isEmpty {
            // Empty is not an error: it means the user is skipping
            // with Continue instead of the Skip button. Treat it as
            // a skip so Continue never traps anyone on this screen.
            return true
        }
        guard parsedWeightKg(profile: profile) != nil else {
            weightError = profile.unit == .lb
                ? "Enter a weight between 66 and 880 lb, or skip for now."
                : "Enter a weight between 30 and 400 kg, or skip for now."
            return false
        }
        return true
    }

    // MARK: - Step 3: permissions

    /// The last step has exactly two actions (audit fix, build 31):
    /// one primary, "Connect Apple Health", and one secondary,
    /// "Not now". Both end onboarding — Connect after the system
    /// request returns, Not now immediately — so there is no third
    /// "Start using FuelForm" button in the bottom bar competing
    /// with them, and no Skip beside Not now. When Health is not
    /// available on the device at all, a single "Continue" primary
    /// stands in for the pair.
    private func permissionsStep(profile: UserProfile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.system(size: headerIconSize))
                        .foregroundStyle(Color.ffAccent)
                        .accessibilityHidden(true)
                    Text("Connect Apple Health")
                        .font(.system(size: sectionTitleSize, weight: .bold))
                    Text("Health fills in your burn automatically, so there is less to log by hand.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(spacing: 0) {
                    permissionRow(symbol: "flame.fill", label: "Calories burned, active and resting")
                    permissionRow(symbol: "dumbbell.fill", label: "Workouts")
                    permissionRow(symbol: "scalemass.fill", label: "Weight and body fat")
                    permissionRow(symbol: "moon.fill", label: "Sleep from last night")
                }
                .background(Color.ffSurface)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.fill")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                        .accessibilityHidden(true)
                    Text("Your health data stays in Apple Health and on your devices. FuelForm never sells data.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !HKHealthStore.isHealthDataAvailable() {
                    Text("Apple Health is not available on this device, so this step is skipped. FuelForm still works fully without it.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.ffSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    FFPrimaryButton(title: "Continue") {
                        finish(profile: profile)
                    }
                } else {
                    VStack(spacing: 12) {
                        Button {
                            connectHealth(profile: profile)
                        } label: {
                            Group {
                                if healthRequesting {
                                    ProgressView().tint(Color.black)
                                } else {
                                    Text("Connect Apple Health")
                                        .font(.ff(.headline))
                                }
                            }
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(Color.ffAccent)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(healthRequesting)
                        Button {
                            skippedSteps.insert(2)
                            Analytics.track(.onboardingStepSkipped(step: 2))
                            finish(profile: profile)
                        } label: {
                            Text("Not now")
                                .font(.ff(.body, weight: .medium))
                                .foregroundStyle(Color.ffTextSecondary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .disabled(healthRequesting)
                    }
                    Text("You can connect or disconnect Apple Health any time in Profile.")
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
        }
    }

    private func permissionRow(symbol: String, label: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.ff(.body))
                .foregroundStyle(Color.ffAccent)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(label)
                .font(.ff(.subheadline))
                .foregroundStyle(Color.ffTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// Connect is the permissions step's primary action, and it is
    /// also the step's exit: once the system request returns —
    /// granted, denied, or dismissed — onboarding finishes and the
    /// user lands on Today. There is no further button to tap.
    private func connectHealth(profile: UserProfile) {
        guard !healthRequesting else { return }
        healthRequesting = true
        Task {
            _ = await HealthKitManager.shared.requestAuthorization()
            healthRequesting = false
            healthHandled = true
            Analytics.track(.onboardingStepCompleted(step: 2))
            await appState.health.refreshToday()
            finish(profile: profile)
        }
    }

    // MARK: - Bottom bar

    /// Steps before the last: one primary action ("Continue").
    /// The last step carries its own two actions inside the step
    /// (Connect Apple Health / Not now), so the bar shows no
    /// primary there — a third button was the duplicate-action
    /// defect the build 30 audit flagged. Steps after the first
    /// get a visible Back; every step before the last gets a
    /// visible Skip. Back only moves the step index — all input
    /// state lives in this view, so nothing typed is ever lost by
    /// going back.
    private func bottomBar(profile: UserProfile) -> some View {
        VStack(spacing: 8) {
            if step < Self.stepCount - 1 {
                FFPrimaryButton(title: "Continue") {
                    advance(profile: profile)
                }
            }
            HStack {
                if step > 0 {
                    Button {
                        weightError = ""
                        step -= 1
                        Analytics.track(.onboardingStepViewed(step: step))
                    } label: {
                        Text("Back")
                            .font(.ff(.callout, weight: .medium))
                            .foregroundStyle(Color.ffTextPrimary)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                }
                Spacer()
                if step < Self.stepCount - 1 {
                    Button {
                        skip(profile: profile)
                    } label: {
                        Text("Skip")
                            .font(.ff(.callout, weight: .medium))
                            .foregroundStyle(Color.ffTextSecondary)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip")
                }
            }
        }
    }

    private func advance(profile: UserProfile) {
        switch step {
        case 0:
            // The selection the user saw is the one that counts:
            // write it through once more on the way out, so the
            // checkmark and the stored goal can never disagree.
            if let goalSelection {
                profile.goalRaw = goalSelection.rawValue
                try? context.save()
            }
            Analytics.track(.onboardingStepCompleted(step: 0))
            step = 1
            Analytics.track(.onboardingStepViewed(step: 1))
        case 1:
            guard weightIsValid(profile: profile) else { return }
            if weightText.trimmingCharacters(in: .whitespaces).isEmpty {
                skippedSteps.insert(1)
                Analytics.track(.onboardingStepSkipped(step: 1))
            } else {
                Analytics.track(.onboardingStepCompleted(step: 1))
            }
            step = 2
            Analytics.track(.onboardingStepViewed(step: 2))
        default:
            finish(profile: profile)
        }
    }

    private func skip(profile: UserProfile) {
        skippedSteps.insert(step)
        Analytics.track(.onboardingStepSkipped(step: step))
        if step == 0 {
            step = 1
            Analytics.track(.onboardingStepViewed(step: 1))
        } else {
            // Skipping the weight step goes straight to permissions;
            // the weight can be logged later from the Log tab.
            step = 2
            Analytics.track(.onboardingStepViewed(step: 2))
        }
    }

    private func finish(profile: UserProfile) {
        if let weightKg = parsedWeightKg(profile: profile) {
            let entry = WeightEntry()
            entry.date = Date()
            entry.weightKg = weightKg
            context.insert(entry)
        }
        // Permissions were offered on step 3 of this flow, so the
        // post-onboarding Health sheet in RootView must not ask a
        // second time. Setting the flag before flipping
        // onboardingComplete keeps RootView's onChange from firing it.
        profile.healthPromptShown = true
        profile.onboardingComplete = true
        try? context.save()
        Haptics.success()
        Analytics.track(.onboardingCompleted(
            durationSeconds: Int(Date().timeIntervalSince(startedAt)),
            skippedStepCount: skippedSteps.count))
        // Onboarding ends on Today, full stop (audit fix, build
        // 31): the paywall used to open by itself here, 600 ms
        // after onboarding finished. It now opens only when the
        // user taps a Pro feature or "See FuelForm Pro plans".
    }
}
