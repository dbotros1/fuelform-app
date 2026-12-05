import SwiftUI
import SwiftData
import VisionKit
import PhotosUI

struct NutritionView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \FoodEntry.date) private var allFood: [FoodEntry]
    @State private var day: Date = Calendar.current.startOfDay(for: Date())
    @State private var showSearch = false
    @State private var showPhotoLog = false

    private var entries: [FoodEntry] {
        allFood.filter { Calendar.current.isDate($0.dayStart, inSameDayAs: day) }
    }
    private var totals: NutrientSet {
        entries.reduce(NutrientSet()) { $0 + $1.nutrients }
    }

    var body: some View {
        NavigationStack {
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
                ForEach(MealType.allCases, id: \.self) { meal in
                    Section(meal.displayName) {
                        let mealEntries = entries.filter { $0.meal == meal && $0.waterML == 0 }
                        if mealEntries.isEmpty {
                            Text("Nothing logged").foregroundStyle(Color.ffTextSecondary)
                        }
                        ForEach(mealEntries, id: \.id) { e in
                            HStack {
                                Text(e.name)
                                Spacer()
                                Text("\(e.calories.ffRounded) kcal")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        .onDelete { idx in
                            idx.map { mealEntries[$0] }.forEach { context.delete($0) }
                            try? context.save()
                        }
                    }
                }
                Section("Library") {
                    NavigationLink { CustomFoodsView() } label: {
                        Label("Custom foods", systemImage: "plus.square.fill")
                    }
                    NavigationLink { RecipesView() } label: {
                        Label("Recipes", systemImage: "book.pages.fill")
                    }
                    NavigationLink { SavedMealsView(day: day) } label: {
                        Label("Saved meals", systemImage: "bookmark.fill")
                    }
                    Button {
                        copyYesterday()
                    } label: {
                        Label("Copy yesterday's meals", systemImage: "doc.on.doc.fill")
                    }
                    Button {
                        showPhotoLog = true
                    } label: {
                        Label("Log by photo", systemImage: "camera.fill")
                    }
                }
            }
            .navigationTitle("Nutrition")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search foods")
                }
            }
            .sheet(isPresented: $showSearch) { FoodSearchView() }
            .sheet(isPresented: $showPhotoLog) { PhotoLogView() }
        }
    }

    private func shiftDay(_ n: Int) {
        day = Calendar.current.date(byAdding: .day, value: n, to: day) ?? day
    }

    private func copyYesterday() {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: day) else { return }
        let source = allFood.filter { Calendar.current.isDate($0.dayStart, inSameDayAs: yesterday) }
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

// MARK: - Search + add

struct FoodSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [FoodSearchResult] = []
    @State private var searching = false
    @State private var errorText: String? = nil
    @State private var selected: FoodSearchResult? = nil

    var body: some View {
        NavigationStack {
            List {
                if searching { ProgressView("Searching USDA and Open Food Facts…") }
                if let errorText {
                    Text(errorText).foregroundStyle(Color.ffWarning)
                }
                ForEach(results) { r in
                    Button { selected = r } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.name).foregroundStyle(Color.ffTextPrimary)
                                Text(r.brand ?? r.servingDescription ?? "")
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $selected) { r in
                AddFoodView(result: r)
            }
        }
    }

    private func runSearch() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searching = true
        errorText = nil
        do {
            results = try await FoodAPI.search(query: query)
            if results.isEmpty { errorText = "No matches. Try a simpler name, or create a custom food." }
        } catch {
            errorText = "Search failed. Check your connection and try again."
        }
        searching = false
    }
}

struct AddFoodView: View {
    let result: FoodSearchResult
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var grams: Double
    @State private var meal: MealType = .lunch

    init(result: FoodSearchResult) {
        self.result = result
        _grams = State(initialValue: result.servingGrams ?? 100)
    }

    private var nutrients: NutrientSet {
        FoodAPI.nutrients(per100g: result.per100g, grams: grams)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(result.name) {
                    if let brand = result.brand { Text(brand) }
                    Stepper(value: $grams, in: 1...2000, step: 5) {
                        Text("\(Int(grams)) g")
                    }
                    .accessibilityLabel("Amount in grams")
                    if let s = result.servingDescription {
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
                Section {
                    FFPrimaryButton(title: "Add to \(meal.displayName)") { save() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Add food")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(Color.ffTextSecondary) }
    }

    private func save() {
        let now = Date()
        let e = FoodEntry()
        e.date = now
        e.dayStart = Calendar.current.startOfDay(for: now)
        e.mealRaw = meal.rawValue
        e.name = result.name
        e.servings = grams / (result.servingGrams ?? 100)
        e.setNutrients(nutrients)
        e.source = result.barcode != nil ? "barcode" : "search"
        e.barcode = result.barcode
        context.insert(e)
        try? context.save()
        if Analytics.claimFirstLog(.food) { Analytics.track(.firstLog(kind: .food)) }
        Haptics.success()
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
    @State private var found: FoodSearchResult? = nil
    @State private var message: String? = nil
    @State private var looking = false

    var body: some View {
        NavigationStack {
            ZStack {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    ScannerRepresentable { code in
                        Task { await lookup(code) }
                    }
                    .ignoresSafeArea()
                } else {
                    Text("Barcode scanning is not available on this device.")
                        .padding()
                }
                if looking { ProgressView("Looking up barcode…") }
                if let message {
                    Text(message)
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
        }
    }

    private func lookup(_ code: String) async {
        guard !looking else { return }
        looking = true
        do {
            found = try await FoodAPI.lookupBarcode(code)
            message = nil
        } catch {
            message = "That barcode is not in Open Food Facts or USDA yet. Try search, or create a custom food."
        }
        looking = false
    }
}

struct ScannerRepresentable: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode()],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        try? vc.startScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var lastCode: String? = nil
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }
        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item,
                   let value = barcode.payloadStringValue, value != lastCode {
                    lastCode = value
                    onCode(value)
                }
            }
        }
    }
}

// MARK: - Photo log (estimate by description — always editable)

struct PhotoLogView: View {
    @State private var photoItem: PhotosPickerItem? = nil
    @State private var description = ""
    @FocusState private var descriptionFocused: Bool
    @State private var items: [ParsedFoodItem] = []
    @State private var meal: MealType = .lunch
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
            || !items.isEmpty || photoItem != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Photo (optional)") {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photoItem == nil ? "Choose a photo" : "Photo attached",
                              systemImage: "photo")
                    }
                    Text("FuelForm does not guess from the photo. Describe the meal below; the estimate comes from your words and you can edit every number before saving.")
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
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
                                    } else {
                                        TextField("kcal", value: $items[i].nutrients.calories, format: .number)
                                            .keyboardType(.decimalPad)
                                            .multilineTextAlignment(.trailing)
                                            .frame(width: kcalFieldWidth)
                                        Text("kcal").foregroundStyle(Color.ffTextSecondary)
                                    }
                                }
                                if items[i].confidence > 0 {
                                    HStack(spacing: 12) {
                                        macroField("P", $items[i].nutrients.protein)
                                        macroField("C", $items[i].nutrients.carbs)
                                        macroField("F", $items[i].nutrients.fat)
                                    }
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

    private func save() {
        guard items.contains(where: { $0.confidence > 0 }) else {
            saveError = "Nothing here has nutrition yet. Describe a food FuelForm knows, or use search instead."
            return
        }
        saveError = nil
        let now = Date()
        for item in items where item.confidence > 0 {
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
    let recipe: Recipe
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var servingsToLog: Double = 1
    @State private var meal: MealType = .dinner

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
        let now = Date()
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
            Calendar.current.isDate($0.dayStart, inSameDayAs: day) && $0.meal == meal && $0.waterML == 0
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
        let now = Date()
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
