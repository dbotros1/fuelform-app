import SwiftUI
import SwiftData

/// The Log tab: every fast way to record food, workouts, water, weight.
struct LogView: View {
    /// Icon column in the log rows; scales with Dynamic Type (A29)
    /// so the row symbols grow with the text beside them.
    @ScaledMetric(relativeTo: .body) private var iconColumnWidth: CGFloat = 28
    @State private var showTypedWorkout = false
    @State private var showTypedFood = false
    @State private var showSearch = false
    @State private var showScanner = false
    @State private var showWeight = false

    var body: some View {
        NavigationStack {
            List {
                Section("Type it") {
                    logRow("Type a workout", "Bench 185x8, 185x8, 205x5", "keyboard") {
                        showTypedWorkout = true
                    }
                    logRow("Type a meal", "2 eggs, toast with butter, coffee", "keyboard") {
                        showTypedFood = true
                    }
                }
                Section("Food") {
                    logRow("Search foods", "USDA and Open Food Facts", "magnifyingglass") {
                        showSearch = true
                    }
                    logRow("Scan barcode", "Packaged foods", "barcode.viewfinder") {
                        showScanner = true
                    }
                }
                Section("Body") {
                    logRow("Log weight", "Syncs to Apple Health", "scalemass.fill") {
                        showWeight = true
                    }
                }
            }
            .navigationTitle("Log")
            .sheet(isPresented: $showTypedWorkout) { TypedWorkoutView() }
            .sheet(isPresented: $showTypedFood) { TypedFoodView() }
            .sheet(isPresented: $showSearch) { FoodSearchView() }
            .sheet(isPresented: $showScanner) { BarcodeScannerView() }
            .sheet(isPresented: $showWeight) { LogWeightView() }
        }
    }

    private func logRow(_ title: String, _ subtitle: String, _ symbol: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.ffAccent)
                    .frame(width: iconColumnWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.ff(.headline))
                        .foregroundStyle(Color.ffTextPrimary)
                    Text(subtitle).font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(Color.ffTextSecondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// The floating "+" sheet — same actions, reachable from every tab.
struct QuickLogSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var target: QuickTarget? = nil

    private enum QuickTarget: Identifiable {
        case typedWorkout, typedFood, search, scanner, weight, water
        var id: Int { hashValue }
    }

    var body: some View {
        NavigationStack {
            List {
                Button("Type a workout") { target = .typedWorkout }
                Button("Type a meal") { target = .typedFood }
                Button("Search foods") { target = .search }
                Button("Scan barcode") { target = .scanner }
                Button("Add water (250 ml)") { target = .water }
                Button("Log weight") { target = .weight }
            }
            .navigationTitle("Quick log")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(item: $target) { t in
                switch t {
                case .typedWorkout: TypedWorkoutView()
                case .typedFood: TypedFoodView()
                case .search: FoodSearchView()
                case .scanner: BarcodeScannerView()
                case .weight: LogWeightView()
                case .water: WaterLogView()
                }
            }
        }
    }
}

struct WaterLogView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var ml: Double = 250
    /// Double-tap guard: one tap, one entry.
    @State private var added = false
    /// The amount readout is a display numeral; it scales with
    /// Dynamic Type relative to largeTitle (A29).
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize: CGFloat = 40

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("\(Int(ml)) ml")
                    .font(.system(size: amountSize, weight: .bold))
                Slider(value: $ml, in: 50...1000, step: 50)
                    .tint(Color.ffAccent)
                    .accessibilityLabel("Water amount in milliliters")
                FFPrimaryButton(title: "Add water") {
                    guard !added else { return }
                    added = true
                    let e = FoodEntry()
                    e.date = Date()
                    e.dayStart = Calendar.current.startOfDay(for: Date())
                    e.mealRaw = MealType.snack.rawValue
                    e.name = "Water"
                    e.setNutrients(NutrientSet(waterML: ml))
                    e.source = "manual"
                    context.insert(e)
                    try? context.save()
                    if Analytics.claimFirstLog(.water) { Analytics.track(.firstLog(kind: .water)) }
                    Haptics.success()
                    Task { await appState.health.saveWater(ml: ml, date: Date()) }
                    dismiss()
                }
            }
            .padding(20)
            .ffScreen()
            .navigationTitle("Water")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

struct LogWeightView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var weightText = ""
    @State private var bodyFatText = ""
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    /// Double-tap guard: one tap, one entry.
    @State private var saved = false

    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    /// Typed values must never vanish silently: leaving with input
    /// present asks first (the same pattern as the live workout
    /// logger's discard confirmation).
    private var hasUnsavedInput: Bool {
        !weightText.trimmingCharacters(in: .whitespaces).isEmpty
            || !bodyFatText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Weight (\(unit == .lb ? "lb" : "kg"))") {
                    TextField("Weight", text: $weightText)
                        .keyboardType(.decimalPad)
                        .accessibilityLabel("Weight in \(unit == .lb ? "pounds" : "kilograms")")
                }
                Section("Body fat % (optional)") {
                    TextField("Body fat", text: $bodyFatText)
                        .keyboardType(.decimalPad)
                }
                if let saveError {
                    Section {
                        Text(saveError).foregroundStyle(Color.ffWarning)
                    }
                }
                Section {
                    FFPrimaryButton(title: "Save weight") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Log weight")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this entry?", isPresented: $confirmDiscard) {
                Button("Discard entry", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("The weight you entered will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
        }
    }

    private func save() {
        guard !saved else { return }
        guard let value = Double(weightText), value > 0, value < 1000 else {
            saveError = "Enter a weight above 0 and below 1000."
            return
        }
        saved = true
        saveError = nil
        let kg = WeightUnit.kg(from: value, unit: unit)
        let e = WeightEntry()
        e.date = Date()
        e.weightKg = kg
        if let bf = Double(bodyFatText), bf > 0, bf < 80 { e.bodyFatPct = bf / 100 }
        context.insert(e)
        try? context.save()
        if Analytics.claimFirstLog(.weight) { Analytics.track(.firstLog(kind: .weight)) }
        Haptics.success()
        Task { await appState.health.saveWeight(kg: kg, date: Date()) }
        dismiss()
    }
}

// MARK: - Typed workout

struct TypedWorkoutView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var text = ""
    @State private var parsed: ParsedWorkout? = nil
    @State private var error: String? = nil
    @State private var confirmDiscard = false
    /// Double-tap guard: one tap, one entry.
    @State private var saved = false

    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    /// Typed text must never vanish silently: leaving with input
    /// present asks first (the same pattern as the live workout
    /// logger's discard confirmation).
    private var hasUnsavedInput: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Describe your workout") {
                    TextField("bench 185x8, 185x8, 205x5", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityLabel("Workout description")
                    Button("Parse") { parse() }
                        .font(.ff(.headline))
                }
                if let error {
                    Section { Text(error).foregroundStyle(Color.ffWarning) }
                }
                if let parsed {
                    Section("Check it, then save") {
                        if parsed.exercises.isEmpty {
                            Text("Nothing could be read from that text. Try “bench 185x8” or “ran 3 miles 27 min”.")
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        ForEach(parsed.exercises.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(parsed.exercises[i].name)
                                    .font(.ff(.headline))
                                ForEach(parsed.exercises[i].sets.indices, id: \.self) { j in
                                    Text(setDescription(parsed.exercises[i].sets[j]))
                                        .font(.ff(.subheadline))
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                            }
                        }
                        if !parsed.unparsedRemainder.isEmpty {
                            Text("Could not read: \(parsed.unparsedRemainder)")
                                .font(.ff(.footnote))
                                .foregroundStyle(Color.ffWarning)
                        }
                        Button("Save workout") { save(parsed) }
                            .font(.ff(.headline))
                    }
                }
            }
            .navigationTitle("Type a workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard) {
                Button("Discard workout", role: .destructive) {
                    EntryDraftStore.clearWorkoutText()
                    dismiss()
                }
                Button("Keep editing") {}
            } message: {
                Text("The workout text you typed will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
            // The draft is persisted on every edit and restored on
            // open, so killing the app mid-entry loses nothing.
            .onAppear { text = EntryDraftStore.workoutText() }
            .onChange(of: text) { _, newValue in
                EntryDraftStore.saveWorkoutText(newValue)
            }
        }
    }

    private func setDescription(_ s: ParsedSet) -> String {
        if let d = s.distanceKm {
            let mins = (s.durationSec ?? 0) / 60
            return "\(d.ffOneDecimal) km · \(Int(mins)) min"
        }
        let w = s.weightKg.map { "\(WeightUnit.display(fromKg: $0, unit: unit).ffRounded) \(unit == .lb ? "lb" : "kg")" } ?? "bodyweight"
        return "\(w) × \(s.reps ?? 0)"
    }

    private func parse() {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsed = nil
            error = "Type a workout first, for example bench 185x8."
            return
        }
        let result = WorkoutParser.parse(text, inputUnit: unit)
        parsed = result
        error = nil
    }

    private func save(_ parsed: ParsedWorkout) {
        guard !saved else { return }
        guard !parsed.exercises.isEmpty else { return }
        saved = true
        let now = Date()
        let duration = parsed.totalDurationSec
            ?? parsed.exercises.flatMap(\.sets).compactMap(\.durationSec).reduce(0, +)
        let session = WorkoutSession()
        session.startDate = now.addingTimeInterval(-max(duration, 0))
        session.endDate = now
        session.title = parsed.exercises.first?.name ?? "Workout"
        session.source = "typed"
        session.notes = text
        context.insert(session)
        var idx = 0
        for ex in parsed.exercises {
            for s in ex.sets {
                let e = ExerciseSetEntry()
                e.exerciseName = ex.name
                e.muscleGroup = ExerciseDatabase.shared.muscleGroup(forExercise: ex.name)
                e.reps = s.reps
                e.weightKg = s.weightKg
                e.durationSec = s.durationSec
                e.distanceKm = s.distanceKm
                e.rpe = s.rpe
                e.orderIndex = idx
                e.session = session
                idx += 1
                context.insert(e)
                session.sets?.append(e)
            }
        }
        try? context.save()
        if Analytics.claimFirstLog(.workout) { Analytics.track(.firstLog(kind: .workout)) }
        Haptics.success()
        Task {
            if let uuid = await appState.health.saveWorkout(
                activityName: session.title, start: session.startDate,
                end: session.endDate, activeCalories: nil) {
                session.externalID = uuid
                try? context.save()
            }
        }
        EntryDraftStore.clearWorkoutText()
        dismiss()
    }
}

// MARK: - Typed food

struct TypedFoodView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var text = ""
    @State private var meal: MealType = .lunch
    @State private var items: [ParsedFoodItem] = []
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    /// Double-tap guard: one tap, one entry.
    @State private var saved = false

    /// Typed text and parsed items must never vanish silently:
    /// leaving with input present asks first (the same pattern as
    /// the live workout logger's discard confirmation).
    private var hasUnsavedInput: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !items.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Describe your meal") {
                    TextField("2 eggs, toast with butter, black coffee", text: $text, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityLabel("Meal description")
                    Picker("Meal", selection: $meal) {
                        ForEach(MealType.allCases, id: \.self) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    Button("Parse") { items = FoodParser.parse(text) }
                        .font(.ff(.headline))
                }
                if !items.isEmpty {
                    Section("Check it, then save") {
                        ForEach(items.indices, id: \.self) { i in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(items[i].name.capitalized)
                                        .font(.ff(.callout, weight: .medium))
                                    Text(items[i].confidence == 0
                                         ? "Not in the built-in list — search to add nutrition"
                                         : "\(items[i].nutrients.calories.ffRounded) kcal · P \(items[i].nutrients.protein.ffRounded) · C \(items[i].nutrients.carbs.ffRounded) · F \(items[i].nutrients.fat.ffRounded)")
                                        .font(.ff(.footnote))
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                                Spacer()
                                Stepper(value: Binding(
                                    get: { items[i].quantity },
                                    set: { newQ in
                                        let old = items[i].quantity
                                        guard old > 0 else { return }
                                        items[i].nutrients = items[i].nutrients * (newQ / old)
                                        items[i].quantity = newQ
                                    }), in: 0.25...20, step: 0.25) {
                                    Text("\(items[i].quantity, specifier: "%.2g")")
                                }
                                .accessibilityLabel("Quantity for \(items[i].name)")
                            }
                        }
                        if let saveError {
                            Text(saveError).foregroundStyle(Color.ffWarning)
                        }
                        Button("Save meal") { save() }
                            .font(.ff(.headline))
                    }
                }
            }
            .navigationTitle("Type a meal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this meal?", isPresented: $confirmDiscard) {
                Button("Discard meal", role: .destructive) {
                    EntryDraftStore.clearMealText()
                    dismiss()
                }
                Button("Keep editing") {}
            } message: {
                Text("The meal text you typed will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
            // The draft is persisted on every edit and restored on
            // open, so killing the app mid-entry loses nothing.
            .onAppear { text = EntryDraftStore.mealText() }
            .onChange(of: text) { _, newValue in
                EntryDraftStore.saveMealText(newValue)
            }
        }
    }

    private func save() {
        guard !saved else { return }
        guard items.contains(where: { $0.confidence > 0 }) else {
            saveError = "Nothing here has nutrition yet. Search to add the unknown items, or edit the description."
            return
        }
        saved = true
        saveError = nil
        let now = Date()
        var totals = NutrientSet()
        for item in items where item.confidence > 0 {
            let e = FoodEntry()
            e.date = now
            e.dayStart = Calendar.current.startOfDay(for: now)
            e.mealRaw = meal.rawValue
            e.name = item.name.capitalized
            e.servings = item.quantity
            e.setNutrients(item.nutrients)
            e.source = "typed"
            context.insert(e)
            totals = totals + item.nutrients
        }
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        if totals.calories > 0 {
            Task {
                await appState.health.saveFood(calories: totals.calories, protein: totals.protein,
                                               carbs: totals.carbs, fat: totals.fat, date: now)
            }
        }
        EntryDraftStore.clearMealText()
        dismiss()
    }
}
