import SwiftUI
import SwiftData

/// The Log tab: every fast way to record food, workouts, water, weight.
struct LogView: View {
    /// Icon column in the log rows; scales with Dynamic Type (A29)
    /// so the row symbols grow with the text beside them.
    @ScaledMetric(relativeTo: .body) private var iconColumnWidth: CGFloat = 28
    @State private var showSearch = false
    @State private var showScanner = false
    @State private var showWeight = false

    var body: some View {
        NavigationStack {
            List {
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
        case search, scanner, weight, water
        var id: Int { hashValue }
    }

    var body: some View {
        NavigationStack {
            List {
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
