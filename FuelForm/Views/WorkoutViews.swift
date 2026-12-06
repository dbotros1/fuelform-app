import SwiftUI
import SwiftData
import Charts
import Combine

struct WorkoutsView: View {
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutTemplate.createdAt) private var templates: [WorkoutTemplate]
    @State private var liveDraft: LiveDraft? = nil
    @ObservedObject private var entitlements = EntitlementManager.shared

    /// Free users browse the last 14 days of workouts; anything
    /// older stays stored and comes back with Pro.
    private var visibleSessions: [WorkoutSession] {
        guard !entitlements.isUnlocked(.unlimitedHistory) else { return sessions }
        let now = Date()
        return sessions.filter { ProGate.isWithinFreeHistory($0.startDate, now: now) }
    }

    private var hasOlderSessions: Bool { visibleSessions.count < sessions.count }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        liveDraft = LiveDraft(title: "Workout", exercises: [])
                    } label: {
                        Label("Start empty workout", systemImage: "play.fill")
                            .font(.ff(.headline))
                    }
                    if let last = sessions.first {
                        Button {
                            liveDraft = LiveDraft.repeatLast(from: last)
                        } label: {
                            Label("Repeat last workout", systemImage: "arrow.clockwise")
                        }
                    }
                }
                Section("Templates") {
                    ForEach(templates, id: \.id) { t in
                        Button {
                            liveDraft = LiveDraft.fromTemplate(t)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.name).font(.ff(.headline))
                                        .foregroundStyle(Color.ffTextPrimary)
                                    Text("\(t.exercises.count) exercises")
                                        .font(.ff(.footnote))
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(Color.ffTextSecondary)
                                    .accessibilityHidden(true)
                            }
                            // The whole row is the tap target, not
                            // just its texts: with the plain style
                            // the empty middle of the row (the
                            // Spacer) is not hit-testable, so a tap
                            // there did nothing — build 38's test
                            // recording shows a template tap landing
                            // mid-row and the logger never opening.
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section("Insights") {
                    ProNavRow(title: "Volume, PRs and suggestions",
                              systemImage: "chart.bar.fill",
                              feature: .insights) { WorkoutInsightsView() }
                }
                Section("History") {
                    if sessions.isEmpty {
                        Text("No workouts yet. Start one above.")
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    ForEach(visibleSessions, id: \.id) { s in
                        NavigationLink {
                            SessionDetailView(session: s)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.ff(.callout, weight: .semibold))
                                Text("\(s.startDate.formatted(date: .abbreviated, time: .shortened)) · \(s.sortedSets.count) sets · \(s.source.capitalized)")
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                    }
                    if hasOlderSessions {
                        Button {
                            Analytics.track(.paywallViewed(source: "history"))
                            entitlements.presentPaywall()
                        } label: {
                            HStack {
                                Label("Older workouts", systemImage: "lock.fill")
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
            }
            .navigationTitle("Workouts")
            .sheet(item: $liveDraft) { draft in
                LiveWorkoutView(initialDraft: draft)
            }
        }
    }
}

// MARK: - Live structured logger

public struct DraftSet: Identifiable, Equatable {
    public var id = UUID()
    public var reps: Int = 8
    public var weightKg: Double = 0
    public var rpe: Double? = nil
}

public struct DraftExercise: Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var muscleGroup: String
    public var sets: [DraftSet]
}

public struct LiveDraft: Identifiable {
    public var id = UUID()
    public var title: String
    public var exercises: [DraftExercise]

    public static func fromTemplate(_ t: WorkoutTemplate) -> LiveDraft {
        LiveDraft(title: t.name, exercises: t.exercises.map { ex in
            DraftExercise(name: ex.name, muscleGroup: ex.muscleGroup,
                          sets: ex.sets.map { DraftSet(reps: $0.reps ?? 8,
                                                       weightKg: $0.weightKg ?? 0,
                                                       rpe: $0.rpe) })
        })
    }

    public static func repeatLast(from s: WorkoutSession) -> LiveDraft {
        var order: [String] = []
        var grouped: [String: [DraftSet]] = [:]
        var groups: [String: String] = [:]
        for set in s.sortedSets {
            if grouped[set.exerciseName] == nil { order.append(set.exerciseName) }
            grouped[set.exerciseName, default: []].append(
                DraftSet(reps: set.reps ?? 8, weightKg: set.weightKg ?? 0, rpe: set.rpe))
            groups[set.exerciseName] = set.muscleGroup
        }
        return LiveDraft(title: s.title, exercises: order.map {
            DraftExercise(name: $0, muscleGroup: groups[$0] ?? "", sets: grouped[$0] ?? [])
        })
    }
}

struct LiveWorkoutView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var draft: LiveDraft
    @State private var showPicker = false
    @State private var showRestTimer = false
    @State private var confirmDiscard = false
    @State private var confirmEmptyFinish = false
    @State private var startedAt = Date()
    /// Weight entry field width; scales with Dynamic Type (A29) so
    /// digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var weightFieldWidth: CGFloat = 70

    init(initialDraft: LiveDraft) {
        _draft = State(initialValue: initialDraft)
    }

    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Workout name", text: $draft.title)
                        .font(.ff(.headline))
                        .accessibilityLabel("Workout name")
                }
                ForEach($draft.exercises) { $exercise in
                    Section {
                        ForEach($exercise.sets) { $set in
                            HStack(spacing: 12) {
                                Stepper(value: $set.reps, in: 0...200) {
                                    Text("\(set.reps) reps")
                                }
                                .accessibilityLabel("Reps for \(exercise.name)")
                                Spacer()
                                // Optional value: a fresh set (0 kg)
                                // shows an EMPTY field, not a literal
                                // "0" — typing in front of that zero
                                // appends to it, turning 60 into 600
                                // (build 39's recording and readback).
                                TextField("Weight", value: Binding(
                                    get: { set.weightKg == 0 ? nil : WeightUnit.display(fromKg: set.weightKg, unit: unit) },
                                    set: { set.weightKg = $0.map { WeightUnit.kg(from: $0, unit: unit) } ?? 0 }),
                                          format: .number)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: weightFieldWidth)
                                    .accessibilityLabel("Weight in \(unit == .lb ? "pounds" : "kilograms")")
                                Text(unit == .lb ? "lb" : "kg")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        .onDelete { idx in exercise.sets.remove(atOffsets: idx) }
                        Button("Add set") {
                            let last = exercise.sets.last ?? DraftSet()
                            exercise.sets.append(last)
                            showRestTimer = true
                        }
                        Button("Rest timer") { showRestTimer = true }
                            .foregroundStyle(Color.ffTextSecondary)
                    } header: {
                        Text(exercise.name)
                    }
                }
                Section {
                    Button("Add exercise") { showPicker = true }
                        .font(.ff(.headline))
                }
                Section {
                    FFPrimaryButton(title: "Finish workout") { finish() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Log workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if draft.exercises.isEmpty {
                            dismiss()
                        } else {
                            confirmDiscard = true
                        }
                    }
                }
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard) {
                Button("Discard workout", role: .destructive) { dismiss() }
                Button("Keep logging") {}
            } message: {
                Text("The exercises and sets in this draft will be lost.")
            }
            .confirmationDialog("Save an empty workout?", isPresented: $confirmEmptyFinish) {
                Button("Save anyway") { performFinish() }
                Button("Keep logging") {}
            } message: {
                Text("No sets have reps or weight yet, so this workout will be saved with no sets in it.")
            }
            .sheet(isPresented: $showPicker) {
                ExercisePickerView { info in
                    draft.exercises.append(DraftExercise(
                        name: info.name, muscleGroup: info.muscleGroup,
                        sets: [DraftSet()]))
                }
            }
            .sheet(isPresented: $showRestTimer) {
                RestTimerView()
                    .presentationDetents([.medium])
            }
            // A swipe down must not silently drop a draft either:
            // with exercises present, leaving goes through Cancel
            // and its discard confirmation above.
            .interactiveDismissDisabled(!draft.exercises.isEmpty)
        }
    }

    private func finish() {
        let loggedSets = draft.exercises.flatMap(\.sets)
            .filter { $0.reps > 0 || $0.weightKg > 0 }.count
        guard loggedSets > 0 else {
            confirmEmptyFinish = true
            return
        }
        performFinish()
    }

    private func performFinish() {
        let session = WorkoutSession()
        session.startDate = startedAt
        session.endDate = Date()
        session.title = draft.title.isEmpty ? "Workout" : draft.title
        session.source = "manual"
        context.insert(session)
        var idx = 0
        for ex in draft.exercises {
            for s in ex.sets where s.reps > 0 || s.weightKg > 0 {
                let e = ExerciseSetEntry()
                e.exerciseName = ex.name
                e.muscleGroup = ex.muscleGroup
                e.reps = s.reps
                e.weightKg = s.weightKg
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
        dismiss()
    }
}

struct ExercisePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var group: String? = nil
    let onPick: (ExerciseInfo) -> Void

    var body: some View {
        NavigationStack {
            VStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("All", nil)
                        ForEach(ExerciseDatabase.shared.muscleGroups, id: \.self) { g in
                            chip(g, g)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 8)
                List(ExerciseDatabase.shared.search(query, muscleGroup: group), id: \.name) { info in
                    Button {
                        onPick(info)
                        dismiss()
                    } label: {
                        HStack {
                            Text(info.name).foregroundStyle(Color.ffTextPrimary)
                            Spacer()
                            Text(info.equipment).font(.ff(.footnote))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        // The whole row is the tap target, not just
                        // its texts: with the plain style the empty
                        // middle of the row (the Spacer) is not
                        // hit-testable, so a tap there did nothing —
                        // the same bug build 38 fixed in
                        // FoodSearchView. On the largest iPhone the
                        // row's centre falls in that gap, so every
                        // centre tap landed on dead space and the
                        // picker never dismissed (builds 43–45,
                        // largest iPhone only; build 45's recordings
                        // show both the first tap and the conditional
                        // retry tap landing with the keyboard already
                        // down and the picker never moving).
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Exercises")
            .searchable(text: $query, prompt: "Search 500+ exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func chip(_ label: String, _ value: String?) -> some View {
        Button(label) { group = value }
            .font(.ff(.subheadline, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 44)
            .background(group == value ? Color.ffAccent : Color.ffSurfaceRaised)
            .foregroundStyle(group == value ? Color.black : Color.ffTextPrimary)
            .clipShape(Capsule())
            .contentShape(Capsule())
            .buttonStyle(.plain)
    }
}

struct RestTimerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var secondsLeft = 90
    @State private var running = false
    /// The countdown is a display numeral; it scales with Dynamic
    /// Type relative to largeTitle (A29).
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize: CGFloat = 56
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Text("Rest")
                .font(.ff(.headline))
                .foregroundStyle(Color.ffTextSecondary)
            Text(String(format: "%d:%02d", secondsLeft / 60, secondsLeft % 60))
                .font(.system(size: timerSize, weight: .bold))
                .accessibilityLabel("Rest timer \(secondsLeft) seconds remaining")
            HStack(spacing: 12) {
                ForEach([60, 90, 120, 180], id: \.self) { s in
                    Button("\(s)s") { secondsLeft = s; running = true }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .frame(minHeight: 44)
                        .background(Color.ffSurfaceRaised).clipShape(Capsule())
                        .contentShape(Capsule())
                }
            }
            HStack(spacing: 12) {
                Button(running ? "Pause" : "Start") { running.toggle() }
                    .font(.ff(.headline))
                Button("Done") { dismiss() }
            }
        }
        .padding(24)
        .ffScreen()
        .onReceive(timer) { _ in
            if running && secondsLeft > 0 {
                secondsLeft -= 1
                if secondsLeft == 0 {
                    running = false
                    Haptics.success()
                }
            }
        }
    }
}

// MARK: - Detail + insights

struct SessionDetailView: View {
    let session: WorkoutSession
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    var body: some View {
        List {
            Section {
                ForEach(session.sortedSets, id: \.id) { set in
                    HStack {
                        Text(set.exerciseName)
                        Spacer()
                        Text(detail(set))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
            } header: {
                Text("\(session.sortedSets.count) sets · \(Int(session.durationSec / 60)) min")
            }
            if !session.notes.isEmpty {
                Section("Notes") { Text(session.notes) }
            }
            Section("Source") {
                Text(session.source.capitalized + (session.mergedFrom.map { " (merged: \($0))" } ?? ""))
            }
        }
        .navigationTitle(session.title)
    }

    private func detail(_ set: ExerciseSetEntry) -> String {
        if let d = set.distanceKm { return "\(d.ffOneDecimal) km" }
        let w = set.weightKg.map { "\(WeightUnit.display(fromKg: $0, unit: unit).ffRounded) \(unit == .lb ? "lb" : "kg")" } ?? "BW"
        return "\(w) × \(set.reps ?? 0)"
    }
}

struct WorkoutInsightsView: View {
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    private var weekVolume: [(group: String, volume: Double)] {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        var totals: [String: Double] = [:]
        for s in sessions where s.startDate >= weekAgo {
            for set in s.sortedSets {
                totals[set.muscleGroup.isEmpty ? "Other" : set.muscleGroup, default: 0] += set.volumeKg
            }
        }
        return totals.map { (group: $0.key, volume: $0.value) }.sorted { $0.volume > $1.volume }
    }

    private var prs: [(exercise: String, weightKg: Double)] {
        var best: [String: Double] = [:]
        for s in sessions {
            for set in s.sortedSets {
                if let w = set.weightKg { best[set.exerciseName] = max(best[set.exerciseName] ?? 0, w) }
            }
        }
        return best.map { (exercise: $0.key, weightKg: $0.value) }
            .sorted { $0.weightKg > $1.weightKg }
    }

    private var suggestions: [String] {
        // Progressive overload: if the most recent session's top set for an
        // exercise hit 12+ reps, suggest adding weight next time.
        var seen = Set<String>()
        var out: [String] = []
        for s in sessions {
            for set in s.sortedSets where (set.reps ?? 0) >= 12 && (set.weightKg ?? 0) > 0 {
                if seen.insert(set.exerciseName).inserted {
                    let add = WeightUnit.display(fromKg: 2.5, unit: unit)
                    out.append("\(set.exerciseName): you hit \(set.reps ?? 0) reps — try +\(add.ffOneDecimal) \(unit == .lb ? "lb" : "kg") next session.")
                }
            }
        }
        return Array(out.prefix(5))
    }

    var body: some View {
        List {
            Section("Volume this week by muscle group") {
                if weekVolume.isEmpty {
                    Text("Log a workout to see weekly volume.")
                        .foregroundStyle(Color.ffTextSecondary)
                } else {
                    Chart(weekVolume, id: \.group) { item in
                        BarMark(x: .value("Volume kg", item.volume),
                                y: .value("Muscle group", item.group))
                            .foregroundStyle(Color.ffAccent)
                    }
                    .frame(height: CGFloat(max(120, weekVolume.count * 28)))
                    .accessibilityLabel("Weekly training volume by muscle group")
                }
            }
            Section("Personal records (best weight)") {
                ForEach(prs.prefix(12), id: \.exercise) { pr in
                    HStack {
                        Text(pr.exercise)
                        Spacer()
                        Text("\(WeightUnit.display(fromKg: pr.weightKg, unit: unit).ffRounded) \(unit == .lb ? "lb" : "kg")")
                            .fontWeight(.semibold)
                    }
                }
            }
            if !suggestions.isEmpty {
                Section("Progressive overload") {
                    ForEach(suggestions, id: \.self) { Text($0) }
                }
            }
        }
        .navigationTitle("Insights")
    }
}
