import SwiftUI
import SwiftData
import VisionKit
import Vision
import PhotosUI
import UIKit

struct NutritionView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \FoodEntry.date) private var allFood: [FoodEntry]
    @State private var day: Date = Calendar.current.startOfDay(for: Date())
    @State private var showSearch = false
    /// The meal a tapped "Nothing logged" row adds to.
    @State private var searchMeal: MealType? = nil
    @State private var showScanner = false
    @State private var showQuickAdd = false
    @State private var showPhotoLog = false
    @State private var showAddFood = false
    @State private var editing: FoodEntry? = nil
    @Query(sort: \SavedMeal.createdAt) private var savedMeals: [SavedMeal]
    /// The meal being named, and the name as typed.
    @State private var namingMeal: MealType? = nil
    @State private var mealName = ""
    @State private var mealNameError = false
    @State private var copyMessage: String? = nil

    private var entries: [FoodEntry] {
        allFood.filter { Calendar.current.isDate($0.dayStart, inSameDayAs: day) }
    }
    private var totals: NutrientSet {
        entries.reduce(NutrientSet()) { $0 + $1.nutrients }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            List {
                Section {
                    HStack {
                        Button { shiftDay(-1) } label: {
                            Image(systemName: "chevron.left")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Previous day")
                        Spacer()
                        Text(day, format: .dateTime.weekday(.wide).month().day())
                            .font(.ff(.headline))
                        Spacer()
                        Button { shiftDay(1) } label: {
                            Image(systemName: "chevron.right")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Next day")
                    }
                    HStack(spacing: 16) {
                        Text("\(totals.calories.ffRounded) kcal").fontWeight(.bold)
                        Text("P \(totals.protein.ffRounded)").foregroundStyle(Color.ffProtein)
                        Text("C \(totals.carbs.ffRounded)").foregroundStyle(Color.ffCarbs)
                        Text("F \(totals.fat.ffRounded)").foregroundStyle(Color.ffFat)
                    }
                    .font(.ff(.subheadline))
                }
                // Every way to log food, at the top of the Food tab
                // (these were the old Log tab's food rows).
                Section("Add food") {
                    FFActionRow("Search foods", "Find a food and log it", "magnifyingglass") {
                        showSearch = true
                    }
                    FFActionRow("Scan barcode", "Packaged foods", "barcode.viewfinder") {
                        showScanner = true
                    }
                    FFActionRow("Quick add", "Type calories", "square.and.pencil") {
                        showQuickAdd = true
                    }
                    FFActionRow("Log by photo", MealPhotoCopy.actionSubtitle, "camera.fill") {
                        showPhotoLog = true
                    }
                }
                OneTapMealsSection()
                ForEach(MealType.allCases, id: \.self) { meal in
                    Section(meal.displayName) {
                        let mealEntries = entries.filter { $0.meal == meal && !$0.isWaterOnly }
                        if mealEntries.isEmpty {
                            // Tapping the empty meal opens food
                            // search, filing the food under this meal.
                            Button {
                                searchMeal = meal
                            } label: {
                                HStack {
                                    Text("Nothing logged").foregroundStyle(Color.ffTextSecondary)
                                    Spacer()
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(Color.ffAccent)
                                        .accessibilityHidden(true)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add food to \(meal.displayName)")
                        }
                        ForEach(mealEntries, id: \.id) { e in
                            // Tap to fix a logged food: name, meal,
                            // amount, calories, and macros.
                            // A tap gesture, not a Button: the row's
                            // name and calories stay separate texts
                            // for VoiceOver and the UI tests.
                            HStack {
                                Text(e.name)
                                Spacer()
                                Text("\(e.calories.ffRounded) kcal")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { editing = e }
                            .accessibilityAction(named: "Edit") { editing = e }
                        }
                        .onDelete { idx in
                            idx.map { mealEntries[$0] }.forEach { context.delete($0) }
                            try? context.save()
                            Haptics.tap()
                            AppState.shared.showToast("Food deleted")
                        }
                        // Name the meal to keep it as a saved meal
                        // for any other day; it stays in step with
                        // this day's foods on its own.
                        if !mealEntries.isEmpty {
                            let linked = linkedMeal(meal)
                            Button {
                                mealName = linked?.name ?? ""
                                namingMeal = meal
                            } label: {
                                Label(linked.map { "Saved as \($0.name)" } ?? "Name this meal",
                                      systemImage: linked == nil ? "bookmark" : "bookmark.fill")
                                    .font(.ff(.subheadline))
                            }
                            .accessibilityHint("Saves this meal so you can add it on another day")
                        }
                    }
                }
                Section {
                    Button {
                        copyYesterday()
                    } label: {
                        Label("Copy yesterday's meals", systemImage: "doc.on.doc.fill")
                    }
                    if let copyMessage {
                        Text(copyMessage)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    NavigationLink { FoodLibraryView(day: day) } label: {
                        Label("Library", systemImage: "books.vertical.fill")
                    }
                }
            }
            // Extra scroll room so the last library row can rest
            // fully above the add (+) band and the tab bar.
            .contentMargins(.bottom, 16, for: .scrollContent)
            // The add (+) button sits in a fixed band below the
            // list (audit fix, build 31): as an overlay — and
            // later in a safe-area inset — it floated over the
            // meal rows beneath it (the Breakfast row's calorie
            // text in the build 30 and first build 31 stills).
            // In the band, no row can ever slide under it.
            FFAddButtonBand {
                FFFloatingAddButton("Add food") { showAddFood = true }
            }
            }
            .navigationTitle("Food")
            .sheet(isPresented: $showAddFood) {
                QuickLogSheet(scope: .food)
                    // Full height: every option is on screen at
                    // once, nothing hides below a half-height fold.
            }
            .sheet(isPresented: $showSearch) { FoodSearchView() }
            .sheet(item: $searchMeal) { meal in FoodSearchView(meal: meal) }
            .sheet(isPresented: $showScanner) { BarcodeScannerView() }
            .sheet(isPresented: $showQuickAdd) { QuickAddView() }
            .sheet(isPresented: $showPhotoLog) { PhotoLogView() }
            .sheet(item: $editing) { entry in EditFoodEntryView(entry: entry) }
            // Every add on this tab files on the day shown, so
            // stepping back to yesterday and adding fills yesterday.
            .environment(\.ffLogDay, day)
            .alert("Name this meal", isPresented: Binding(
                get: { namingMeal != nil },
                set: { if !$0 { namingMeal = nil } })) {
                TextField("Usual breakfast", text: $mealName)
                Button("Save") {
                    let trimmed = mealName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        mealNameError = true
                        let meal = namingMeal
                        namingMeal = nil
                        DispatchQueue.main.async { namingMeal = meal }
                        return
                    }
                    if let meal = namingMeal { nameMeal(meal, trimmed) }
                    namingMeal = nil
                }
                Button("Cancel", role: .cancel) { namingMeal = nil }
            } message: {
                Text(mealNameError
                     ? "Enter a name to save this meal."
                     : "It is kept in Saved meals, so you can add it on any day.")
            }
            .onAppear { syncNamedMeals() }
            .onChange(of: entrySignature) { _, _ in syncNamedMeals() }
        }
    }

    /// Changes whenever a food on the shown day is added, edited,
    /// moved to another meal, or removed.
    private var entrySignature: [String] {
        entries.map { "\($0.id)|\($0.mealRaw)|\($0.name)|\($0.calories)|\($0.protein)|\($0.carbs)|\($0.fat)" }
    }

    private func linkedMeal(_ meal: MealType) -> SavedMeal? {
        savedMeals.first {
            $0.mealRaw == meal.rawValue
                && $0.sourceDayStart.map { Calendar.current.isDate($0, inSameDayAs: day) } == true
        }
    }

    private func items(for meal: MealType) -> [SavedMealItem] {
        // Entry nutrients are already totals, so servings = 1 keeps
        // re-logging exact (same as SavedMealsView.saveMeal).
        entries.filter { $0.meal == meal && !$0.isWaterOnly }
            .map { SavedMealItem(name: $0.name, servings: 1, nutrients: $0.nutrients) }
    }

    /// Names a meal of the shown day. A saved meal already linked to
    /// it, or one with the same name, is updated instead of adding a
    /// second copy.
    private func nameMeal(_ meal: MealType, _ typed: String) {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = items(for: meal)
        guard !name.isEmpty, !current.isEmpty else { return }
        let target = linkedMeal(meal)
            ?? savedMeals.first { $0.name.lowercased() == name.lowercased() }
        let m: SavedMeal
        if let target {
            m = target
        } else {
            m = SavedMeal()
            context.insert(m)
        }
        m.name = name
        m.mealRaw = meal.rawValue
        m.sourceDayStart = day
        m.items = current
        try? context.save()
        Haptics.success()
    }

    /// Keeps every saved meal named on the shown day equal to that
    /// day's foods. A meal emptied out keeps its last items, so a
    /// saved meal is never lost by clearing the day.
    private func syncNamedMeals() {
        var changed = false
        for meal in MealType.allCases {
            guard let m = linkedMeal(meal) else { continue }
            let current = items(for: meal)
            if !current.isEmpty && m.items != current {
                m.items = current
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    private func shiftDay(_ n: Int) {
        day = Calendar.current.date(byAdding: .day, value: n, to: day) ?? day
    }

    private func copyYesterday() {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: day) else { return }
        let source = allFood.filter { Calendar.current.isDate($0.dayStart, inSameDayAs: yesterday) }
        guard !source.isEmpty else {
            copyMessage = "Nothing logged yesterday."
            return
        }
        copyMessage = nil
        for e in source {
            let copy = FoodEntry()
            copy.date = day.addingTimeInterval(e.date.timeIntervalSince(e.dayStart))
            copy.dayStart = day
            copy.mealRaw = e.mealRaw
            copy.name = e.name
            copy.servings = e.servings
            copy.setNutrients(e.nutrients)
            copy.source = "manual"
            context.insert(copy)
        }
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
    }
}

/// Custom foods, recipes, and saved meals. Kept off the Food tab
/// so today's meals and Search stay on the first screen.
struct FoodLibraryView: View {
    let day: Date

    var body: some View {
        List {
            NavigationLink { CustomFoodsView() } label: {
                Label("Custom foods", systemImage: "plus.square.fill")
            }
            NavigationLink { RecipesView() } label: {
                Label("Recipes", systemImage: "book.pages.fill")
            }
            NavigationLink { SavedMealsView(day: day) } label: {
                Label("Saved meals", systemImage: "bookmark.fill")
            }
        }
        .navigationTitle("Library")
    }
}

extension FoodSearchResult {
    /// A stored custom food as an add-food result, so custom foods
    /// open in the same amount editor as search results.
    init(customFood food: CustomFood) {
        self.init(
            id: "custom:\(food.id)",
            name: food.name,
            brand: food.brand,
            barcode: food.barcode,
            per100g: food.per100g,
            servingDescription: food.servingDescription,
            servingGrams: food.servingGrams)
    }
}

// MARK: - Search + add

/// Edits one logged food. Changing the amount rescales calories
/// and every macro from the values the entry had when the editor
/// opened; any number can also be corrected by hand. Leaving with
/// changes asks first, so an edit is never lost silently.
struct EditFoodEntryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    private let entry: FoodEntry
    private let baseGrams: Double
    private let baseNutrients: NutrientSet
    @State private var name: String
    @State private var meal: MealType
    @State private var grams: Double
    @State private var calories: String
    @State private var protein: String
    @State private var carbs: String
    @State private var fat: String
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @ScaledMetric(relativeTo: .body) private var numFieldWidth: CGFloat = 90

    init(entry: FoodEntry) {
        self.entry = entry
        let recovered = FoodAPI.loggedGrams(
            servings: entry.servings,
            nutrients: entry.nutrients)
        self.baseGrams = recovered > 0 ? recovered : 100
        self.baseNutrients = entry.nutrients
        _name = State(initialValue: entry.name)
        _meal = State(initialValue: entry.meal)
        _grams = State(initialValue: recovered > 0 ? recovered : 100)
        _calories = State(initialValue: Self.text(entry.calories))
        _protein = State(initialValue: Self.text(entry.protein))
        _carbs = State(initialValue: Self.text(entry.carbs))
        _fat = State(initialValue: Self.text(entry.fat))
    }

    private static func text(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(format: "%.1f", r)
    }

    private var hasChanges: Bool {
        name != entry.name || meal != entry.meal || abs(grams - baseGrams) > 0.5
            || calories != Self.text(entry.calories) || protein != Self.text(entry.protein)
            || carbs != Self.text(entry.carbs) || fat != Self.text(entry.fat)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Food name", text: $name)
                }
                Section {
                    Stepper(value: $grams, in: 1...2000, step: 5) {
                        Text("\(Int(grams.rounded())) g")
                    }
                    .onChange(of: grams) { _, newValue in rescale(to: newValue) }
                    .accessibilityLabel("Amount in grams")
                } header: {
                    Text("Amount")
                } footer: {
                    Text("Changing grams rescales calories and macros.")
                }
                Section("For the amount you ate") {
                    numField("Calories (kcal)", $calories)
                    numField("Protein (g)", $protein)
                    numField("Carbs (g)", $carbs)
                    numField("Fat (g)", $fat)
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
                    FFPrimaryButton(title: "Save changes") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    Button("Delete this food", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle("Edit food")
            .navigationBarTitleDisplayMode(.inline)
            .ffKeyboardDone()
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
            } message: {
                Text("The food stays as it was logged.")
            }
            .confirmationDialog("Delete this food?", isPresented: $confirmDelete) {
                Button("Delete food", role: .destructive) {
                    context.delete(entry)
                    try? context.save()
                    Haptics.tap()
                    AppState.shared.showToast("Food deleted")
                    dismiss()
                }
                Button("Keep it") {}
            }
            .interactiveDismissDisabled(hasChanges)
        }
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

    private func rescale(to newGrams: Double) {
        let f = newGrams / baseGrams
        calories = Self.text(baseNutrients.calories * f)
        protein = Self.text(baseNutrients.protein * f)
        carbs = Self.text(baseNutrients.carbs * f)
        fat = Self.text(baseNutrients.fat * f)
    }

    private func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if t.isEmpty { return 0 }
        guard let v = Double(t), v >= 0 else { return nil }
        return v
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            saveError = "Give the food a name first."
            return
        }
        guard let cal = parse(calories), let pro = parse(protein),
              let carb = parse(carbs), let fatV = parse(fat) else {
            saveError = "Check the numbers. Every field must be a number, or left empty for 0."
            return
        }
        guard cal > 0 || pro > 0 || carb > 0 || fatV > 0 else {
            saveError = "Enter at least the calories, or one macro."
            return
        }
        // Fiber, sugar, sodium, and water follow the amount.
        let f = grams / baseGrams
        entry.name = trimmed
        entry.mealRaw = meal.rawValue
        // Store grams/100 so Recent recovers the same portion.
        entry.servings = grams / 100.0
        entry.calories = cal
        entry.protein = pro
        entry.carbs = carb
        entry.fat = fatV
        entry.fiber = baseNutrients.fiber * f
        entry.sugar = baseNutrients.sugar * f
        entry.sodium = baseNutrients.sodium * f
        entry.waterML = baseNutrients.waterML * f
        try? context.save()
        Haptics.success()
        AppState.shared.showToast("Food updated")
        dismiss()
    }
}

struct FoodSearchView: View {
    /// Set when opened from a meal: every food added files there.
    var meal: MealType? = nil
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \FoodEntry.date, order: .reverse) private var loggedEntries: [FoodEntry]
    @Query(sort: \CustomFood.name) private var customFoods: [CustomFood]
    @State private var query = ""
    @State private var results: [FoodSearchResult] = []
    @State private var searching = false
    @State private var errorText: String? = nil
    @State private var selected: FoodSearchResult? = nil
    /// The no-results state is its own flag, not the error text:
    /// it carries the "Create a custom food" button, and clearing
    /// the query must clear it (audit fix, build 31 — the plain
    /// error text used to stay on screen after the query was
    /// cleared, floating over the returning Recent list).
    @State private var showNoMatches = false
    @State private var creatingCustomFood = false
    @State private var searchTask: Task<Void, Never>? = nil

    /// One row of the Recent section: the food as an add-food
    /// result, plus the calories of one serving as last logged,
    /// which is what the row shows.
    private struct RecentFood: Identifiable {
        let result: FoodSearchResult
        let servingKcal: Double
        var id: String { result.id }
    }

    /// The most recently logged foods, newest first, one row per
    /// food. Water-only logs are not foods and never appear. A tap
    /// reopens the amount editor for that food.
    private var recentItems: [RecentFood] {
        var seen = Set<String>()
        var items: [RecentFood] = []
        for entry in loggedEntries {
            guard !entry.isWaterOnly, !entry.name.isEmpty else { continue }
            let key = entry.barcode ?? entry.name.lowercased()
            guard seen.insert(key).inserted else { continue }
            items.append(recentItem(for: entry))
            if items.count >= 10 { break }
        }
        return items
    }

    private func recentItem(for entry: FoodEntry) -> RecentFood {
        // Rebuild true per-100 g nutrients and the last logged
        // gram amount. Build 31 stored the portion totals as
        // per-100 g with a 100 g serving, so a 150 g / 123 kcal
        // yogurt displayed 123 kcal but re-logging (or changing
        // grams) scaled from the fake density. The row still
        // shows the entry's own calories; the editor now opens
        // on the recovered grams with real per-100 g math.
        let custom = matchingCustomFood(for: entry)
        let rebuilt = FoodAPI.recentSearchResult(
            entryID: entry.id,
            name: entry.name,
            barcode: entry.barcode,
            servings: entry.servings,
            nutrients: entry.nutrients,
            customServingGrams: custom?.servingGrams,
            customPer100g: custom?.per100g
        )
        return RecentFood(result: rebuilt.result, servingKcal: rebuilt.loggedCalories)
    }

    /// Custom foods carry the original serving weight, which
    /// recovers grams for older logs. Match barcode first, then
    /// name (quick add foods often have no barcode).
    private func matchingCustomFood(for entry: FoodEntry) -> CustomFood? {
        if let barcode = entry.barcode, !barcode.isEmpty,
           let byBarcode = customFoods.first(where: { FoodAPI.sameBarcode($0.barcode, barcode) }) {
            return byBarcode
        }
        return customFoods.first {
            $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if searching { ProgressView("Searching USDA and Open Food Facts…") }
                if query.trimmingCharacters(in: .whitespaces).isEmpty && recentItems.isEmpty && !searching {
                    Text("Type a food name to search.")
                        .foregroundStyle(Color.ffTextSecondary)
                }
                if query.trimmingCharacters(in: .whitespaces).isEmpty && !recentItems.isEmpty {
                    Section("Recent") {
                        ForEach(recentItems) { item in
                            Button { selected = item.result } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.result.name).foregroundStyle(Color.ffTextPrimary)
                                        Text(item.result.brand ?? item.result.servingDescription ?? "")
                                            .font(.ff(.footnote))
                                            .foregroundStyle(Color.ffTextSecondary)
                                    }
                                    Spacer()
                                    Text("\(item.servingKcal.ffRounded) kcal")
                                        .font(.ff(.footnote))
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                                // Whole row is the tap target, as
                                // with the search results below.
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if showNoMatches && !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No matches. Try a simpler name, or create a custom food.")
                            .foregroundStyle(Color.ffWarning)
                        // Offered in the message, so it is a real
                        // button (audit fix, build 31), not just
                        // words: it opens the custom food editor.
                        Button {
                            creatingCustomFood = true
                        } label: {
                            Text("Create a custom food")
                                .font(.ff(.callout, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Create a custom food")
                    }
                } else if let errorText {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorText).foregroundStyle(Color.ffWarning)
                        Button("Try again") { Task { await runSearch() } }
                            .font(.ff(.callout, weight: .semibold))
                            .frame(minHeight: 44)
                    }
                }
                ForEach(results) { r in
                    Button { selected = r } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).foregroundStyle(Color.ffTextPrimary)
                                Text([r.preparation, r.brand ?? r.servingDescription]
                                        .compactMap { $0 }.joined(separator: " · "))
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                            Spacer()
                            Text("\(r.per100g.calories.ffRounded) kcal/100g")
                                .font(.ff(.footnote))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        // The whole row is the tap target, not just
                        // its texts: with the plain style the empty
                        // middle of the row (the Spacer) is not
                        // hit-testable, so a tap there did nothing —
                        // build 38's test recording shows result taps
                        // landing mid-row and the Add sheet never
                        // opening.
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Search foods")
            .searchable(text: $query, prompt: "Chicken breast, Greek yogurt…")
            .onSubmit(of: .search) { Task { await runSearch() } }
            .onChange(of: query) { _, newValue in
                // Clearing the query clears the search state with
                // it (audit fix, build 31): no stale "No matches"
                // message and no stale results over the Recent
                // list that comes back.
                searchTask?.cancel()
                if newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                    showNoMatches = false
                    errorText = nil
                    results = []
                    searching = false
                    return
                }
                // Search as the user types so logging a food does
                // not need a second tap on the keyboard Search key.
                searchTask = Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    await runSearch()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $selected) { r in
                AddFoodView(result: r, meal: meal)
            }
            .sheet(isPresented: $creatingCustomFood) {
                CustomFoodEditor(food: nil)
            }
        }
    }

    private func runSearch() async {
        let submitted = query.trimmingCharacters(in: .whitespaces)
        guard !submitted.isEmpty else {
            showNoMatches = false
            errorText = nil
            results = []
            searching = false
            return
        }
        searching = true
        errorText = nil
        showNoMatches = false
        do {
            let found = try await FoodAPI.search(query: submitted)
            // The query may have been cleared while the request
            // was in flight; a late empty result must not put
            // "No matches" back over the returning Recent list.
            guard query.trimmingCharacters(in: .whitespaces) == submitted else { return }
            results = found
            if found.isEmpty { showNoMatches = true }
        } catch {
            guard query.trimmingCharacters(in: .whitespaces) == submitted else { return }
            errorText = "Search failed. Check your connection and try again."
        }
        if query.trimmingCharacters(in: .whitespaces) == submitted {
            searching = false
        }
    }
}

struct AddFoodView: View {
    @Environment(\.ffLogDay) private var logDay
    let result: FoodSearchResult
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var grams: Double
    @State private var meal: MealType = .forTime()
    @State private var unit: AmountUnit = .grams
    @State private var amountText: String
    @State private var confirmDiscard = false
    @State private var saveError: String? = nil
    private let initialGrams: Double
    @FocusState private var amountFocused: Bool
    /// Typeable amount field width; scales with Dynamic Type (A29)
    /// so digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var amountFieldWidth: CGFloat = 80

    /// The units the amount editor can work in. Grams stay the
    /// stored truth underneath; ounces and servings are display
    /// conversions, so the save math never changes.
    private enum AmountUnit: String, CaseIterable {
        case grams, ounces, servings
        var displayName: String {
            switch self {
            case .grams: return "Grams"
            case .ounces: return "Ounces"
            case .servings: return "Servings"
            }
        }
        var symbol: String {
            switch self {
            case .grams: return "g"
            case .ounces: return "oz"
            case .servings: return "servings"
            }
        }
    }

    init(result: FoodSearchResult, meal: MealType? = nil) {
        self.result = result
        if let meal { _meal = State(initialValue: meal) }
        let initial = result.servingGrams ?? 100
        initialGrams = initial
        _grams = State(initialValue: initial)
        // A Recent food now carries the last logged gram weight
        // and true per-100 g nutrients, so it opens in grams on
        // that portion. A food with a known serving size opens at
        // 1 serving, the way people log packaged food; grams stay
        // one tap away.
        if Self.isRecentLog(result) {
            _unit = State(initialValue: .grams)
            _amountText = State(initialValue: "\(Int(initial.rounded()))")
        } else if Self.hasServingSize(result) {
            _unit = State(initialValue: .servings)
            _amountText = State(initialValue: "1")
        } else {
            _amountText = State(initialValue: "\(Int(initial))")
        }
    }

    private var servingGrams: Double { result.servingGrams ?? 100 }

    /// True when the food carries a real serving weight. Without
    /// one, a "serving" would only be a stand in 100 g, so the
    /// Servings unit is not offered.
    private static func hasServingSize(_ result: FoodSearchResult) -> Bool {
        (result.servingGrams ?? 0) > 0
    }

    /// The units this food can be measured in.
    private var availableUnits: [AmountUnit] {
        if Self.hasServingSize(result) { return [.servings, .grams, .ounces] }
        return [.grams, .ounces]
    }

    /// Built from a past log entry. Recent results now carry the
    /// recovered gram weight of that log.
    private static func isRecentLog(_ result: FoodSearchResult) -> Bool {
        result.id.hasPrefix("recent:")
    }

    /// Grams in one unit of the selected measure.
    private var gramsPerUnit: Double {
        switch unit {
        case .grams: return 1
        case .ounces: return 28.349523125
        case .servings: return servingGrams
        }
    }

    private var displayAmount: Double { grams / gramsPerUnit }
    private var amountStep: Double { unit == .grams ? 5 : 0.25 }
    private var amountRange: ClosedRange<Double> {
        switch unit {
        case .grams: return 1...2000
        case .ounces: return 0.1...71
        case .servings: return 0.05...100
        }
    }

    /// The stepper works in the selected unit and writes back
    /// through grams, clamped to the same 1...2000 g the editor
    /// has always allowed.
    private var amountBinding: Binding<Double> {
        Binding(
            get: { displayAmount },
            set: { newValue in
                grams = clampedGrams(newValue * gramsPerUnit)
                amountText = formatted(displayAmount)
            })
    }

    private var stepperLabel: String {
        switch unit {
        case .grams: return "\(Int(grams)) g"
        case .ounces: return "\(formatted(displayAmount)) oz"
        case .servings:
            let n = formatted(displayAmount)
            return n == "1" ? "1 serving" : "\(n) servings"
        }
    }

    private func clampedGrams(_ value: Double) -> Double {
        guard value.isFinite else { return grams }
        return min(max(value, 1), 2000)
    }

    /// Up to two decimals, trailing zeros dropped: "150", "5.25",
    /// "1.5". Grams show as a whole number, as they always have.
    private func formatted(_ value: Double) -> String {
        if unit == .grams { return "\(Int(value.rounded()))" }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// The one-tap common amounts offered under the stepper, in
    /// the selected unit. Ounces get none: the typed field is the
    /// fast path there, and the common ounce amounts would just
    /// duplicate it.
    private var quickAmounts: [(label: String, unitValue: Double)] {
        switch unit {
        case .grams:
            return [50, 100, 150, 200, 250].map { (label: "\($0) g", unitValue: Double($0)) }
        case .servings:
            return [0.5, 1, 1.5, 2, 3].map { value in
                (label: value == 1 ? "1 serving" : "\(trimmedNumber(value)) servings",
                 unitValue: value)
            }
        case .ounces:
            return []
        }
    }

    /// "1.5" / "2" style: up to two decimals, trailing zeros cut.
    private func trimmedNumber(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    private func setQuickAmount(_ unitValue: Double) {
        grams = clampedGrams(unitValue * gramsPerUnit)
        amountText = formatted(displayAmount)
        Haptics.tap()
    }

    /// Gram chips stay available even while the editor is in
    /// servings, so 100 g → 150 g is one tap (two if the Grams
    /// segment is used first) instead of ten 5 g stepper taps.
    private func setQuickGrams(_ gramsValue: Double) {
        unit = .grams
        grams = clampedGrams(gramsValue)
        amountText = "\(Int(grams.rounded()))"
        Haptics.tap()
    }

    private var gramQuickAmounts: [Int] { [50, 100, 150, 200, 250] }

    /// Typing an exact amount works in every unit: the text is
    /// read as the selected unit and converted back to grams.
    /// While the user is typing, their text is left alone — it is
    /// reformatted only when the unit changes, the stepper moves,
    /// or the field loses focus.
    private func applyTypedAmount(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = Double(trimmed), value > 0 else { return }
        grams = clampedGrams(value * gramsPerUnit)
    }

    private var nutrients: NutrientSet {
        FoodAPI.nutrients(per100g: result.per100g, grams: grams)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(result.name) {
                    if let brand = result.brand { Text(brand) }
                    Picker("Unit", selection: $unit) {
                        ForEach(availableUnits, id: \.self) { u in
                            Text(u.displayName).tag(u)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("Amount unit")
                    .onChange(of: unit) { _, _ in
                        amountText = formatted(displayAmount)
                    }
                    HStack {
                        Text("Amount")
                        Spacer()
                        TextField("Amount", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: amountFieldWidth)
                            .focused($amountFocused)
                            .accessibilityLabel("Amount value")
                            .onChange(of: amountText) { _, newValue in
                                applyTypedAmount(newValue)
                            }
                            .onChange(of: amountFocused) { _, focused in
                                if !focused { amountText = formatted(displayAmount) }
                            }
                        Text(unit.symbol)
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    Stepper(value: amountBinding, in: amountRange, step: amountStep) {
                        Text(stepperLabel)
                    }
                    .accessibilityLabel("Amount in \(unit.displayName.lowercased())")
                    if availableUnits.contains(.grams) {
                        // One-tap gram amounts (audit fix, build
                        // 31): 100 g to 150 g used to take about ten
                        // taps of the 5 g stepper. Gram chips stay
                        // on screen in every unit so 150 g is one
                        // tap; the typed field above covers any
                        // other value in one entry.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(gramQuickAmounts, id: \.self) { gramsValue in
                                    Button {
                                        setQuickGrams(Double(gramsValue))
                                    } label: {
                                        Text("\(gramsValue) g")
                                            .font(.ff(.subheadline, weight: .semibold))
                                            .padding(.horizontal, 14)
                                            .frame(minHeight: 44)
                                            .background(Color.ffSurfaceRaised)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Set amount to \(gramsValue) g")
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if unit == .servings && !quickAmounts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickAmounts, id: \.unitValue) { chip in
                                    Button {
                                        setQuickAmount(chip.unitValue)
                                    } label: {
                                        Text(chip.label)
                                            .font(.ff(.subheadline, weight: .semibold))
                                            .padding(.horizontal, 14)
                                            .frame(minHeight: 44)
                                            .background(Color.ffSurfaceRaised)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Set amount to \(chip.label)")
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if let s = servingNote {
                        Text(s).font(.ff(.footnote)).foregroundStyle(Color.ffTextSecondary)
                    }
                }
                Section("Nutrition for this amount") {
                    row("Calories", "\(nutrients.calories.ffRounded) kcal")
                    row("Protein", "\(nutrients.protein.ffOneDecimal) g")
                    row("Carbs", "\(nutrients.carbs.ffOneDecimal) g")
                    row("Fat", "\(nutrients.fat.ffOneDecimal) g")
                    row("Fiber", "\(nutrients.fiber.ffOneDecimal) g")
                    row("Sugar", "\(nutrients.sugar.ffOneDecimal) g")
                    row("Sodium", "\(nutrients.sodium.ffRounded) mg")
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
                        Text(saveError)
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffWarning)
                    }
                }
                Section {
                    FFPrimaryButton(title: "Add to \(meal.displayName)") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Add food")
            .ffKeyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if amountChanged { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            // A changed amount is typed input: leaving asks first.
            .confirmationDialog("Discard this food?", isPresented: $confirmDiscard) {
                Button("Discard food", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("The amount you set will be lost.")
            }
            .interactiveDismissDisabled(amountChanged)
        }
    }

    private var amountChanged: Bool { abs(grams - initialGrams) > 0.01 }

    /// What one serving is, so the Servings unit is never a
    /// mystery: "1 serving = 30 g (2 tbsp)".
    private var servingNote: String? {
        if Self.isRecentLog(result) { return result.servingDescription }
        guard Self.hasServingSize(result) else { return result.servingDescription }
        let g = "1 serving = \(Int(servingGrams.rounded())) g"
        if let d = result.servingDescription, !d.isEmpty { return "\(g) (\(d))" }
        return g
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(Color.ffTextSecondary) }
    }

    private func save() {
        let now = ffLogTimestamp(logDay)
        let e = FoodEntry()
        e.date = now
        e.dayStart = Calendar.current.startOfDay(for: now)
        e.mealRaw = meal.rawValue
        e.name = result.name
        // Store servings as grams/100 so Recent can recover the
        // exact gram amount later (150 g → 1.5). The editor still
        // logs in the food's own serving; only this stored field
        // uses the 100 g basis.
        e.servings = grams / 100.0
        e.setNutrients(nutrients)
        e.source = result.barcode != nil ? "barcode" : "search"
        e.barcode = result.barcode
        context.insert(e)
        do {
            try context.save()
        } catch {
            context.delete(e)
            saveError = "Couldn't save this food. Try Add again."
            return
        }
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        appState.showToast("Added \(result.name)")
        Task {
            await appState.health.saveFood(calories: nutrients.calories, protein: nutrients.protein,
                                           carbs: nutrients.carbs, fat: nutrients.fat, date: now)
        }
        dismiss()
    }
}

// MARK: - Barcode

struct BarcodeScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomFood.name) private var customFoods: [CustomFood]
    @State private var found: FoodSearchResult? = nil
    @State private var message: String? = nil
    @State private var looking = false
    /// The last code no database knew, kept so the label photo
    /// flow can save its food under that barcode.
    @State private var labelCode = ""
    @State private var showLabelPhoto = false
    /// The food saved from a label photo, handed to the amount
    /// editor once the label sheet has closed.
    @State private var pendingResult: FoodSearchResult? = nil
    @State private var showSearchInstead = false

    var body: some View {
        NavigationStack {
            ZStack {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    // The camera pauses while a lookup runs or a sheet is
                    // up, so a code is never read and then dropped.
                    ScannerRepresentable(isActive: !looking && found == nil && !showLabelPhoto) { code in
                        Task { await lookup(code) }
                    }
                    .ignoresSafeArea()
                } else {
                    Text("Barcode scanning is not available on this device.")
                        .padding()
                }
                if looking { ProgressView("Looking up barcode…") }
                if let message {
                    VStack(spacing: 10) {
                        Text(message)
                        if !labelCode.isEmpty {
                            Button("Search instead") { showSearchInstead = true }
                                .font(.ff(.headline))
                            Button("Photo of label") { showLabelPhoto = true }
                                .font(.ff(.headline))
                            Text("Take a photo of the nutrition label and save the food with this barcode.")
                                .font(.ff(.footnote))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    }
                    .padding(12)
                    .background(Color.ffSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding()
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .navigationTitle("Scan barcode")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $found) { r in AddFoodView(result: r) }
            .sheet(isPresented: $showSearchInstead) { FoodSearchView() }
            .sheet(isPresented: $showLabelPhoto, onDismiss: {
                if let pendingResult {
                    found = pendingResult
                    self.pendingResult = nil
                }
            }) {
                LabelPhotoView(barcode: labelCode) { result in
                    pendingResult = result
                }
            }
        }
    }

    private func lookup(_ code: String) async {
        // One lookup at a time, and none while a found food or the
        // label photo sheet is open over the camera.
        guard !looking, found == nil, !showLabelPhoto else { return }
        // A food saved on the device (quick add, label photo)
        // carries its barcode, so the next scan of the same
        // package finds it here without any network lookup.
        if let custom = customFoods.first(where: { FoodAPI.sameBarcode($0.barcode, code) }) {
            found = FoodSearchResult(customFood: custom)
            message = nil
            labelCode = ""
            return
        }
        looking = true
        message = nil
        do {
            found = try await FoodAPI.lookupBarcode(code)
            message = nil
            labelCode = ""
        } catch FoodAPIError.network {
            // Offline or a slow server is not a missing product:
            // say so, and leave the camera ready to scan again.
            message = "Could not reach the food databases. Check your connection and scan again."
            labelCode = ""
        } catch {
            message = "That barcode is not in Open Food Facts or USDA yet. Try search, or create a custom food."
            labelCode = code
        }
        looking = false
    }
}

struct ScannerRepresentable: UIViewControllerRepresentable {
    var isActive: Bool = true
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        // Food packages carry retail codes only. Limiting the
        // symbologies and asking for the accurate level reads
        // small and curved barcodes far more reliably.
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128, .itf14])],
            qualityLevel: .accurate,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if isActive {
            if !vc.isScanning {
                // Resuming: the code still in frame counts as new,
                // so a retry needs no moving the package away.
                context.coordinator.reset()
                try? vc.startScanning()
            }
        } else if vc.isScanning {
            vc.stopScanning()
        }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        private var lastCode: String? = nil
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func reset() { lastCode = nil }

        private func handle(_ items: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item,
                   let value = barcode.payloadStringValue?
                       .trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty, value != lastCode {
                    lastCode = value
                    onCode(value)
                    return
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem]) {
            handle(addedItems)
        }

        /// A barcode is often first seen before its digits can be
        /// read; the payload arrives in an update, not an add.
        func dataScanner(_ dataScanner: DataScannerViewController,
                         didUpdate updatedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            handle(updatedItems)
        }

        /// Tapping a highlighted code reads it on demand.
        func dataScanner(_ dataScanner: DataScannerViewController,
                         didTapOn item: RecognizedItem) {
            lastCode = nil
            handle([item])
        }

        /// Once the code leaves the frame it may be scanned again,
        /// so the same package works after a retry or a closed sheet.
        func dataScanner(_ dataScanner: DataScannerViewController,
                         didRemove removedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            if allItems.isEmpty { lastCode = nil }
        }
    }
}

// MARK: - Label photo (barcode not found)

/// The values one label read produces. Everything printed on a
/// nutrition label is per serving, so that is what the fields of
/// LabelPhotoView hold.
struct LabelValues {
    var name: String? = nil
    var servingDescription: String? = nil
    var servingGrams: Double? = nil
    var perServing: NutrientSet = NutrientSet()
    /// The nutrients the read actually found printed on the
    /// label. A nutrient missing here was not on the label (or
    /// could not be read) and stays 0 in `perServing`;
    /// LabelPhotoView prefills only the found ones and leaves
    /// the rest empty for typing rather than showing a guess.
    var foundFields: Set<LabelField> = []
}

/// One nutrient a label read can find, used to say which of
/// LabelValues' numbers actually came off the label.
enum LabelField: Hashable {
    case calories, protein, carbs, fat, fiber, sugar, sodium
}

/// Reads nutrition facts from a photo of a label.
///
/// The read runs entirely on device: Vision's text recognition
/// (VNRecognizeTextRequest at the accurate level) pulls the
/// printed lines off the photo, and LabelTextParser reads the
/// standard Nutrition Facts fields out of those lines. No
/// network, and the parse is deterministic — the same photo
/// always reads the same way. LabelPhotoView prefills its
/// fields from whatever this returns, and only with the fields
/// the read actually found.
enum LabelReader {
    static func readLabel(from imageData: Data) async -> LabelValues? {
        guard let lines = await recognizeLines(in: imageData) else { return nil }
        return LabelTextParser.parse(lines)
    }

    /// Runs text recognition over the photo and returns the
    /// recognized lines, top candidate only, in reading order.
    /// Nil when the data is not a readable image or recognition
    /// fails outright.
    private static func recognizeLines(in imageData: Data) async -> [String]? {
        guard let image = UIImage(data: imageData),
              let cgImage = image.cgImage else { return nil }
        let orientation = CGImagePropertyOrientation(rawValue: UInt32(image.imageOrientation.rawValue)) ?? .up
        return await Task.detached(priority: .userInitiated) { () -> [String]? in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-US"]
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return nil
            }
            let observations = request.results ?? []
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            return lines.isEmpty ? nil : lines
        }.value
    }
}

/// Reads the standard Nutrition Facts fields out of recognized
/// label lines.
///
/// First match wins for every field, which is what "prefer the
/// per serving column" comes down to: on a two-column label
/// the per serving value is printed first on the line, and a
/// second, per container block lower on the label never
/// overwrites the per serving one. Each value is read starting
/// from its own field name, so a second field recognized onto
/// the same line is never read as this field's value. A field
/// that is not found stays out of `foundFields` entirely —
/// never estimated from other fields.
private enum LabelTextParser {
    static func parse(_ rawLines: [String]) -> LabelValues? {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        var values = LabelValues()
        var found: Set<LabelField> = []

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()

            // Serving size: "Serving size 1 bar (60g)". The
            // description is kept as printed; the gram weight
            // comes from the weight printed with it. ("Servings
            // per container" never matches: it has no "size".)
            if values.servingDescription == nil,
               let captured = firstCapture(pattern: "serving\\s*size[:\\s]+(.+)$", in: line) {
                let description = captured.trimmingCharacters(in: .whitespaces)
                if !description.isEmpty {
                    values.servingDescription = description
                    values.servingGrams = servingWeight(in: description)
                }
                continue
            }

            // Calories: "Calories 230". A two-column label
            // prints "Calories 230 460"; the first number is
            // the per serving one. The old "Calories from fat"
            // line is not the calorie count.
            if !found.contains(.calories), lower.contains("calories"),
               !lower.contains("from fat") {
                if let tail = tail(afterKeyword: "calories", in: line),
                   let number = firstNumber(in: tail) {
                    values.perServing.calories = number
                    found.insert(.calories)
                } else if index + 1 < lines.count,
                          let number = wholeLineNumber(lines[index + 1]) {
                    // The big calorie number sometimes recognizes
                    // as a line of its own under the word.
                    values.perServing.calories = number
                    found.insert(.calories)
                }
            }

            // Total fat: "Total Fat 8g 10%". Saturated and trans
            // fat are their own lines and contain no "total
            // fat", so they are never read as the total. Plain
            // "Fat" at the start of a line is the older form.
            if !found.contains(.fat),
               let grams = unitValue(afterAnyOf: ["total fat", "^fat\\b"], in: line, unit: "g") {
                values.perServing.fat = grams
                found.insert(.fat)
            }

            // Sodium: "Sodium 160mg 7%". A label that prints
            // sodium in grams (some non-US labels) is converted
            // to the milligrams NutrientSet stores.
            if !found.contains(.sodium), lower.contains("sodium") {
                if let mg = unitValue(afterAnyOf: ["sodium"], in: line, unit: "mg") {
                    values.perServing.sodium = mg
                    found.insert(.sodium)
                } else if let grams = unitValue(afterAnyOf: ["sodium"], in: line, unit: "g") {
                    values.perServing.sodium = grams * 1000
                    found.insert(.sodium)
                }
            }

            // Total carbohydrate: "Total Carbohydrate 37g
            // 13%", also printed "Total Carbohydrates" or just
            // "Carbohydrate".
            if !found.contains(.carbs),
               let grams = unitValue(afterAnyOf: ["carbohydrate", "total carbs"], in: line, unit: "g") {
                values.perServing.carbs = grams
                found.insert(.carbs)
            }

            // Dietary fiber: "Dietary Fiber 4g 14%", also
            // spelled "Dietary Fibre" or just "Fiber".
            if !found.contains(.fiber),
               let grams = unitValue(afterAnyOf: ["fiber|fibre"], in: line, unit: "g") {
                values.perServing.fiber = grams
                found.insert(.fiber)
            }

            // Total sugars: "Total Sugars 12g". The "Includes
            // 10g Added Sugars" line under it is not the total:
            // a line whose only sugar mention is the added one
            // is skipped, and where both print on one recognized
            // line the value at "Total Sugars" is read first,
            // which is the total.
            if !found.contains(.sugar),
               lower.contains("total sugar") || !lower.contains("added"),
               let grams = unitValue(afterAnyOf: ["total sugars?", "sugars?"], in: line, unit: "g") {
                values.perServing.sugar = grams
                found.insert(.sugar)
            }

            // Protein: "Protein 3g".
            if !found.contains(.protein),
               let grams = unitValue(afterAnyOf: ["protein"], in: line, unit: "g") {
                values.perServing.protein = grams
                found.insert(.protein)
            }
        }

        // Some labels print the energy only as "230 kcal" (an
        // "Energy" line). Take that before giving up on
        // calories.
        if !found.contains(.calories) {
            for line in lines {
                if let captured = firstCapture(pattern: "(\\d[\\d,]*(?:\\.\\d+)?)\\s*kcal", in: line),
                   let number = number(captured) {
                    values.perServing.calories = number
                    found.insert(.calories)
                    break
                }
            }
        }

        values.foundFields = found
        // Nothing read at all — not even a serving size — is
        // the old nil: the view falls back to typing by hand.
        guard !found.isEmpty || values.servingDescription != nil else { return nil }
        return values
    }

    // MARK: - Line pieces

    /// The gram weight of one serving, from the serving line:
    /// the parenthesized weight when printed ("1 bar (60g)"),
    /// otherwise a gram amount in the description itself
    /// ("100g"). A volume in parentheses ("1 cup (240ml)") is
    /// not a weight and does not count.
    private static func servingWeight(in description: String) -> Double? {
        if let captured = firstCapture(pattern: "\\((\\d[\\d,]*(?:\\.\\d+)?)\\s*(?:g|grams?)\\)", in: description) {
            return number(captured)
        }
        return unitValue(in: description, unit: "g")
    }

    /// The first number printed with the given unit at or after
    /// the first of the keyword patterns. Reading from the
    /// field's own name onward keeps a second field recognized
    /// onto the same line from being read as this field's
    /// value.
    private static func unitValue(afterAnyOf patterns: [String], in line: String, unit: String) -> Double? {
        for pattern in patterns {
            if let tail = tail(afterKeyword: pattern, in: line),
               let value = unitValue(in: tail, unit: unit) {
                return value
            }
        }
        return nil
    }

    /// The part of the line starting at the first match of the
    /// pattern, or nil when the pattern is not on the line.
    private static func tail(afterKeyword pattern: String, in line: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsLine = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: nsLine.length)) else { return nil }
        return nsLine.substring(from: match.range.location)
    }

    /// The first number printed with a gram or milligram unit
    /// in the text ("8g", "160mg") whose unit is the one asked
    /// for. This is the value a nutrient line is read by: the
    /// daily-value percent at the end of the line carries no
    /// unit, so it is never picked up, and on a two-column
    /// label the per serving value is printed first.
    private static func unitValue(in text: String, unit: String) -> Double? {
        guard let regex = try? NSRegularExpression(
            pattern: "(\\d[\\d,]*(?:\\.\\d+)?)\\s*(mg|grams?|g)\\b",
            options: [.caseInsensitive]
        ) else { return nil }
        let nsText = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let tokenUnit = nsText.substring(with: match.range(at: 2)).lowercased()
            let normalized = tokenUnit == "mg" ? "mg" : "g"
            guard normalized == unit else { continue }
            return number(nsText.substring(with: match.range(at: 1)))
        }
        return nil
    }

    /// The first bare number in the text, for the one field
    /// printed without a unit: calories.
    private static func firstNumber(in text: String) -> Double? {
        guard let captured = firstCapture(pattern: "(\\d[\\d,]*(?:\\.\\d+)?)", in: text) else { return nil }
        return number(captured)
    }

    /// The number when a whole line is just a number.
    private static func wholeLineNumber(_ line: String) -> Double? {
        guard let captured = firstCapture(pattern: "^(\\d[\\d,]*(?:\\.\\d+)?)$", in: line) else { return nil }
        return number(captured)
    }

    /// The first capture group of the first match of a pattern,
    /// or nil.
    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges > 1 else { return nil }
        return nsText.substring(with: match.range(at: 1))
    }

    /// A printed number as a Double; thousands separators come
    /// out first ("1,050" reads as 1050).
    private static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ""))
    }
}

struct LabelPhotoView: View {
    let barcode: String
    /// Called with the saved food as an add-food result when the
    /// user saves; the scanner then opens the amount editor so
    /// the food can be logged straight away.
    let onSaved: (FoodSearchResult) -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var photoData: Data? = nil
    @State private var showCamera = false
    @State private var reading = false
    @State private var readNote: String? = nil
    @State private var name = ""
    @State private var serving = ""
    @State private var servingGramsText = ""
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var fiber = ""
    @State private var sugar = ""
    @State private var sodium = ""
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    /// Numeric entry field width; scales with Dynamic Type (A29)
    /// so digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var numFieldWidth: CGFloat = 90

    /// A photo or any typed value must never vanish silently:
    /// leaving with input present asks first (the same pattern as
    /// the custom food editor's discard confirmation).
    private var hasUnsavedInput: Bool {
        photoData != nil
            || ![name, serving, servingGramsText, calories, protein,
                 carbs, fat, fiber, sugar, sodium]
                .allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Label photo") {
                    if let photoData, let image = UIImage(data: photoData) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .accessibilityLabel("Nutrition label photo")
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photoData == nil ? "Choose a photo" : "Choose a different photo",
                              systemImage: "photo")
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            showCamera = true
                        } label: {
                            Label("Take a photo", systemImage: "camera")
                        }
                    }
                    if reading {
                        ProgressView("Reading the label…")
                    } else if let readNote {
                        Text(readNote)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
                Section("Food") {
                    TextField("Name", text: $name)
                    TextField("Serving, as printed (e.g. 1 bar (60 g))", text: $serving)
                    numField("Serving weight in g, if printed", $servingGramsText)
                }
                Section("Per serving, as printed") {
                    numField("Calories (kcal)", $calories)
                    numField("Protein (g)", $protein)
                    numField("Carbs (g)", $carbs)
                    numField("Fat (g)", $fat)
                    numField("Fiber (g)", $fiber)
                    numField("Sugar (g)", $sugar)
                    numField("Sodium (mg)", $sodium)
                }
                if let saveError {
                    Section {
                        Text(saveError).foregroundStyle(Color.ffWarning)
                    }
                }
                Section {
                    FFPrimaryButton(title: "Save food") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    Text("The food is saved with this barcode, so the next scan of the package finds it here.")
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                }
            }
            .navigationTitle("Food from label")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this food?", isPresented: $confirmDiscard) {
                Button("Discard food", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("The label details you entered will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        photoData = data
                        await applyRead()
                    }
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraImagePicker { data in
                    photoData = data
                    Task { await applyRead() }
                }
            }
        }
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

    /// Runs the label read over the chosen photo and prefills
    /// the fields with whatever it finds. Only the fields the
    /// read actually found are filled; the rest stay empty for
    /// typing. When the read finds nothing at all, a note says
    /// so plainly.
    private func applyRead() async {
        guard let photoData else { return }
        reading = true
        if let values = await LabelReader.readLabel(from: photoData) {
            if let readName = values.name, !readName.isEmpty { name = readName }
            if let readServing = values.servingDescription, !readServing.isEmpty { serving = readServing }
            if let grams = values.servingGrams, grams > 0 { servingGramsText = "\(Int(grams))" }
            if values.foundFields.contains(.calories) { calories = "\(Int(values.perServing.calories))" }
            if values.foundFields.contains(.protein) { protein = "\(values.perServing.protein)" }
            if values.foundFields.contains(.carbs) { carbs = "\(values.perServing.carbs)" }
            if values.foundFields.contains(.fat) { fat = "\(values.perServing.fat)" }
            if values.foundFields.contains(.fiber) { fiber = "\(values.perServing.fiber)" }
            if values.foundFields.contains(.sugar) { sugar = "\(values.perServing.sugar)" }
            if values.foundFields.contains(.sodium) { sodium = "\(Int(values.perServing.sodium))" }
            readNote = "Check the numbers against the label before saving."
        } else {
            readNote = "The numbers could not be read from this photo. Type them from the label."
        }
        reading = false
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
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            saveError = "Give the food a name first."
            return
        }
        guard let cal = parseField(calories), let pro = parseField(protein),
              let carb = parseField(carbs), let fatV = parseField(fat),
              let fib = parseField(fiber), let sug = parseField(sugar),
              let sod = parseField(sodium), let grams = parseField(servingGramsText) else {
            saveError = "Check the numbers. Every field must be a number, or left empty for 0."
            return
        }
        saveError = nil
        let perServing = NutrientSet(calories: cal, protein: pro, carbs: carb,
                                     fat: fatV, fiber: fib, sugar: sug, sodium: sod)
        // Custom foods store nutrients per 100 g. With a printed
        // serving weight the conversion is exact; without one, the
        // label serving itself becomes the stored serving, so one
        // serving in the amount editor always matches the label.
        let food = CustomFood()
        food.name = name.trimmingCharacters(in: .whitespaces)
        food.barcode = barcode
        let servingText = serving.trimmingCharacters(in: .whitespaces)
        food.servingDescription = servingText.isEmpty ? "1 serving" : servingText
        if grams > 0 {
            food.servingGrams = grams
            food.setPer100g(perServing * (100 / grams))
        } else {
            food.servingGrams = 100
            food.setPer100g(perServing)
        }
        context.insert(food)
        try? context.save()
        Haptics.success()
        onSaved(FoodSearchResult(customFood: food))
        dismiss()
    }
}

/// Camera capture for the label photo, for devices with a
/// camera. The library path (PhotosPicker) stays available
/// either way.
struct CameraImagePicker: UIViewControllerRepresentable {
    let onImage: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (Data) -> Void
        let dismissPicker: () -> Void
        init(onImage: @escaping (Data) -> Void, dismiss: @escaping () -> Void) {
            self.onImage = onImage
            self.dismissPicker = dismiss
        }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 0.8) {
                onImage(data)
            }
            dismissPicker()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismissPicker()
        }
    }
}

// MARK: - Photo log (estimate by description — always editable)

struct PhotoLogView: View {
    @Environment(\.ffLogDay) private var logDay
    @State private var photoItem: PhotosPickerItem? = nil
    /// A photo taken in the app, so the user never has to leave
    /// for the Camera app first.
    @State private var cameraPhoto: Data? = nil
    @State private var showCamera = false
    @State private var description = ""
    @FocusState private var descriptionFocused: Bool
    @State private var items: [ParsedFoodItem] = []
    @State private var photoItems: [PhotoMealEstimateItem] = []
    @State private var estimatingPhoto = false
    @State private var photoEstimateNote: String? = nil
    @State private var meal: MealType = .forTime()
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    /// Numeric entry field widths; they scale with Dynamic Type
    /// (A29) so digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var kcalFieldWidth: CGFloat = 80
    @ScaledMetric(relativeTo: .body) private var macroFieldWidth: CGFloat = 48

    /// A description, parsed items, edited numbers, or an attached
    /// photo must never vanish silently: leaving with input present
    /// asks first (the same pattern as the live workout logger's
    /// discard confirmation).
    private var hasUnsavedInput: Bool {
        !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !items.isEmpty || !photoItems.isEmpty || photoItem != nil || cameraPhoto != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Photo (optional)") {
                    if let cameraPhoto, let image = UIImage(data: cameraPhoto) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 220)
                            .accessibilityLabel("Meal photo")
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            showCamera = true
                        } label: {
                            Label(cameraPhoto == nil ? "Take a photo" : "Take a different photo",
                                  systemImage: "camera")
                        }
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photoItem == nil ? "Choose a photo" : "Photo attached",
                              systemImage: "photo")
                    }
                    Text(MealPhotoCopy.onDeviceEstimate)
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                    if estimatingPhoto {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Estimating meal")
                                .font(.ff(.subheadline))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    } else if let photoEstimateNote {
                        Text(photoEstimateNote)
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
                if !photoItems.isEmpty {
                    Section("Photo estimate — adjust grams") {
                        ForEach(photoItems.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(photoItems[i].name)
                                        .font(.ff(.headline))
                                    Spacer()
                                    Text("\(photoItems[i].nutrients.calories.ffRounded) kcal")
                                        .font(.ff(.subheadline, weight: .semibold))
                                    Button("Remove") {
                                        let doomedID = photoItems[i].id
                                        photoItems.removeAll { $0.id == doomedID }
                                    }
                                    .font(.ff(.footnote, weight: .semibold))
                                }
                                Stepper(value: $photoItems[i].grams, in: 5...1500, step: 10) {
                                    Text("\(Int(photoItems[i].grams.rounded())) g")
                                        .font(.ff(.subheadline))
                                }
                                .accessibilityLabel("Amount in grams")
                                Text("P \(photoItems[i].nutrients.protein.ffRounded) g · C \(photoItems[i].nutrients.carbs.ffRounded) g · F \(photoItems[i].nutrients.fat.ffRounded) g")
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        if let saveError {
                            Text(saveError).foregroundStyle(Color.ffWarning)
                        }
                        Button("Save meal") { savePhotoEstimate() }
                            .font(.ff(.headline))
                    }
                }
                Section("Describe the meal") {
                    TextField("grilled chicken sandwich and fries", text: $description, axis: .vertical)
                        .lineLimit(2...4)
                        .focused($descriptionFocused)
                        .accessibilityLabel("Meal description")
                    Picker("Meal", selection: $meal) {
                        ForEach(MealType.allCases, id: \.self) { m in Text(m.displayName).tag(m) }
                    }
                    // Estimating ends typing: drop the keyboard so
                    // the estimate section below is on screen, not
                    // rendered underneath it (build 38's test
                    // recording shows the parsed items ghosting
                    // through the keyboard with no way to scroll
                    // them into view).
                    Button("Estimate") {
                        descriptionFocused = false
                        items = FoodParser.parse(description)
                    }
                    .font(.ff(.headline))
                }
                if !items.isEmpty {
                    Section("Estimate — check and edit") {
                        ForEach(items.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(items[i].name.capitalized)
                                    Spacer()
                                    if items[i].confidence == 0 {
                                        Text("unknown").foregroundStyle(Color.ffTextSecondary)
                                    }
                                    TextField("kcal", value: $items[i].nutrients.calories, format: .number)
                                        .keyboardType(.decimalPad)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: kcalFieldWidth)
                                    Text("kcal").foregroundStyle(Color.ffTextSecondary)
                                    Button("Remove") {
                                        let doomed = items[i]
                                        items.removeAll { $0 == doomed }
                                    }
                                        .font(.ff(.footnote, weight: .semibold))
                                }
                                HStack(spacing: 12) {
                                    macroField("P", $items[i].nutrients.protein)
                                    macroField("C", $items[i].nutrients.carbs)
                                    macroField("F", $items[i].nutrients.fat)
                                }
                            }
                        }
                        if let saveError {
                            Text(saveError).foregroundStyle(Color.ffWarning)
                        }
                        Button("Save estimate") { save() }
                            .font(.ff(.headline))
                    }
                }
            }
            .navigationTitle("Log by photo")
            .ffKeyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this meal?", isPresented: $confirmDiscard) {
                Button("Discard meal", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("Your description and edits will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
            .onChange(of: photoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        cameraPhoto = data
                        await runPhotoEstimate(data)
                    }
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraImagePicker { data in
                    cameraPhoto = data
                    Task { await runPhotoEstimate(data) }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func macroField(_ label: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Color.ffTextSecondary)
            TextField(label, value: value, format: .number)
                .keyboardType(.decimalPad)
                .frame(width: macroFieldWidth)
            Text("g").foregroundStyle(Color.ffTextSecondary)
        }
        .font(.ff(.footnote))
    }

    @MainActor
    private func runPhotoEstimate(_ data: Data) async {
        estimatingPhoto = true
        photoEstimateNote = nil
        let estimated = await MealPhotoAnalysisRouter.analyze(
            imageData: data,
            isProOrTrial: EntitlementManager.shared.isPro
        )
        photoItems = estimated
        estimatingPhoto = false
        if estimated.isEmpty {
            photoEstimateNote = "No foods recognized from this photo. Describe the meal below to estimate."
        }
    }

    private func savePhotoEstimate() {
        let valid = photoItems.filter { $0.grams > 0 && $0.nutrients.calories > 0 }
        guard !valid.isEmpty else {
            saveError = "Keep at least one food above 0 g before saving."
            return
        }
        saveError = nil
        let now = ffLogTimestamp(logDay)
        for item in valid {
            context.insert(item.makeFoodEntry(meal: meal, date: now))
        }
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        dismiss()
    }

    private func save() {
        guard items.contains(where: { $0.nutrients.calories > 0 }) else {
            saveError = "Add calories for at least one food, or remove the unknown lines."
            return
        }
        saveError = nil
        let now = ffLogTimestamp(logDay)
        for item in items where item.nutrients.calories > 0 {
            let e = FoodEntry()
            e.date = now
            e.dayStart = Calendar.current.startOfDay(for: now)
            e.mealRaw = meal.rawValue
            e.name = item.name.capitalized
            e.servings = item.quantity
            e.setNutrients(item.nutrients)
            e.source = "photo"
            context.insert(e)
        }
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        dismiss()
    }
}

// MARK: - Custom foods

struct CustomFoodsView: View {
    @Query(sort: \CustomFood.name) private var foods: [CustomFood]
    @Environment(\.modelContext) private var context
    @State private var editing: CustomFood? = nil
    @State private var creating = false

    var body: some View {
        List {
            ForEach(foods, id: \.id) { f in
                Button { editing = f } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).foregroundStyle(Color.ffTextPrimary)
                            Text(f.servingDescription).font(.ff(.footnote))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        Spacer()
                        Text("\(f.cal100.ffRounded) kcal/100g")
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { idx in
                idx.map { foods[$0] }.forEach { context.delete($0) }
                try? context.save()
            }
            Button("New custom food") { creating = true }
                .font(.ff(.headline))
        }
        .navigationTitle("Custom foods")
        .sheet(item: $editing) { f in CustomFoodEditor(food: f) }
        .sheet(isPresented: $creating) { CustomFoodEditor(food: nil) }
    }
}

struct CustomFoodEditor: View {
    let food: CustomFood?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var serving = "1 serving"
    @State private var calories = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var fiber = ""
    @State private var sugar = ""
    @State private var sodium = ""
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false
    @State private var initialSnapshot: String? = nil
    /// Numeric entry field width; scales with Dynamic Type (A29)
    /// so digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var numFieldWidth: CGFloat = 90

    /// Entered values must never vanish silently: leaving with any
    /// field changed from its starting value asks first (the same
    /// pattern as the live workout logger's discard confirmation).
    private var fieldSnapshot: String {
        [name, serving, calories, protein, carbs, fat, fiber, sugar, sodium]
            .joined(separator: "\u{1}")
    }
    private var hasUnsavedInput: Bool {
        guard let initialSnapshot else { return false }
        return fieldSnapshot != initialSnapshot
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Mom's protein pancakes", text: $name)
                }
                Section("Serving") {
                    TextField("1 pancake (80 g)", text: $serving)
                }
                Section("Per 100 g") {
                    numField("Calories (kcal)", $calories)
                    numField("Protein (g)", $protein)
                    numField("Carbs (g)", $carbs)
                    numField("Fat (g)", $fat)
                    numField("Fiber (g)", $fiber)
                    numField("Sugar (g)", $sugar)
                    numField("Sodium (mg)", $sodium)
                }
                if let saveError {
                    Section {
                        Text(saveError).foregroundStyle(Color.ffWarning)
                    }
                }
                Section {
                    FFPrimaryButton(title: "Save custom food") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(food == nil ? "New food" : "Edit food")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard these changes?", isPresented: $confirmDiscard) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("The food details you entered will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
            .onAppear {
                if let f = food {
                    name = f.name; serving = f.servingDescription
                    calories = String(f.cal100); protein = String(f.protein100)
                    carbs = String(f.carbs100); fat = String(f.fat100)
                    fiber = String(f.fiber100); sugar = String(f.sugar100)
                    sodium = String(f.sodium100)
                }
                initialSnapshot = fieldSnapshot
            }
        }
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

    /// Parses one numeric field. Empty means 0; anything else must be
    /// a real non-negative number — a typo must never silently become
    /// a 0-calorie food.
    private func parseField(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return 0 }
        guard let value = Double(trimmed), value >= 0 else { return nil }
        return value
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            saveError = "Give the food a name first."
            return
        }
        guard let cal = parseField(calories), let pro = parseField(protein),
              let carb = parseField(carbs), let fatV = parseField(fat),
              let fib = parseField(fiber), let sug = parseField(sugar),
              let sod = parseField(sodium) else {
            saveError = "Check the numbers. Every field must be a number, or left empty for 0."
            return
        }
        saveError = nil
        let target = food ?? CustomFood()
        if food == nil { context.insert(target) }
        target.name = name
        target.servingDescription = serving
        target.setPer100g(NutrientSet(
            calories: cal, protein: pro,
            carbs: carb, fat: fatV,
            fiber: fib, sugar: sug,
            sodium: sod))
        try? context.save()
        Haptics.success()
        dismiss()
    }
}

// MARK: - Recipes

struct RecipesView: View {
    @Query(sort: \Recipe.name) private var recipes: [Recipe]
    @Environment(\.modelContext) private var context
    @State private var creating = false

    var body: some View {
        List {
            ForEach(recipes, id: \.id) { r in
                NavigationLink {
                    RecipeDetailView(recipe: r)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.name)
                            Text("\(Int(r.servings)) servings")
                                .font(.ff(.footnote))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        Spacer()
                        Text("\(r.perServing.calories.ffRounded) kcal/serving")
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
            }
            .onDelete { idx in
                idx.map { recipes[$0] }.forEach { context.delete($0) }
                try? context.save()
            }
            Button("New recipe") { creating = true }
                .font(.ff(.headline))
        }
        .navigationTitle("Recipes")
        .sheet(isPresented: $creating) { RecipeEditor() }
    }
}

struct RecipeEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var servings: Double = 4
    @State private var ingredients: [RecipeIngredient] = []
    @State private var ingredientName = ""
    @State private var ingredientCalories = ""
    @State private var ingredientProtein = ""
    @State private var saveError: String? = nil
    @State private var confirmDiscard = false

    /// Entered values must never vanish silently: leaving with a
    /// name, an ingredient, or a half-typed ingredient present asks
    /// first (the same pattern as the live workout logger's discard
    /// confirmation).
    private var hasUnsavedInput: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            || !ingredients.isEmpty
            || !ingredientName.trimmingCharacters(in: .whitespaces).isEmpty
            || !ingredientCalories.trimmingCharacters(in: .whitespaces).isEmpty
            || !ingredientProtein.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Recipe") {
                    TextField("Name", text: $name)
                    Stepper(value: $servings, in: 1...50, step: 1) {
                        Text("\(Int(servings)) servings")
                    }
                }
                Section("Add ingredient (totals for the whole recipe amount)") {
                    TextField("Ingredient name", text: $ingredientName)
                    TextField("Calories", text: $ingredientCalories).keyboardType(.decimalPad)
                    TextField("Protein (g)", text: $ingredientProtein).keyboardType(.decimalPad)
                    Button("Add ingredient") {
                        guard !ingredientName.trimmingCharacters(in: .whitespaces).isEmpty else {
                            saveError = "Give the ingredient a name first."
                            return
                        }
                        let calText = ingredientCalories.trimmingCharacters(in: .whitespaces)
                        let proText = ingredientProtein.trimmingCharacters(in: .whitespaces)
                        guard (calText.isEmpty || (Double(calText) ?? -1) >= 0),
                              (proText.isEmpty || (Double(proText) ?? -1) >= 0) else {
                            saveError = "Ingredient calories and protein must be numbers, or left empty for 0."
                            return
                        }
                        saveError = nil
                        ingredients.append(RecipeIngredient(
                            name: ingredientName,
                            nutrients: NutrientSet(calories: Double(calText) ?? 0,
                                                   protein: Double(proText) ?? 0)))
                        ingredientName = ""; ingredientCalories = ""; ingredientProtein = ""
                    }
                }
                if !ingredients.isEmpty {
                    Section("Ingredients") {
                        ForEach(ingredients.indices, id: \.self) { i in
                            HStack {
                                Text(ingredients[i].name)
                                Spacer()
                                Text("\(ingredients[i].nutrients.calories.ffRounded) kcal")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        let per = NutritionMath.recipePerServing(ingredients: ingredients.map(\.nutrients),
                                                                 servings: servings)
                        Text("Per serving: \(per.calories.ffRounded) kcal · P \(per.protein.ffRounded)")
                            .font(.ff(.subheadline, weight: .semibold))
                    }
                }
                if let saveError {
                    Section {
                        Text(saveError).foregroundStyle(Color.ffWarning)
                    }
                }
                Section {
                    FFPrimaryButton(title: "Save recipe") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("New recipe")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedInput { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this recipe?", isPresented: $confirmDiscard) {
                Button("Discard recipe", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("The recipe you entered will be lost.")
            }
            .interactiveDismissDisabled(hasUnsavedInput)
        }
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            saveError = "Give the recipe a name first."
            return
        }
        guard !ingredients.isEmpty else {
            saveError = "Add at least one ingredient before saving."
            return
        }
        saveError = nil
        let r = Recipe()
        r.name = name
        r.servings = servings
        r.ingredients = ingredients
        context.insert(r)
        try? context.save()
        Haptics.success()
        dismiss()
    }
}

struct RecipeDetailView: View {
    @Environment(\.ffLogDay) private var logDay
    let recipe: Recipe
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var servingsToLog: Double = 1
    @State private var meal: MealType = .forTime()

    var body: some View {
        Form {
            Section("Per serving") {
                row("Calories", "\(recipe.perServing.calories.ffRounded) kcal")
                row("Protein", "\(recipe.perServing.protein.ffOneDecimal) g")
                row("Carbs", "\(recipe.perServing.carbs.ffOneDecimal) g")
                row("Fat", "\(recipe.perServing.fat.ffOneDecimal) g")
            }
            Section("Ingredients") {
                ForEach(recipe.ingredients.indices, id: \.self) { i in
                    Text(recipe.ingredients[i].name)
                }
            }
            Section("Log it") {
                Stepper(value: $servingsToLog, in: 0.25...10, step: 0.25) {
                    Text("\(servingsToLog, specifier: "%.2g") servings")
                }
                Picker("Meal", selection: $meal) {
                    ForEach(MealType.allCases, id: \.self) { m in Text(m.displayName).tag(m) }
                }
                Button("Add to today") { log() }
                    .font(.ff(.headline))
            }
        }
        .navigationTitle(recipe.name)
    }

    private func row(_ l: String, _ v: String) -> some View {
        HStack { Text(l); Spacer(); Text(v).foregroundStyle(Color.ffTextSecondary) }
    }

    private func log() {
        let now = ffLogTimestamp(logDay)
        let e = FoodEntry()
        e.date = now
        e.dayStart = Calendar.current.startOfDay(for: now)
        e.mealRaw = meal.rawValue
        e.name = recipe.name
        e.servings = servingsToLog
        e.setNutrients(recipe.perServing * servingsToLog)
        e.source = "recipe"
        context.insert(e)
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
        dismiss()
    }
}

// MARK: - Saved meals

struct SavedMealsView: View {
    @Environment(\.ffLogDay) private var logDay
    let day: Date
    @Query(sort: \SavedMeal.createdAt, order: .reverse) private var meals: [SavedMeal]
    @Query(sort: \FoodEntry.date) private var allFood: [FoodEntry]
    @Environment(\.modelContext) private var context
    @State private var newName = ""
    @State private var saveNote = ""

    var body: some View {
        List {
            Section("Save a meal from this day") {
                TextField("Meal name (e.g. Usual breakfast)", text: $newName)
                ForEach(MealType.allCases, id: \.self) { meal in
                    Button("Save \(meal.displayName)") { saveMeal(meal: meal) }
                }
                if !saveNote.isEmpty {
                    Text(saveNote)
                        .font(.ff(.subheadline))
                        .foregroundStyle(Color.ffWarning)
                }
            }
            Section("Saved meals") {
                if meals.isEmpty {
                    Text("No saved meals yet.").foregroundStyle(Color.ffTextSecondary)
                }
                ForEach(meals, id: \.id) { m in
                    Button {
                        logMeal(m)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name).foregroundStyle(Color.ffTextPrimary)
                                Text("\(m.items.count) items")
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                            Spacer()
                            Text("\(m.totalNutrients.calories.ffRounded) kcal")
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { idx in
                    idx.map { meals[$0] }.forEach { context.delete($0) }
                    try? context.save()
                }
            }
        }
        .navigationTitle("Saved meals")
    }

    private func saveMeal(meal: MealType) {
        let entries = allFood.filter {
            Calendar.current.isDate($0.dayStart, inSameDayAs: day) && $0.meal == meal && !$0.isWaterOnly
        }
        guard !entries.isEmpty else {
            saveNote = "Nothing is logged for \(meal.displayName.lowercased()) on this day yet, so there is nothing to save."
            return
        }
        saveNote = ""
        let m = SavedMeal()
        m.name = newName.isEmpty ? "\(meal.displayName) — \(day.formatted(date: .abbreviated, time: .omitted))" : newName
        // Entry nutrients are already totals, so store servings = 1 to
        // keep SavedMeal.totalNutrients and re-logging math exact.
        m.items = entries.map { SavedMealItem(name: $0.name, servings: 1, nutrients: $0.nutrients) }
        m.mealRaw = meal.rawValue
        context.insert(m)
        try? context.save()
        newName = ""
        Haptics.success()
    }

    private func logMeal(_ m: SavedMeal) {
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
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
    }
}
