import SwiftUI
import SwiftData

/// First-run setup: about you → activity → goal → your targets.
/// One question per step, big type, one obvious next step.
struct OnboardingView: View {
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appState: AppState
    @State private var step = 0
    @State private var weightText = ""
    @State private var heightText = ""
    @State private var aboutError = ""

    private var profile: UserProfile? { profiles.first }

    var body: some View {
        ZStack {
            Color.ffBackground.ignoresSafeArea()
            if let profile {
                VStack(spacing: 0) {
                    ProgressView(value: Double(step + 1), total: 5)
                        .tint(Color.ffAccent)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    TabView(selection: $step) {
                        welcomeStep.tag(0)
                        aboutStep(profile: profile).tag(1)
                        activityStep(profile: profile).tag(2)
                        goalStep(profile: profile).tag(3)
                        targetsStep(profile: profile).tag(4)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .animation(.easeInOut, value: step)
                    bottomBar(profile: profile)
                        .padding(20)
                }
            }
        }
        .foregroundStyle(Color.ffTextPrimary)
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Image(systemName: "flame.fill")
                .font(.system(size: 54))
                .foregroundStyle(Color.ffAccent)
            Text("Know your deficit.")
                .font(.system(size: 34, weight: .bold))
            Text("FuelForm joins your workouts, your food, Apple Health, and WHOOP into one honest number: are you in a deficit today?")
                .font(.system(size: 17))
                .foregroundStyle(Color.ffTextSecondary)
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func aboutStep(profile: UserProfile) -> some View {
        Form {
            Section("Age") {
                Stepper(value: Binding(get: { profile.age }, set: { profile.age = $0 }),
                        in: 13...100) {
                    Text("\(profile.age) years")
                }
            }
            Section("Sex (for calorie math)") {
                Picker("Sex", selection: Binding(get: { profile.sexRaw }, set: { profile.sexRaw = $0 })) {
                    Text("Male").tag(SexType.male.rawValue)
                    Text("Female").tag(SexType.female.rawValue)
                }
                .pickerStyle(.segmented)
            }
            Section("Height (cm)") {
                TextField("178", text: $heightText)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Height in centimeters")
                    .onChange(of: heightText) { _, v in
                        if let d = Double(v) { profile.heightCm = d }
                    }
            }
            Section("Current weight (\(profile.unit == .lb ? "lb" : "kg"))") {
                TextField("180", text: $weightText)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Current weight")
            }
            Section("Units") {
                Picker("Weight unit", selection: Binding(get: { profile.unitRaw }, set: { profile.unitRaw = $0 })) {
                    Text("lb").tag(WeightUnit.lb.rawValue)
                    Text("kg").tag(WeightUnit.kg.rawValue)
                }
                .pickerStyle(.segmented)
            }
            if !aboutError.isEmpty {
                Section {
                    Text(aboutError)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.ffWarning)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func activityStep(profile: UserProfile) -> some View {
        List {
            Section {
                Text("How active are you, most weeks?")
                    .font(.system(size: 22, weight: .bold))
                    .listRowBackground(Color.clear)
            }
            ForEach(ActivityLevel.allCases, id: \.rawValue) { level in
                Button {
                    profile.activityRaw = level.rawValue
                    Haptics.tap()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(level.displayName)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.ffTextPrimary)
                            Text(level.detail)
                                .font(.system(size: 14))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        Spacer()
                        if profile.activityRaw == level.rawValue {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.ffAccent)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func goalStep(profile: UserProfile) -> some View {
        List {
            Section {
                Text("What is the goal?")
                    .font(.system(size: 22, weight: .bold))
                    .listRowBackground(Color.clear)
            }
            ForEach(GoalType.allCases, id: \.rawValue) { g in
                Button {
                    profile.goalRaw = g.rawValue
                    if g == .lose && profile.rateKgPerWeek >= 0 { profile.rateKgPerWeek = -0.5 }
                    if g == .gain && profile.rateKgPerWeek <= 0 { profile.rateKgPerWeek = 0.25 }
                    if g == .maintain || g == .recomp { profile.rateKgPerWeek = 0 }
                    Haptics.tap()
                } label: {
                    HStack {
                        Text(g.displayName)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.ffTextPrimary)
                        Spacer()
                        if profile.goalRaw == g.rawValue {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.ffAccent)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            if profile.goal == .lose || profile.goal == .gain {
                Section("How fast?") {
                    HStack {
                        Text("\(abs(profile.rateKgPerWeek).ffOneDecimal) kg per week")
                        Spacer()
                        Stepper("", value: Binding(
                            get: { abs(profile.rateKgPerWeek) },
                            set: { profile.rateKgPerWeek = profile.goal == .lose ? -$0 : $0 }),
                                in: 0.1...1.0, step: 0.05)
                        .labelsHidden()
                    }
                    Text("Half a kilo a week is a strong, sustainable pace for most people.")
                        .font(.system(size: 13)).foregroundStyle(Color.ffTextSecondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func targetsStep(profile: UserProfile) -> some View {
        let weightKg = WeightUnit.kg(from: Double(weightText) ?? 0, unit: profile.unit)
        return VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text("Your starting targets")
                .font(.system(size: 28, weight: .bold))
            if weightKg > 0 {
                let t = appState.targets(profile: profile, currentWeightKg: weightKg)
                targetRow("Calories", "\(t.calories.ffRounded) kcal")
                targetRow("Protein", "\(t.protein.ffRounded) g")
                targetRow("Carbs", "\(t.carbs.ffRounded) g")
                targetRow("Fat", "\(t.fat.ffRounded) g")
                Text("Calculated from your size and activity (Mifflin-St Jeor). FuelForm adjusts these from your real weight trend as you log. You can override them any time in Profile.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.ffTextSecondary)
            } else {
                Text("Go back and enter your height and weight, and FuelForm will calculate your targets from them. Your targets are never guessed from a default weight.")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.ffTextSecondary)
            }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func targetRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 17)).foregroundStyle(Color.ffTextSecondary)
            Spacer()
            Text(value).font(.system(size: 24, weight: .bold))
        }
        .padding(14)
        .background(Color.ffSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// Height and weight are required: every target FuelForm shows is
    /// calculated from them, so onboarding must not complete on empty
    /// or implausible values (and never on a silent default weight).
    private func aboutIsValid(profile: UserProfile) -> Bool {
        let height = Double(heightText) ?? 0
        let weightKg = WeightUnit.kg(from: Double(weightText) ?? 0, unit: profile.unit)
        guard height >= 100, height <= 250 else {
            aboutError = "Enter your height in centimeters, between 100 and 250."
            return false
        }
        guard weightKg >= 30, weightKg <= 400 else {
            aboutError = "Enter your current weight so your targets can be calculated."
            return false
        }
        aboutError = ""
        profile.heightCm = height
        return true
    }

    /// Every step after the first gets a visible Back button —
    /// swiping between pages works, but a setup flow must never
    /// rely on an invisible gesture to go back.
    private func bottomBar(profile: UserProfile) -> some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button {
                    aboutError = ""
                    step -= 1
                } label: {
                    Text("Back")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.ffTextPrimary)
                        .frame(minWidth: 96, minHeight: 52)
                        .background(Color.ffSurfaceRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            nextButton(profile: profile)
        }
    }

    private func nextButton(profile: UserProfile) -> some View {
        FFPrimaryButton(title: step == 4 ? "Start using FuelForm" : "Continue") {
            if step == 1 {
                guard aboutIsValid(profile: profile) else { return }
            }
            if step < 4 {
                step += 1
            } else {
                finish(profile: profile)
            }
        }
    }

    private func finish(profile: UserProfile) {
        let weightKg = WeightUnit.kg(from: Double(weightText) ?? 0, unit: profile.unit)
        guard weightKg > 0 else {
            // Weight was cleared after the About step: send the user
            // back rather than completing with no starting weight.
            aboutError = "Enter your current weight so your targets can be calculated."
            step = 1
            return
        }
        if weightKg > 0 {
            let entry = WeightEntry()
            entry.date = Date()
            entry.weightKg = weightKg
            context.insert(entry)
        }
        profile.onboardingComplete = true
        try? context.save()
        Haptics.success()
    }
}
