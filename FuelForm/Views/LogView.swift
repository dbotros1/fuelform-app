import SwiftUI
import SwiftData

/// The one-tap meals and recipes section of the Food tab: a saved
/// meal or a recipe logs for today with a single tap. (This was a
/// section of the old Log tab, which was folded into Food.)
struct OneTapMealsSection: View {
    @Environment(\.ffLogDay) private var logDay
    @Environment(\.modelContext) private var context
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var savedMeals: [SavedMeal]
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    /// Confirmation line for the one-tap meal section, cleared a
    /// few seconds after each log.
    @State private var addedMessage: String? = nil

    var body: some View {
        if !savedMeals.isEmpty || !recipes.isEmpty {
            Section("Meals and recipes") {
                if let addedMessage {
                    // Accent checkmark, primary text: the whole line
                    // in the accent lime could not be read on the
                    // light row in light mode (owner's contrast rule,
                    // Dec 6, 2026).
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.ffAccent)
                        Text(addedMessage)
                            .foregroundStyle(Color.ffTextPrimary)
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(savedMeals, id: \.id) { m in
                    mealRow(name: m.name,
                            detail: "\(m.items.count) items",
                            kcal: m.totalNutrients.calories) {
                        logSavedMeal(m)
                    }
                }
                ForEach(recipes, id: \.id) { r in
                    mealRow(name: r.name,
                            detail: "1 serving",
                            kcal: r.perServing.calories) {
                        logRecipe(r)
                    }
                }
            }
        }
    }

    /// One tap logs the meal or recipe for today — no editor, no
    /// detour. The confirmation line in the section says what was
    /// added; a wrong tap can be deleted from the Food tab.
    private func mealRow(name: String, detail: String, kcal: Double,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.ff(.headline))
                        .foregroundStyle(Color.ffTextPrimary)
                    Text(detail).font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
                Spacer()
                Text("\(kcal.ffRounded) kcal")
                    .foregroundStyle(Color.ffTextSecondary)
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(Color.ffAccent)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(logDay.map { !Calendar.current.isDateInToday($0) } == true
                            ? "Add \(name) to this day" : "Add \(name) to today")
    }

    private func logSavedMeal(_ m: SavedMeal) {
        let now = ffLogTimestamp(logDay)
        for item in m.items {
            let e = FoodEntry()
            e.date = now
            e.dayStart = Calendar.current.startOfDay(for: now)
            e.mealRaw = m.mealRaw
            e.name = item.name
            e.servings = item.servings
            e.setNutrients(item.nutrients * item.servings)
            e.source = "meal"
            context.insert(e)
        }
        finishMealLog(name: m.name)
    }

    private func logRecipe(_ r: Recipe) {
        let now = ffLogTimestamp(logDay)
        let e = FoodEntry()
        e.date = now
        e.dayStart = Calendar.current.startOfDay(for: now)
        // The same time-of-day meal the recipe screen defaults to,
        // so a one-tap log files it the way a visit there would.
        e.mealRaw = MealType.forTime().rawValue
        e.name = r.name
        e.servings = 1
        e.setNutrients(r.perServing)
        e.source = "recipe"
        context.insert(e)
        finishMealLog(name: r.name)
    }

    private func finishMealLog(name: String) {
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        let dayWord = logDay.map { Calendar.current.isDateInToday($0) } ?? true
            ? "today" : "this day"
        let message = "\(name) added to \(dayWord)."
        addedMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if addedMessage == message { addedMessage = nil }
        }
    }
}

/// A logging action row: accent icon, title, subtitle, chevron;
/// the whole row is the tap target. Primary text, not tint, so it
/// reads in light and dark mode (owner's contrast rule).
struct FFActionRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var iconColumnWidth: CGFloat = 28

    init(_ title: String, _ subtitle: String, _ systemImage: String,
         action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Asks the Workouts tab to open an empty workout, from anywhere
/// (the Today quick-log sheet). `pending` covers a Workouts tab that
/// has not been created yet: it consumes the request when it first
/// appears. The notification also switches the tab bar to Workouts.
/// Touched only from the main thread (view actions and callbacks).
enum WorkoutStartRequest {
    static let notification = Notification.Name("ff.startEmptyWorkout")
    static var pending = false

    static func post() {
        pending = true
        NotificationCenter.default.post(name: notification, object: nil)
    }

    /// True once per request.
    static func consume() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }
}

/// The floating add (+) button. Each tab root that has one gives
/// it the label of what it adds; it never appears on pushed
/// screens, so it always matches the screen it sits on.
struct FFFloatingAddButton: View {
    let label: String
    let action: () -> Void

    init(_ label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.tap()
            action()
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
        .padding(.bottom, 20)
        .accessibilityLabel(label)
    }
}

/// The add (+) sheet for Today and for the Food tab. Today's
/// "Quick log" offers the common actions across kinds (food, a
/// workout, water, weight); the Food tab's "Add food" offers only
/// food and drink. A food sheet never shows workout actions.
struct QuickLogSheet: View {
    enum Scope { case today, food }
    let scope: Scope
    @Environment(\.dismiss) private var dismiss
    @State private var target: QuickTarget? = nil

    init(scope: Scope = .today) {
        self.scope = scope
    }

    private enum QuickTarget: Identifiable {
        case search, scanner, weight, water, quickAdd, photo
        var id: Int { hashValue }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Food") {
                    Button("Search foods") { target = .search }
                    Button("Scan barcode") { target = .scanner }
                    Button("Quick add") { target = .quickAdd }
                    Button("Log by photo") { target = .photo }
                }
                if scope == .food {
                    Section("Drinks") {
                        Button("Add water (250 ml)") { target = .water }
                    }
                } else {
                    Section("Workout") {
                        // Opens an empty workout on the Workouts tab.
                        // The request is posted only after this sheet
                        // is gone, so the workout sheet never stacks
                        // on it.
                        Button("Start a workout") {
                            WorkoutStartRequest.pending = true
                            dismiss()
                        }
                    }
                    Section("Body") {
                        Button("Add water (250 ml)") { target = .water }
                        Button("Log weight") { target = .weight }
                    }
                }
            }
            .navigationTitle(scope == .food ? "Add food" : "Quick log")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(item: $target) { t in
                switch t {
                case .search: FoodSearchView()
                case .scanner: BarcodeScannerView()
                case .weight: LogWeightView()
                case .water: WaterLogView()
                case .quickAdd: QuickAddView()
                case .photo: PhotoLogView()
                }
            }
        }
        // This is the sheet the floating plus button opens, and
        // the owner's original report (Dec 6, 2026): every row and
        // the Close button took the tab tint, the accent lime, and
        // rendered as green text on the sheet's light backing in
        // light mode — unreadable. The owner's rule: green text
        // only on a black or dark backing. A List's backing cannot
        // be darkened reliably, so the tint in this sheet is the
        // primary text color, which reads in both modes.
        .tint(Color.ffTextPrimary)
    }
}

// MARK: - Quick add

/// The fastest manual entry: a name and the macro numbers for
/// the amount eaten, saved in seconds — no search, no scan.
/// Saving logs the food for today and keeps it as a custom food
/// (one serving = the amount entered), so it can be logged again
/// from Custom foods or the Recent list.
struct QuickAddView: View {
    @Environment(\.ffLogDay) private var logDay
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var name = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var fiber = ""
    @State private var servings = "1"
    @State private var meal: MealType = .forTime()
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    /// Double-tap guard: one tap, one entry.
    @State private var saved = false
    /// Numeric entry field width; scales with Dynamic Type (A29)
    /// so digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var numFieldWidth: CGFloat = 90

    /// Typed values must never vanish silently: leaving with
    /// input present asks first (the same pattern as the weight
    /// logger's discard confirmation).
    private var hasUnsavedInput: Bool {
        ![name, calories, protein, carbs, fat, fiber]
            .allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            || servings.trimmingCharacters(in: .whitespaces) != "1"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("What did you eat?", text: $name)
                }
                Section {
                    numField("Calories (kcal)", $calories)
                    numField("Protein (g)", $protein)
                    numField("Carbs (g)", $carbs)
                    numField("Fat (g)", $fat)
                    numField("Fiber (g, optional)", $fiber)
                } header: {
                    Text("For one serving")
                }
                Section {
                    numField("Servings", $servings)
                } footer: {
                    Text("The numbers above are for one serving. They are multiplied by the servings you ate.")
                }
                Section {
                    Picker("Meal", selection: $meal) {
                        ForEach(MealType.allCases, id: \.self) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                }
                if let saveError {
                    Section {
                        Text(saveError).foregroundStyle(Color.ffWarning)
                    }
                }
                Section {
                    FFPrimaryButton(title: "Add to \(meal.displayName)") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    Text("The food is kept in your custom foods, so you can log it again without typing the numbers.")
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            .navigationTitle("Quick add")
            .ffKeyboardDone()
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
                Text("The food you entered will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
        }
        // Cancel, the Meal picker's value, and the dialog's
        // buttons take the tint; keep it the primary text color so
        // none of them render as green text on a light backing in
        // light mode (owner's contrast rule, Dec 6, 2026).
        .tint(Color.ffTextPrimary)
    }

    private func numField(_ label: String, _ binding: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", text: binding)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: numFieldWidth)
                .accessibilityLabel(label)
        }
    }

    /// Parses one numeric field. Empty means 0; anything else must
    /// be a real non-negative number (the custom food editor's
    /// rule: a typo must never silently become a 0-calorie food).
    private func parseField(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        guard let value = Double(trimmed), value >= 0 else { return nil }
        return value
    }

    private func save() {
        guard !saved else { return }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            saveError = "Give the food a name first."
            return
        }
        guard let cal = parseField(calories), let pro = parseField(protein),
              let carb = parseField(carbs), let fatV = parseField(fat),
              let fib = parseField(fiber) else {
            saveError = "Check the numbers. Every field must be a number, or left empty for 0."
            return
        }
        guard let count = Double(servings.trimmingCharacters(in: .whitespaces)),
              count > 0, count <= 100 else {
            saveError = "Servings must be a number above 0."
            return
        }
        guard cal > 0 || pro > 0 || carb > 0 || fatV > 0 else {
            saveError = "Enter at least the calories, or one macro, before saving."
            return
        }
        saved = true
        saveError = nil
        let perServing = NutrientSet(calories: cal, protein: pro, carbs: carb,
                                     fat: fatV, fiber: fib)
        let nutrients = perServing * count
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        // Keep the food for next time: one custom-food serving is
        // exactly the per serving numbers entered here (stored per 100 g with a
        // 100 g serving, so the numbers carry over unchanged).
        // A food with the same name is updated, not duplicated, so
        // logging "Protein shake" daily keeps one custom food.
        let existing = ((try? context.fetch(FetchDescriptor<CustomFood>())) ?? [])
            .first { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
        let custom = existing ?? CustomFood()
        custom.name = trimmedName
        custom.servingDescription = "1 serving"
        custom.servingGrams = 100
        custom.setPer100g(perServing)
        if existing == nil { context.insert(custom) }
        let now = ffLogTimestamp(logDay)
        let e = FoodEntry()
        e.date = now
        e.dayStart = Calendar.current.startOfDay(for: now)
        e.mealRaw = meal.rawValue
        e.name = trimmedName
        // Custom quick-add servings are 100 g each, so this is
        // also grams/100 — the same basis Recent uses to recover
        // the last logged portion.
        e.servings = count
        e.setNutrients(nutrients)
        e.source = "typed"
        context.insert(e)
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        appState.showToast("Added \(e.name)")
        Task {
            await appState.health.saveFood(calories: nutrients.calories, protein: nutrients.protein,
                                           carbs: nutrients.carbs, fat: nutrients.fat, date: now)
        }
        dismiss()
    }
}

struct WaterLogView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ffLogDay) private var logDay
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
                    let now = ffLogTimestamp(logDay)
                    let e = FoodEntry()
                    e.date = now
                    e.dayStart = Calendar.current.startOfDay(for: now)
                    e.mealRaw = MealType.snack.rawValue
                    e.name = "Water"
                    e.setNutrients(NutrientSet(waterML: ml))
                    e.source = "manual"
                    context.insert(e)
                    try? context.save()
                    if Analytics.claimFirstLog(.water) { Analytics.track(.firstLog(kind: .water)) }
                    Haptics.success()
                    appState.showToast("Added \(Int(ml.rounded())) ml water")
                    Task { await appState.health.saveWater(ml: ml, date: now) }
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
        // Cancel takes the tint; keep it the primary text color so
        // it reads on the light bar in light mode (owner's
        // contrast rule, Dec 6, 2026). The slider keeps its own
        // explicit accent tint — a filled track, not text.
        .tint(Color.ffTextPrimary)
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

    private var unit: WeightUnit { UserProfile.canonical(from: profiles)?.unit ?? .lb }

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
            .ffKeyboardDone()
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
        // Cancel and the dialog's buttons take the tint; keep it
        // the primary text color so none of them render as green
        // text on a light backing in light mode (owner's contrast
        // rule, Dec 6, 2026).
        .tint(Color.ffTextPrimary)
    }

    private func save() {
        guard !saved else { return }
        guard let value = weightText.ffNumber, value > 0, value < 1000 else {
            saveError = "Enter a weight above 0 and below 1000."
            return
        }
        // Body fat is optional, but a typed value that is not a
        // plausible percentage is reported, never dropped silently.
        var bodyFat: Double? = nil
        if !bodyFatText.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let bf = bodyFatText.ffNumber, bf > 0, bf < 80 else {
                saveError = "Enter body fat as a percent between 1 and 79, or leave it empty."
                return
            }
            bodyFat = bf / 100
        }
        saved = true
        saveError = nil
        let kg = WeightUnit.kg(from: value, unit: unit)
        let e = WeightEntry()
        e.date = Date()
        e.weightKg = kg
        e.bodyFatPct = bodyFat
        context.insert(e)
        try? context.save()
        if Analytics.claimFirstLog(.weight) { Analytics.track(.firstLog(kind: .weight)) }
        Haptics.success()
        appState.showToast("Weigh-in saved")
        Task { await appState.health.saveWeight(kg: kg, date: Date()) }
        dismiss()
    }
}
