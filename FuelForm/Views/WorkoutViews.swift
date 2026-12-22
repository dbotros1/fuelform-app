import SwiftUI
import SwiftData
import Charts
import Combine

struct WorkoutsView: View {
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutTemplate.createdAt) private var templates: [WorkoutTemplate]
    @State private var liveDraft: LiveDraft? = nil
    @State private var showPlanBuilder = false
    @State private var showAddWorkout = false
    /// What the add (+) sheet chose, started once the sheet is gone
    /// so the workout sheet never stacks on it.
    @State private var pendingAdd: WorkoutAddChoice? = nil
    @ObservedObject private var entitlements = EntitlementManager.shared

    /// The newest workout that has sets to repeat. An imported run
    /// or Watch session with no sets would open an empty workout.
    private var lastLiftingSession: WorkoutSession? {
        sessions.first { !($0.sets ?? []).isEmpty }
    }

    /// Free users browse the last 14 days of workouts; anything
    /// older stays stored and comes back with Pro.
    private var visibleSessions: [WorkoutSession] {
        guard !entitlements.isUnlocked(.unlimitedHistory) else { return sessions }
        let now = Date()
        return sessions.filter { ProGate.isWithinFreeHistory($0.startDate, now: now) }
    }

    private var hasOlderSessions: Bool { visibleSessions.count < sessions.count }

    /// One of the start actions at the top of the page. A
    /// default-style button paints its whole label in the tab tint
    /// (the accent lime), which cannot be read on the light list
    /// rows in light mode — the owner's contrast rule (Dec 6,
    /// 2026): green text only on a black or dark backing. So these
    /// rows follow the Templates rows below and the Log tab's
    /// rows: plain style, accent icon, primary text, and the whole
    /// row as the tap target.
    private func startRow(_ title: String, systemImage: String,
                          headline: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .foregroundStyle(Color.ffAccent)
                Text(title)
                    .font(.ff(headline ? .headline : .body))
                    .foregroundStyle(Color.ffTextPrimary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func startPendingAdd() {
        guard let choice = pendingAdd else { return }
        pendingAdd = nil
        switch choice {
        case .empty:
            liveDraft = LiveDraft(title: "Workout", exercises: [])
        case .repeatLast(let s):
            liveDraft = LiveDraft.repeatLast(from: s)
        case .template(let t):
            liveDraft = LiveDraft.fromTemplate(t)
        case .plan:
            showPlanBuilder = true
        }
    }

    /// An unfinished workout from before the app closed reopens
    /// exactly as it was left.
    private func restoreSavedWorkout() {
        guard liveDraft == nil, let saved = LiveDraftStore.load() else { return }
        // A draft with nothing in it (no exercises, no typed
        // exercise, still on the default title) holds nothing worth
        // reopening: it is what an opened-and-abandoned logger
        // leaves behind. Drop it instead of presenting an empty
        // sheet on every launch. Any draft with a set logged always
        // reopens, which is the behavior the readiness gate checks.
        let typed = (saved.typedExercise ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if saved.exercises.isEmpty && typed.isEmpty && saved.title == "Workout" {
            LiveDraftStore.clear()
            return
        }
        liveDraft = saved
    }

    private func startRequestedWorkout() {
        guard liveDraft == nil, WorkoutStartRequest.consume() else { return }
        liveDraft = LiveDraft(title: "Workout", exercises: [])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            List {
                Section {
                    startRow("Start empty workout", systemImage: "play.fill", headline: true) {
                        liveDraft = LiveDraft(title: "Workout", exercises: [])
                    }
                    if let last = lastLiftingSession {
                        startRow("Repeat last workout", systemImage: "arrow.clockwise") {
                            liveDraft = LiveDraft.repeatLast(from: last)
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
                // The plan builder sits below Templates on purpose.
                // It launched in the Dec 6, 2026 batch as a third
                // row in the start section above, and at the
                // largest Dynamic Type those three stacked rows
                // each grow to two text lines, which pushes the
                // whole Templates section past the first screen —
                // a List only realizes rows near the visible
                // region, so the templates were not in the
                // accessibility tree until scrolled to (build 49's
                // AccessibilityUITests failure). Starting and
                // repeating stay on top as the primary actions;
                // the plan builder is a secondary start path and
                // keeps its own card here.
                Section {
                    startRow("Build a plan for you", systemImage: "list.bullet.clipboard") {
                        showPlanBuilder = true
                    }
                }
                Section("Insights") {
                    ProNavRow(title: "Volume, PRs and suggestions",
                              systemImage: "chart.bar.fill",
                              feature: .insights) { WorkoutInsightsView() }
                    NavigationLink {
                        ExerciseProgressView()
                    } label: {
                        Label("Exercise progress", systemImage: "chart.line.uptrend.xyaxis")
                    }
                }
                Section("History") {
                    if sessions.isEmpty {
                        Text("No workouts yet. Start one above.")
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    ForEach(visibleSessions, id: \.id) { s in
                        NavigationLink {
                            SessionDetailView(session: s) {
                                liveDraft = LiveDraft.repeatLast(from: s)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.ff(.callout, weight: .semibold))
                                Text("\(s.startDate.formatted(date: .abbreviated, time: .shortened)) · \(s.sortedSets.count) sets · \(s.source.capitalized)")
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        // Any past session can seed a new workout, not
                        // just the most recent one: swipe a history row
                        // to repeat that day (the last chest day, say)
                        // with its weights and reps carried over.
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                context.delete(s)
                                try? context.save()
                                Haptics.tap()
                                AppState.shared.showToast("Workout deleted")
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            Button {
                                liveDraft = LiveDraft.repeatLast(from: s)
                            } label: {
                                // The swipe fill is the accent lime;
                                // its label takes black, the pairing
                                // FFPrimaryButton uses, instead of
                                // the default white on lime.
                                Label("Repeat", systemImage: "arrow.clockwise")
                                    .foregroundStyle(Color.black)
                            }
                            .tint(Color.ffAccent)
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
                // Trailing spacer so the last History row can
                // scroll fully above the + band on iPhone SE.
                Color.clear
                    .frame(height: FFChrome.scrollBottomClearance)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityHidden(true)
            }
            .ffTabScrollClearance()
            // Same fixed band as Today and Food (audit fix,
            // build 31): the + button gets its own band below the
            // list instead of floating over the Insights and
            // History rows, and the last history row always
            // scrolls fully clear of the band and the tab bar.
            // Extra list inset keeps that last History row
            // reachable on iPhone SE (375×667).
            FFAddButtonBand {
                FFFloatingAddButton("Add workout") { showAddWorkout = true }
            }
            }
            .background(Color.ffBackground)
            .navigationTitle("Workouts")
            .ffOpaqueTabBar()
            .sheet(isPresented: $showAddWorkout, onDismiss: startPendingAdd) {
                WorkoutAddSheet(lastSession: lastLiftingSession, templates: templates) { choice in
                    pendingAdd = choice
                    showAddWorkout = false
                }
                .presentationDetents([.medium, .large])
            }
            // The saved draft is cleared only inside LiveWorkoutView,
            // by an explicit Finish, Discard, or Cancel. It is never
            // cleared here on dismissal: a sheet dismissal is not
            // proof the user finished or discarded anything, because
            // the sheet also dismisses when this view is torn down,
            // which is exactly what happens if RootView leaves the
            // tabs (as it did in the Dec 13, 2026 sign-in failure,
            // where the teardown deleted the in-progress workout).
            // Closing the app is not a dismissal either, so the draft
            // survives it and reopens on next launch.
            .sheet(item: $liveDraft) { draft in
                LiveWorkoutView(initialDraft: draft)
            }
            // "Start a workout" from the Today quick-log sheet. The
            // tab may be created by that very request (onAppear) or
            // already exist (the notification).
            .onAppear {
                restoreSavedWorkout()
                startRequestedWorkout()
            }
            .onReceive(NotificationCenter.default.publisher(for: WorkoutStartRequest.notification)) { _ in
                Task { @MainActor in startRequestedWorkout() }
            }
            .sheet(isPresented: $showPlanBuilder) {
                PlanBuilderView()
            }
        }
    }
}

// MARK: - Live structured logger

public struct DraftSet: Identifiable, Equatable, Codable {
    public var id = UUID()
    public var reps: Int = 8
    public var weightKg: Double = 0
    public var rpe: Double? = nil
    /// The weight exactly as typed, in the user's unit ("62.", "60,5").
    /// Kept so a half-typed number survives a redraw or a relaunch;
    /// nil until the user types, then the field shows weightKg.
    public var weightEntry: String? = nil
    /// What this set was in the session the draft was repeated from.
    /// The entry fields start from those values and change as the
    /// user types, so the previous numbers are kept separately and
    /// stay on screen as a "Last time" reference for the whole set.
    public var previousReps: Int? = nil
    public var previousWeightKg: Double? = nil
}

public struct DraftExercise: Identifiable, Equatable, Codable {
    public var id = UUID()
    public var name: String
    public var muscleGroup: String
    public var sets: [DraftSet]
}

public struct LiveDraft: Identifiable, Equatable, Codable {
    public var id = UUID()
    public var title: String
    public var exercises: [DraftExercise]
    /// When the workout started; kept with the draft so a restored
    /// workout keeps its real duration.
    public var startedAt = Date()
    /// An exercise name being typed, saved with the draft so it
    /// survives the app closing. Optional so older saved drafts load.
    public var typedExercise: String? = nil

    public static func fromTemplate(_ t: WorkoutTemplate) -> LiveDraft {
        LiveDraft(title: t.name, exercises: t.exercises.map { ex in
            DraftExercise(name: ex.name, muscleGroup: ex.muscleGroup,
                          sets: ex.sets.map { DraftSet(reps: $0.reps ?? 8,
                                                       weightKg: $0.weightKg ?? 0,
                                                       rpe: $0.rpe) })
        })
    }

    /// Builds a new draft from any past session — the "Repeat last
    /// workout" shortcut passes the most recent one, and History
    /// passes whichever session the user picked. Each set starts
    /// from that session's values and also remembers them as its
    /// previous values, so the live logger can keep "last time"
    /// visible next to the new numbers.
    public static func repeatLast(from s: WorkoutSession) -> LiveDraft {
        var order: [String] = []
        var grouped: [String: [DraftSet]] = [:]
        var groups: [String: String] = [:]
        for set in s.sortedSets {
            if grouped[set.exerciseName] == nil { order.append(set.exerciseName) }
            grouped[set.exerciseName, default: []].append(
                DraftSet(reps: set.reps ?? 8, weightKg: set.weightKg ?? 0, rpe: set.rpe,
                         previousReps: set.reps, previousWeightKg: set.weightKg))
            groups[set.exerciseName] = set.muscleGroup
        }
        return LiveDraft(title: s.title, exercises: order.map {
            DraftExercise(name: $0, muscleGroup: groups[$0] ?? "", sets: grouped[$0] ?? [])
        })
    }
}

/// The in-progress workout, saved on every change so closing the
/// app, a crash, or the system ending it never loses a set. Cleared
/// only when the workout is finished or the user discards it.
enum LiveDraftStore {
    static let key = "ff.liveWorkoutDraft.v1"

    static func save(_ draft: LiveDraft) {
        guard let data = try? JSONEncoder().encode(draft) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func load() -> LiveDraft? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LiveDraft.self, from: data)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct LiveWorkoutView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    /// Past sessions, newest first: the source for "last time"
    /// reference values and tips when the draft did not come from
    /// repeating a session (template starts, picked exercises).
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var pastSessions: [WorkoutSession]
    @Query private var savedTemplates: [WorkoutTemplate]
    @State private var draft: LiveDraft
    @State private var showPicker = false
    @State private var confirmDiscard = false
    @State private var confirmEmptyFinish = false
    /// The rest countdown runs inline after each added set, so
    /// logging never stops for a sheet. nil when no rest is running.
    @State private var restEndsAt: Date? = nil
    @State private var restNow = Date()
    private let originalTitle: String
    private let restTick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// Weight entry field width; scales with Dynamic Type (A29) so
    /// digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var weightFieldWidth: CGFloat = 70

    init(initialDraft: LiveDraft) {
        _draft = State(initialValue: initialDraft)
        originalTitle = initialDraft.title
    }

    /// Anything the user has put in: exercises, or a renamed workout.
    private var hasInput: Bool {
        !draft.exercises.isEmpty || draft.title != originalTitle
            || !(draft.typedExercise ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var typedExercise: Binding<String> {
        Binding(get: { draft.typedExercise ?? "" },
                set: { draft.typedExercise = $0.isEmpty ? nil : $0 })
    }

    /// Up to three list exercises matching what is typed, shortest first.
    private var typedMatches: [ExerciseInfo] {
        let typed = (draft.typedExercise ?? "").trimmingCharacters(in: .whitespaces)
        guard typed.count >= 2 else { return [] }
        return Array(ExerciseDatabase.shared.search(typed).prefix(3))
    }

    private func appendExercise(_ info: ExerciseInfo) {
        draft.exercises.append(DraftExercise(
            name: info.name, muscleGroup: info.muscleGroup, sets: [DraftSet()]))
        draft.typedExercise = nil
    }

    /// The typed name goes straight into the workout: a list
    /// exercise of exactly that name, or a new one kept for next time.
    private func addTypedExercise() {
        let typed = (draft.typedExercise ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        if let info = ExerciseDatabase.shared.info(forExercise: typed)
            ?? ExerciseDatabase.shared.addCustom(name: typed, muscleGroup: nil) {
            appendExercise(info)
            Haptics.success()
        }
    }

    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Workout name", text: $draft.title)
                        .font(.ff(.headline))
                        .accessibilityLabel("Workout name")
                } footer: {
                    Text("A named workout is saved as a template when you finish, so you can start it again any day from Templates.")
                }
                ForEach($draft.exercises) { $exercise in
                    Section {
                        if let tip = tip(for: exercise) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "lightbulb")
                                    .foregroundStyle(Color.ffAccent)
                                    .accessibilityHidden(true)
                                Text(tip)
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                        ForEach($exercise.sets) { $set in
                            VStack(alignment: .leading, spacing: 4) {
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
                                    // Text binding, updated on every key:
                                    // the typed text is kept as typed and
                                    // saved at once, so nothing is lost if
                                    // the app closes mid-number.
                                    TextField("Weight", text: Binding(
                                        get: { set.weightEntry ?? (set.weightKg == 0 ? "" : WeightUnit.display(fromKg: set.weightKg, unit: unit).ffTrimmed) },
                                        set: { text in
                                            set.weightEntry = text
                                            set.weightKg = text.ffNumber.map { WeightUnit.kg(from: $0, unit: unit) } ?? 0
                                        }))
                                        .keyboardType(.decimalPad)
                                        .multilineTextAlignment(.trailing)
                                        .frame(width: weightFieldWidth)
                                        .accessibilityLabel("Weight in \(unit == .lb ? "pounds" : "kilograms")")
                                    Text(unit == .lb ? "lb" : "kg")
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                                // Last time's numbers stay visible
                                // under the fields while the new ones
                                // are typed over them.
                                // One tap on it copies last time's
                                // numbers into this set.
                                if let idx = exercise.sets.firstIndex(where: { $0.id == set.id }),
                                   let caption = previousCaption(for: exercise, at: idx) {
                                    Button {
                                        let ref = referenceSets(for: exercise)
                                        if idx < ref.count {
                                            set.reps = ref[idx].reps
                                            set.weightKg = ref[idx].weightKg
                                            set.weightEntry = nil
                                        }
                                    } label: {
                                        Text(caption)
                                            .font(.ff(.footnote))
                                            .foregroundStyle(Color.ffTextSecondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityHint("Copies last time's numbers into this set")
                                }
                            }
                        }
                        .onDelete { idx in exercise.sets.remove(atOffsets: idx) }
                        Button("Add set") {
                            var next = exercise.sets.last ?? DraftSet()
                            // A fresh identity (the old code appended
                            // the last set unchanged, duplicating its
                            // id) and no "last time" of its own: this
                            // set did not happen last time.
                            next.id = UUID()
                            next.previousReps = nil
                            next.previousWeightKg = nil
                            exercise.sets.append(next)
                            // Rest starts by itself, inline: no
                            // sheet to dismiss before the next set.
                            startRest(seconds: 90)
                        }
                    } header: {
                        Text(exercise.name)
                    }
                }
                // Typing comes first: the name goes straight into the
                // workout. The full list is the second option.
                Section {
                    HStack {
                        TextField("Type an exercise, like Bicep Curls", text: typedExercise)
                            .submitLabel(.done)
                            .onSubmit { addTypedExercise() }
                            .accessibilityLabel("Exercise name")
                        if !(draft.typedExercise ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                            Button("Add") { addTypedExercise() }
                                .font(.ff(.headline))
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Add typed exercise")
                        }
                    }
                    ForEach(typedMatches, id: \.name) { info in
                        Button {
                            appendExercise(info)
                        } label: {
                            HStack {
                                Text(info.name).foregroundStyle(Color.ffTextPrimary)
                                Spacer()
                                Text(info.equipment).font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button("Choose from the list") { showPicker = true }
                        .accessibilityIdentifier("Add exercise")
                } header: {
                    Text("Add exercise")
                }
            }
            .navigationTitle("Log workout")
            .ffKeyboardDone()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasInput {
                            confirmDiscard = true
                        } else {
                            LiveDraftStore.clear()
                            dismiss()
                        }
                    }
                }
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard) {
                Button("Discard workout", role: .destructive) {
                    LiveDraftStore.clear()
                    dismiss()
                }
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
                ExercisePickerView { info in appendExercise(info) }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    restBar
                    FFPrimaryButton(title: "Finish workout") { finish() }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                        .accessibilityLabel("Finish workout")
                }
                .background(Color.ffBackground)
            }
            .onReceive(restTick) { now in
                restNow = now
                if let end = restEndsAt, now >= end {
                    restEndsAt = nil
                    Haptics.success()
                }
            }
            // Saved on every change, and once on open so a repeated
            // or template workout is safe from the first second.
            .onAppear { LiveDraftStore.save(draft) }
            .onChange(of: draft) { _, newValue in LiveDraftStore.save(newValue) }
            // A swipe down must not silently drop a draft either:
            // with input present, leaving goes through Cancel and
            // its discard confirmation above.
            .interactiveDismissDisabled(hasInput)
        }
        // Everything in this sheet that takes the tint — the
        // Cancel button, Add set, Add exercise, the steppers, and
        // the confirmation-dialog buttons — would otherwise render
        // in the accent lime inherited from the tab bar, which
        // cannot be read on the light bars and dialogs in light
        // mode (owner's contrast rule, Dec 6, 2026: green text
        // only on a black or dark backing). Scoping the tint to
        // the primary text color keeps every one of them readable
        // on its actual backing in both modes.
        .tint(Color.ffTextPrimary)
    }

    @ViewBuilder
    private var restBar: some View {
        if let end = restEndsAt {
            let left = max(0, Int(end.timeIntervalSince(restNow).rounded()))
            HStack(spacing: 12) {
                Image(systemName: "timer").accessibilityHidden(true)
                Text("Rest \(left / 60):\(String(format: "%02d", left % 60))")
                    .font(.ff(.headline))
                    .monospacedDigit()
                    .accessibilityLabel("Rest, \(left) seconds left")
                Spacer()
                Button("+30s") { restEndsAt = end.addingTimeInterval(30) }
                    .accessibilityLabel("Add 30 seconds of rest")
                Button("Skip rest") { restEndsAt = nil }
                    .font(.ff(.headline))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private func startRest(seconds: Int) {
        restNow = Date()
        restEndsAt = restNow.addingTimeInterval(TimeInterval(seconds))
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
        session.startDate = draft.startedAt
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
        saveAsTemplate()
        try? context.save()
        LiveDraftStore.clear()
        if Analytics.claimFirstLog(.workout) { Analytics.track(.firstLog(kind: .workout)) }
        Haptics.success()
        appState.showToast("Workout saved")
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

    /// A finished workout with a name of its own becomes a template
    /// automatically: a new one, or the template of the same name
    /// updated to what was just done (so its weights stay current).
    private func saveAsTemplate() {
        let name = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.lowercased() != "workout" else { return }
        let exercises: [TemplateExercise] = draft.exercises.compactMap { ex in
            let sets = ex.sets.filter { $0.reps > 0 || $0.weightKg > 0 }
                .map { TemplateSet(reps: $0.reps, weightKg: $0.weightKg > 0 ? $0.weightKg : nil, rpe: $0.rpe) }
            return sets.isEmpty ? nil : TemplateExercise(name: ex.name, muscleGroup: ex.muscleGroup, sets: sets)
        }
        guard !exercises.isEmpty else { return }
        if let existing = savedTemplates.first(where: { $0.name.lowercased() == name.lowercased() }) {
            existing.exercises = exercises
            existing.lastUsedAt = Date()
        } else {
            let t = WorkoutTemplate()
            t.name = name
            t.exercises = exercises
            t.lastUsedAt = Date()
            context.insert(t)
        }
    }

    // MARK: - Last time, beside this time

    /// The reference sets for an exercise: what was done last time.
    /// A draft repeated from a session carries them on its own sets;
    /// for a workout started any other way (template, picker) they
    /// come from the most recent past session with that exercise.
    private func referenceSets(for exercise: DraftExercise) -> [(reps: Int, weightKg: Double)] {
        if exercise.sets.contains(where: { $0.previousReps != nil || $0.previousWeightKg != nil }) {
            return exercise.sets.map {
                (reps: $0.previousReps ?? $0.reps, weightKg: $0.previousWeightKg ?? $0.weightKg)
            }
        }
        let name = exercise.name.lowercased()
        guard let session = pastSessions.first(where: { s in
            s.sortedSets.contains { $0.exerciseName.lowercased() == name }
        }) else { return [] }
        return session.sortedSets
            .filter { $0.exerciseName.lowercased() == name }
            .map { (reps: $0.reps ?? 0, weightKg: $0.weightKg ?? 0) }
    }

    private func previousCaption(for exercise: DraftExercise, at index: Int) -> String? {
        let ref = referenceSets(for: exercise)
        guard index < ref.count else { return nil }
        let p = ref[index]
        guard p.reps > 0 || p.weightKg > 0 else { return nil }
        if p.weightKg > 0 { return "Last time: \(weightText(p.weightKg)) × \(p.reps)" }
        return "Last time: \(p.reps) reps, bodyweight"
    }

    /// One calm suggestion per exercise, from last time's top set —
    /// the same progressive-overload idea as Insights, shown while
    /// the workout is being logged instead of only after it.
    private func tip(for exercise: DraftExercise) -> String? {
        let ref = referenceSets(for: exercise).filter { $0.reps > 0 }
        guard let top = ref.max(by: { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }) else { return nil }
        if top.weightKg == 0 {
            return "Last time you managed \(top.reps) reps. Try to add a rep today if you can."
        }
        let topText = "\(weightText(top.weightKg)) × \(top.reps)"
        if top.reps >= 12 {
            // The next step in the user's own unit: 5 lb or 2.5 kg,
            // so a pounds user sees 140 after 135, not 141.
            let step = unit == .lb ? WeightUnit.kg(from: 5, unit: .lb) : 2.5
            return "Last time your top set was \(topText). If that feels manageable today, you could try \(weightText(top.weightKg + step))."
        }
        if top.reps <= 5 {
            return "Last time your top set was \(topText). Aim to match it today, or add a rep, before adding weight."
        }
        return "Last time your top set was \(topText). Try to match it today, or add a rep if you can."
    }

    private func weightText(_ kg: Double) -> String {
        "\(WeightUnit.display(fromKg: kg, unit: unit).ffRounded) \(unit == .lb ? "lb" : "kg")"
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
                List {
                    // Typing a name the list does not have is enough:
                    // this row, always first, adds it as an exercise
                    // (and the keyboard's Search key does the same
                    // when nothing matches). It is saved for next time.
                    if let typed = newExerciseName {
                        Button {
                            addTyped()
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add \u{201C}\(typed)\u{201D}")
                                        .font(.ff(.headline))
                                        .foregroundStyle(Color.ffTextPrimary)
                                    Text("Use it now and keep it for next time")
                                        .font(.ff(.footnote))
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                            } icon: {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(Color.ffAccent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add new exercise \(typed)")
                    }
                    ForEach(results, id: \.name) { info in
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
            }
            .navigationTitle("Exercises")
            .searchable(text: $query, prompt: "Search or type a new exercise")
            .onSubmit(of: .search) {
                // Search key: an exact name picks it, a name with no
                // match at all is added; otherwise the list stays.
                let typed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let exact = results.first(where: { $0.name.lowercased() == typed }) {
                    onPick(exact)
                    dismiss()
                } else if results.isEmpty, newExerciseName != nil {
                    addTyped()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        // The Cancel button takes the tint; keep it the primary
        // text color, not the accent lime, so it reads on the
        // light navigation bar in light mode (owner's contrast
        // rule, Dec 6, 2026).
        .tint(Color.ffTextPrimary)
    }

    private var results: [ExerciseInfo] {
        ExerciseDatabase.shared.search(query, muscleGroup: group)
    }

    /// The typed text, when it is not already an exercise's exact name.
    private var newExerciseName: String? {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.count >= 2 else { return nil }
        let exists = ExerciseDatabase.shared.info(forExercise: typed) != nil
        return exists ? nil : typed
    }

    private func addTyped() {
        guard let typed = newExerciseName,
              let info = ExerciseDatabase.shared.addCustom(name: typed, muscleGroup: group) else { return }
        onPick(info)
        dismiss()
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
        // The Start/Pause and Done buttons take the tint; on this
        // screen's light backing in light mode the accent lime
        // cannot be read, so the tint here is the primary text
        // color (owner's contrast rule, Dec 6, 2026).
        .tint(Color.ffTextPrimary)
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
    /// Set by the History list: starts a new live workout from this
    /// session, with its weights and reps carried over.
    var onRepeat: (() -> Void)? = nil
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @State private var name = ""
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool
    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    var body: some View {
        List {
            Section("Name") {
                TextField("Workout name", text: $name)
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit { saveName() }
                    .accessibilityIdentifier("Workout name")
            }
            if let onRepeat, !session.sortedSets.isEmpty {
                Section {
                    Button {
                        onRepeat()
                    } label: {
                        // Plain style with an accent icon and
                        // primary text, like the start rows on
                        // the Workouts page: a default-style label
                        // renders all in the accent lime, which
                        // cannot be read on the light row in
                        // light mode (owner's contrast rule,
                        // Dec 6, 2026).
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(Color.ffAccent)
                            Text("Start a new workout from this one")
                                .foregroundStyle(Color.ffTextPrimary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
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
            Section {
                Button("Delete this workout", role: .destructive) {
                    confirmDelete = true
                }
            }
        }
        .navigationTitle(session.title)
        .onAppear { name = session.title }
        // Saved as you type, so leaving the screen never loses it.
        .onChange(of: name) { _, _ in saveName() }
        .onDisappear { saveName() }
        .confirmationDialog("Delete this workout?", isPresented: $confirmDelete) {
            Button("Delete workout", role: .destructive) {
                context.delete(session)
                try? context.save()
                Haptics.tap()
                appState.showToast("Workout deleted")
                dismiss()
            }
            Button("Keep it") {}
        }
    }

    /// An empty name is not saved: the last real name stays.
    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != session.title else { return }
        session.title = trimmed
        try? context.save()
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
                        // Totals are summed in kg; the axis shows
                        // the user's own unit, converted at
                        // display time.
                        BarMark(x: .value(unit == .lb ? "Volume lb" : "Volume kg",
                                          WeightUnit.display(fromKg: item.volume, unit: unit)),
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

// MARK: - Exercise progress

struct ExerciseProgressView: View {
    @Query(sort: \WorkoutSession.startDate, order: .reverse) private var sessions: [WorkoutSession]
    @ObservedObject private var entitlements = EntitlementManager.shared

    /// Same free window as History: the last 14 days, unless Pro.
    private var visibleSessions: [WorkoutSession] {
        guard !entitlements.isUnlocked(.unlimitedHistory) else { return sessions }
        let now = Date()
        return sessions.filter { ProGate.isWithinFreeHistory($0.startDate, now: now) }
    }

    private var exerciseNames: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in visibleSessions {
            for set in s.sortedSets where seen.insert(set.exerciseName).inserted {
                out.append(set.exerciseName)
            }
        }
        return out.sorted()
    }

    var body: some View {
        List {
            if exerciseNames.isEmpty {
                Text("No workouts yet. Log a workout and your progress will show here.")
                    .foregroundStyle(Color.ffTextSecondary)
            } else {
                Section("Exercises") {
                    ForEach(exerciseNames, id: \.self) { name in
                        NavigationLink {
                            ExerciseProgressDetailView(name: name, sessions: visibleSessions)
                        } label: {
                            Text(name)
                        }
                    }
                }
            }
        }
        .navigationTitle("Exercise progress")
    }
}

struct ExerciseProgressDetailView: View {
    let name: String
    let sessions: [WorkoutSession]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    private var unit: WeightUnit { profiles.first?.unit ?? .lb }

    private struct SessionSummary {
        let session: WorkoutSession
        let sets: [ExerciseSetEntry]
    }

    /// Sessions that included this exercise, newest first.
    private var history: [SessionSummary] {
        sessions.compactMap { s in
            let sets = s.sortedSets.filter { $0.exerciseName == name }
            return sets.isEmpty ? nil : SessionSummary(session: s, sets: sets)
        }
    }

    /// Heaviest set of each session, oldest first, for the chart.
    private var topWeights: [(date: Date, weightKg: Double)] {
        history.reversed().compactMap { item in
            guard let w = item.sets.compactMap(\.weightKg).max(), w > 0 else { return nil }
            return (date: item.session.startDate, weightKg: w)
        }
    }

    private var bestSet: ExerciseSetEntry? {
        history.flatMap(\.sets)
            .filter { ($0.weightKg ?? 0) > 0 }
            .max { ($0.weightKg ?? 0, $0.reps ?? 0) < ($1.weightKg ?? 0, $1.reps ?? 0) }
    }

    var body: some View {
        List {
            if let best = bestSet, let w = best.weightKg {
                Section("Heaviest set") {
                    HStack {
                        Text("\(weightText(w)) × \(best.reps ?? 0)")
                            .font(.ff(.headline))
                        Spacer()
                        if let date = best.session?.startDate {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    }
                }
            }
            if topWeights.count >= 2 {
                Section("Top set weight over time") {
                    Chart(topWeights, id: \.date) { point in
                        LineMark(x: .value("Date", point.date),
                                 y: .value("Weight", WeightUnit.display(fromKg: point.weightKg, unit: unit)))
                        PointMark(x: .value("Date", point.date),
                                  y: .value("Weight", WeightUnit.display(fromKg: point.weightKg, unit: unit)))
                    }
                    .foregroundStyle(Color.ffAccent)
                    .frame(height: 160)
                    .accessibilityLabel("Top set weight over time for \(name)")
                }
            }
            Section("Sessions") {
                ForEach(history, id: \.session.id) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.session.startDate.formatted(date: .abbreviated, time: .omitted))
                            .font(.ff(.callout, weight: .semibold))
                        Text(summary(item.sets))
                            .font(.ff(.footnote))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                }
            }
        }
        .navigationTitle(name)
    }

    private func summary(_ sets: [ExerciseSetEntry]) -> String {
        guard let top = sets.filter({ ($0.weightKg ?? 0) > 0 })
            .max(by: { ($0.weightKg ?? 0, $0.reps ?? 0) < ($1.weightKg ?? 0, $1.reps ?? 0) }) else {
            let most = sets.map { $0.reps ?? 0 }.max() ?? 0
            return "\(sets.count) sets · best \(most) reps, bodyweight"
        }
        return "\(sets.count) sets · top set \(weightText(top.weightKg ?? 0)) × \(top.reps ?? 0)"
    }

    private func weightText(_ kg: Double) -> String {
        "\(WeightUnit.display(fromKg: kg, unit: unit).ffRounded) \(unit == .lb ? "lb" : "kg")"
    }
}

// MARK: - Starter plan builder

enum PlanExperience: String, CaseIterable {
    case beginner, someExperience, experienced
    var displayName: String {
        switch self {
        case .beginner: return "New to lifting"
        case .someExperience: return "Some experience"
        case .experienced: return "Experienced"
        }
    }
    var maxExercises: Int {
        switch self {
        case .beginner: return 4
        case .someExperience: return 5
        case .experienced: return 6
        }
    }
    var compoundSets: Int {
        switch self {
        case .beginner, .someExperience: return 3
        case .experienced: return 4
        }
    }
    var accessorySets: Int {
        switch self {
        case .beginner: return 2
        case .someExperience, .experienced: return 3
        }
    }
}

enum PlanEquipment: String, CaseIterable {
    case fullGym, dumbbells, bodyweightOnly
    var displayName: String {
        switch self {
        case .fullGym: return "Full gym"
        case .dumbbells: return "Dumbbells"
        case .bodyweightOnly: return "Bodyweight only"
        }
    }
    /// Equipment values from the exercise database this choice can
    /// use; nil means everything in a full gym.
    var allowed: Set<String>? {
        switch self {
        case .fullGym: return nil
        case .dumbbells: return ["Dumbbell", "Bodyweight", "Band"]
        case .bodyweightOnly: return ["Bodyweight"]
        }
    }
}

/// How the week's training days are divided. Recommended picks the
/// split that trains each muscle about twice a week for the days
/// chosen; the others are the user's own choice.
enum PlanSplit: String, CaseIterable {
    case recommended, fullBody, upperLower, pushPullLegs, bodyPart
    var displayName: String {
        switch self {
        case .recommended: return "Recommended"
        case .fullBody: return "Full body"
        case .upperLower: return "Upper and lower"
        case .pushPullLegs: return "Push, pull, legs"
        case .bodyPart: return "Body part days"
        }
    }
    var detail: String {
        switch self {
        case .recommended: return "Best fit for your days per week"
        case .fullBody: return "Whole body every session"
        case .upperLower: return "Upper body one day, legs the next"
        case .pushPullLegs: return "Chest, shoulders, triceps. Back, biceps. Legs."
        case .bodyPart: return "Chest and triceps, back and biceps, legs, shoulders, arms, core"
        }
    }
    var allowedDays: ClosedRange<Int> {
        switch self {
        case .pushPullLegs, .bodyPart: return 3...6
        default: return 2...6
        }
    }
}

/// One meal's share of a day's nutrition plan.
struct PlanMealSplit: Identifiable {
    let meal: MealType
    let calories: Double
    let protein: Double
    var id: String { meal.rawValue }
}

/// A day's nutrition plan: the daily targets plus a simple split
/// of them across the day's meals. All of it comes from
/// NutritionMath, so the numbers are the same ones Today shows for
/// the same goal and pace.
struct DailyPlanNutrition {
    let calories: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let meals: [PlanMealSplit]

    /// Breakfast a quarter of the day, lunch just under a third,
    /// dinner a little over a third, snacks the rest — a plain
    /// split a person can actually follow. Each meal is rounded to
    /// a friendly number and dinner takes the rounding difference,
    /// so the meals add up to the daily totals exactly.
    static func split(calories: Double, protein: Double) -> [PlanMealSplit] {
        let shares: [(MealType, Double)] = [(.breakfast, 0.25), (.lunch, 0.30),
                                            (.dinner, 0.35), (.snack, 0.10)]
        let totalCal = calories.rounded()
        let totalPro = protein.rounded()
        var meals = shares.map { (meal, share) in
            PlanMealSplit(meal: meal,
                          calories: (totalCal * share / 5).rounded() * 5,
                          protein: (totalPro * share).rounded())
        }
        let calRemainder = totalCal - meals.reduce(0) { $0 + $1.calories }
        let proRemainder = totalPro - meals.reduce(0) { $0 + $1.protein }
        if let i = meals.firstIndex(where: { $0.meal == .dinner }) {
            meals[i] = PlanMealSplit(meal: .dinner,
                                     calories: meals[i].calories + calRemainder,
                                     protein: meals[i].protein + proRemainder)
        }
        return meals
    }
}

/// Builds starter training days from a goal. Each day is a list of
/// slots; a slot names the exercises to prefer, in order, and the
/// first one the user's equipment allows wins. If none of the named
/// exercises fit, any strength exercise from the same muscle group
/// that fits the equipment is used instead.
enum PlanBuilder {
    struct Slot {
        let group: String
        let compound: Bool
        let preferred: [String]
    }

    struct Day {
        let name: String
        let slots: [Slot]
    }

    static func build(goal: GoalType, daysPerWeek: Int,
                      split: PlanSplit = .recommended,
                      experience: PlanExperience,
                      equipment: PlanEquipment) -> [(name: String, exercises: [TemplateExercise])] {
        let db = ExerciseDatabase.shared.all
        let allowed = equipment.allowed
        func resolve(_ slot: Slot, used: Set<String>) -> ExerciseInfo? {
            for name in slot.preferred {
                if let info = db.first(where: { $0.name == name }),
                   !used.contains(info.name),
                   allowed?.contains(info.equipment) ?? true {
                    return info
                }
            }
            return db.first { info in
                info.muscleGroup == slot.group && info.kind == "strength"
                    && !used.contains(info.name)
                    && (allowed?.contains(info.equipment) ?? true)
            }
        }
        return days(split: split, daysPerWeek: daysPerWeek).map { day in
            var used = Set<String>()
            var exercises: [TemplateExercise] = []
            for slot in day.slots.prefix(experience.maxExercises) {
                guard let info = resolve(slot, used: used) else { continue }
                used.insert(info.name)
                let setCount = slot.compound ? experience.compoundSets : experience.accessorySets
                exercises.append(TemplateExercise(
                    name: info.name, muscleGroup: info.muscleGroup,
                    sets: Array(repeating: TemplateSet(reps: reps(goal: goal, compound: slot.compound)),
                                count: setCount)))
            }
            return (name: day.name, exercises: exercises)
        }
    }

    /// Rep targets per goal. Muscle grows across a wide rep range
    /// when sets are taken close to failure; heavier compound work
    /// favors strength. Losing fat keeps the same heavy loading as
    /// the other goals: in a deficit, the training stimulus is what
    /// keeps muscle, so it is not lightened (Docs/GOAL-SCIENCE.md).
    static func reps(goal: GoalType, compound: Bool) -> Int {
        switch (goal, compound) {
        case (.gain, true): return 6
        case (.gain, false): return 10
        default: return compound ? 8 : 12
        }
    }

    /// How to progress the plan, shown with it: progressive
    /// overload, in plain words.
    static func progressionNote(goal: GoalType) -> String {
        let base = "Each exercise has a rep target. Stop each set with one to three reps left in the tank. When you reach the target on every set, add the smallest weight step next time."
        switch goal {
        case .lose:
            return base + " Keep the weights heavy while you eat less: lifting is what tells your body to keep its muscle."
        case .gain:
            return base + " Steady added weight over the weeks is what turns the extra food into muscle."
        case .recomp:
            return base + " Recomposition depends on this steady progress plus high protein."
        case .maintain:
            return base
        }
    }

    /// The eating half of a plan, from the same target math the
    /// rest of the app uses: Mifflin-St Jeor burn, then the goal
    /// shift at the plan's pace. `rateMagnitude` is kg per week,
    /// unsigned; NutritionMath applies the direction from the goal.
    static func nutrition(sex: SexType, age: Int, heightCm: Double,
                          activity: ActivityLevel, weightKg: Double,
                          goal: GoalType, rateMagnitude: Double) -> DailyPlanNutrition {
        let bmr = NutritionMath.bmr(sex: sex, weightKg: weightKg,
                                    heightCm: heightCm, age: age)
        let tdee = NutritionMath.tdee(bmr: bmr, level: activity)
        let t = NutritionMath.dailyTargets(tdee: tdee, goal: goal,
                                           rateKgPerWeek: rateMagnitude,
                                           weightKg: weightKg,
                                           sex: sex, heightCm: heightCm)
        return DailyPlanNutrition(calories: t.calories, protein: t.protein,
                                  carbs: t.carbs, fat: t.fat,
                                  meals: DailyPlanNutrition.split(calories: t.calories,
                                                                  protein: t.protein))
    }

    static func days(split: PlanSplit, daysPerWeek: Int) -> [Day] {
        let n = min(max(daysPerWeek, split.allowedDays.lowerBound), split.allowedDays.upperBound)
        func cycle(_ make: [(Int) -> Day]) -> [Day] {
            (0..<n).map { i in make[i % make.count](i / make.count) }
        }
        switch split {
        case .recommended:
            return days(daysPerWeek: n)
        case .fullBody:
            return (0..<n).map { fullBody(variant: $0 % 3, round: $0 / 3) }
        case .upperLower:
            return cycle([{ PlanBuilder.upper(variant: $0) }, { PlanBuilder.lower(variant: $0) }])
        case .pushPullLegs:
            if n == 4 { return [push(variant: 0), pull(variant: 0), legs(variant: 0), upper(variant: 0)] }
            if n == 5 { return days(daysPerWeek: 5) }
            return cycle([{ PlanBuilder.push(variant: $0) }, { PlanBuilder.pull(variant: $0) }, { PlanBuilder.legs(variant: $0) }])
        case .bodyPart:
            let week: [Day] = [chestTriceps(), backBiceps(), legs(variant: 0),
                               shouldersCore(), arms(), core()]
            switch n {
            case 3: return Array(week.prefix(3))
            case 4: return Array(week.prefix(4))
            case 5: return Array(week.prefix(5))
            default: return week
            }
        }
    }

    static func days(daysPerWeek: Int) -> [Day] {
        switch daysPerWeek {
        case 2:
            return [fullBody(variant: 0), fullBody(variant: 1)]
        case 4:
            return [upper(variant: 0), lower(variant: 0), upper(variant: 1), lower(variant: 1)]
        case 5:
            return [push(variant: 0), pull(variant: 0), legs(variant: 0),
                    upper(variant: 0), lower(variant: 0)]
        case 6:
            return [push(variant: 0), pull(variant: 0), legs(variant: 0),
                    push(variant: 1), pull(variant: 1), legs(variant: 1)]
        default:
            // Three days: full body each day, so every muscle is
            // trained about three times a week instead of once
            // (a push, pull, legs split hits each muscle once at
            // three days, the least effective weekly frequency).
            return [fullBody(variant: 0), fullBody(variant: 1), fullBody(variant: 2)]
        }
    }

    private static func push(variant: Int) -> Day {
        Day(name: variant == 0 ? "Push" : "Push B", slots: [
            Slot(group: "Chest", compound: true, preferred: variant == 0
                 ? ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Push Up"]
                 : ["Incline Barbell Bench Press", "Incline Dumbbell Bench Press", "Dumbbell Bench Press", "Push Up"]),
            Slot(group: "Chest", compound: false, preferred: variant == 0
                 ? ["Cable Fly", "Dumbbell Fly", "Pec Deck Fly", "Incline Dumbbell Bench Press"]
                 : ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Push Up"]),
            Slot(group: "Shoulders", compound: true,
                 preferred: ["Barbell Overhead Press", "Dumbbell Shoulder Press", "Pike Push Up"]),
            Slot(group: "Shoulders", compound: false,
                 preferred: ["Lateral Raise", "Cable Lateral Raise", "Machine Lateral Raise"]),
            Slot(group: "Triceps", compound: false,
                 preferred: ["Tricep Pushdown", "Dumbbell Overhead Extension", "Bench Dip", "Tricep Dip"]),
            Slot(group: "Core", compound: false, preferred: ["Crunch", "Dead Bug"]),
        ])
    }

    private static func pull(variant: Int) -> Day {
        Day(name: variant == 0 ? "Pull" : "Pull B", slots: [
            Slot(group: "Back", compound: true, preferred: variant == 0
                 ? ["Deadlift", "Barbell Bent Over Row", "Dumbbell Row", "Seated Cable Row"]
                 : ["Pull Up", "Lat Pulldown", "Assisted Pull Up", "Dumbbell Row"]),
            Slot(group: "Back", compound: false,
                 preferred: ["Seated Cable Row", "Barbell Bent Over Row", "Dumbbell Row", "Machine Row"]),
            Slot(group: "Back", compound: false,
                 preferred: ["Lat Pulldown", "Pull Up", "Straight Arm Pulldown"]),
            Slot(group: "Shoulders", compound: false,
                 preferred: ["Face Pull", "Cable Rear Delt Fly", "Rear Delt Fly"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Barbell Curl", "Dumbbell Curl", "Hammer Curl", "Cable Curl"]),
            Slot(group: "Core", compound: false, preferred: ["Crunch", "Dead Bug"]),
        ])
    }

    private static func legs(variant: Int) -> Day {
        Day(name: variant == 0 ? "Legs" : "Legs B", slots: [
            Slot(group: "Quadriceps", compound: true, preferred: variant == 0
                 ? ["Barbell Back Squat", "Leg Press", "Dumbbell Goblet Squat", "Bodyweight Squat"]
                 : ["Leg Press", "Barbell Back Squat", "Hack Squat", "Dumbbell Goblet Squat", "Bodyweight Squat"]),
            Slot(group: "Hamstrings", compound: true,
                 preferred: ["Romanian Deadlift", "Dumbbell Romanian Deadlift", "Deadlift"]),
            Slot(group: "Quadriceps", compound: false,
                 preferred: ["Leg Extension", "Walking Lunge", "Bulgarian Split Squat"]),
            Slot(group: "Hamstrings", compound: false,
                 preferred: ["Seated Leg Curl", "Lying Leg Curl", "Band Leg Curl", "Sliding Leg Curl"]),
            Slot(group: "Glutes", compound: false,
                 preferred: ["Barbell Hip Thrust", "Dumbbell Hip Thrust", "Kettlebell Swing", "Glute Bridge"]),
            Slot(group: "Calves", compound: false,
                 preferred: ["Standing Calf Raise", "Seated Calf Raise", "Dumbbell Calf Raise", "Bodyweight Calf Raise"]),
        ])
    }

    private static func upper(variant: Int) -> Day {
        Day(name: variant == 0 ? "Upper Body" : "Upper Body B", slots: [
            Slot(group: "Chest", compound: true, preferred: variant == 0
                 ? ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Push Up"]
                 : ["Incline Barbell Bench Press", "Incline Dumbbell Bench Press", "Dumbbell Bench Press", "Push Up"]),
            Slot(group: "Back", compound: true,
                 preferred: ["Seated Cable Row", "Barbell Bent Over Row", "Dumbbell Row", "Machine Row"]),
            Slot(group: "Shoulders", compound: false,
                 preferred: ["Barbell Overhead Press", "Dumbbell Shoulder Press", "Pike Push Up"]),
            Slot(group: "Back", compound: false,
                 preferred: ["Lat Pulldown", "Pull Up", "Assisted Pull Up"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Barbell Curl", "Dumbbell Curl", "Hammer Curl", "Cable Curl"]),
            Slot(group: "Triceps", compound: false,
                 preferred: ["Tricep Pushdown", "Dumbbell Overhead Extension", "Bench Dip", "Tricep Dip"]),
        ])
    }

    private static func lower(variant: Int) -> Day {
        let base = legs(variant: variant)
        return Day(name: variant == 0 ? "Lower Body" : "Lower Body B", slots: base.slots)
    }

    /// A full body day; a second round in the same week (four or
    /// more full body days) is the same day under its own name.
    private static func fullBody(variant: Int, round: Int) -> Day {
        let day = fullBody(variant: variant)
        return round == 0 ? day : Day(name: day.name + " 2", slots: day.slots)
    }

    private static func chestTriceps() -> Day {
        Day(name: "Chest and Triceps", slots: [
            Slot(group: "Chest", compound: true,
                 preferred: ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Push Up"]),
            Slot(group: "Chest", compound: true,
                 preferred: ["Incline Dumbbell Bench Press", "Incline Barbell Bench Press", "Dumbbell Bench Press", "Push Up"]),
            Slot(group: "Chest", compound: false,
                 preferred: ["Cable Fly", "Dumbbell Fly", "Pec Deck Fly"]),
            Slot(group: "Triceps", compound: false,
                 preferred: ["Tricep Pushdown", "Rope Pushdown", "Band Pushdown", "Diamond Push Up"]),
            Slot(group: "Triceps", compound: false,
                 preferred: ["Overhead Cable Extension", "Dumbbell Overhead Extension", "Bench Dip", "Tricep Dip"]),
            Slot(group: "Triceps", compound: false,
                 preferred: ["EZ Bar Skull Crusher", "Dumbbell Skull Crusher", "Tricep Kickback", "Bodyweight Tricep Extension"]),
        ])
    }

    private static func backBiceps() -> Day {
        Day(name: "Back and Biceps", slots: [
            Slot(group: "Back", compound: true,
                 preferred: ["Pull Up", "Lat Pulldown", "Assisted Pull Up", "Dumbbell Row"]),
            Slot(group: "Back", compound: true,
                 preferred: ["Barbell Bent Over Row", "Seated Cable Row", "Dumbbell Row", "Machine Row"]),
            Slot(group: "Back", compound: false,
                 preferred: ["Straight Arm Pulldown", "Seated Cable Row", "Dumbbell Row"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Barbell Curl", "Dumbbell Curl", "Band Curl"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Hammer Curl", "Cable Hammer Curl", "Band Hammer Curl"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Incline Dumbbell Curl", "Preacher Curl", "Cable Curl", "Concentration Curl"]),
        ])
    }

    private static func shouldersCore() -> Day {
        Day(name: "Shoulders and Core", slots: [
            Slot(group: "Shoulders", compound: true,
                 preferred: ["Barbell Overhead Press", "Dumbbell Shoulder Press", "Machine Shoulder Press", "Pike Push Up"]),
            Slot(group: "Shoulders", compound: false,
                 preferred: ["Lateral Raise", "Cable Lateral Raise", "Band Lateral Raise"]),
            Slot(group: "Shoulders", compound: false,
                 preferred: ["Face Pull", "Rear Delt Fly", "Band Face Pull", "Reverse Pec Deck"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Cable Crunch", "Hanging Knee Raise", "Crunch"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Plank", "Dead Bug"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Pallof Press", "Band Pallof Press", "Side Plank"]),
        ])
    }

    private static func arms() -> Day {
        Day(name: "Arms", slots: [
            Slot(group: "Biceps", compound: false,
                 preferred: ["EZ Bar Curl", "Barbell Curl", "Dumbbell Curl", "Band Curl"]),
            Slot(group: "Triceps", compound: true,
                 preferred: ["Close Grip Bench Press", "Tricep Dip", "Diamond Push Up"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Hammer Curl", "Cable Hammer Curl", "Band Hammer Curl"]),
            Slot(group: "Triceps", compound: false,
                 preferred: ["Rope Pushdown", "Tricep Pushdown", "Band Pushdown"]),
            Slot(group: "Forearms", compound: false,
                 preferred: ["Farmers Carry", "Dumbbell Wrist Curl", "Dead Hang"]),
            Slot(group: "Biceps", compound: false,
                 preferred: ["Preacher Curl", "Concentration Curl", "Cable Curl"]),
        ])
    }

    private static func core() -> Day {
        Day(name: "Core", slots: [
            Slot(group: "Core", compound: false,
                 preferred: ["Hanging Leg Raise", "Captain Chair Leg Raise", "Lying Leg Raise"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Cable Crunch", "Machine Crunch", "Crunch"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Ab Wheel Rollout", "Plank", "Hollow Hold"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Pallof Press", "Woodchopper", "Band Pallof Press", "Side Plank"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Dead Bug", "Bird Dog"]),
            Slot(group: "Core", compound: false,
                 preferred: ["Dumbbell Russian Twist", "Bicycle Crunch"]),
        ])
    }

    private static func fullBody(variant: Int) -> Day {
        if variant == 0 {
            return Day(name: "Full Body A", slots: [
                Slot(group: "Quadriceps", compound: true,
                     preferred: ["Barbell Back Squat", "Leg Press", "Dumbbell Goblet Squat", "Bodyweight Squat"]),
                Slot(group: "Chest", compound: true,
                     preferred: ["Barbell Bench Press", "Dumbbell Bench Press", "Machine Chest Press", "Push Up"]),
                Slot(group: "Back", compound: false,
                     preferred: ["Seated Cable Row", "Barbell Bent Over Row", "Dumbbell Row"]),
                Slot(group: "Hamstrings", compound: false,
                     preferred: ["Romanian Deadlift", "Dumbbell Romanian Deadlift", "Glute Bridge"]),
                Slot(group: "Core", compound: false, preferred: ["Crunch", "Dead Bug", "Plank"]),
            ])
        }
        if variant == 2 {
            return Day(name: "Full Body C", slots: [
                Slot(group: "Quadriceps", compound: true,
                     preferred: ["Leg Press", "Barbell Back Squat", "Dumbbell Goblet Squat", "Bodyweight Squat"]),
                Slot(group: "Chest", compound: true,
                     preferred: ["Incline Dumbbell Bench Press", "Incline Barbell Bench Press", "Dumbbell Bench Press", "Push Up"]),
                Slot(group: "Back", compound: false,
                     preferred: ["Dumbbell Row", "Seated Cable Row", "Lat Pulldown"]),
                Slot(group: "Hamstrings", compound: false,
                     preferred: ["Lying Leg Curl", "Seated Leg Curl", "Glute Bridge", "Dumbbell Romanian Deadlift"]),
                Slot(group: "Shoulders", compound: false,
                     preferred: ["Lateral Raise", "Cable Lateral Raise", "Machine Lateral Raise"]),
            ])
        }
        return Day(name: "Full Body B", slots: [
            Slot(group: "Hamstrings", compound: true,
                 preferred: ["Deadlift", "Romanian Deadlift", "Dumbbell Romanian Deadlift"]),
            Slot(group: "Shoulders", compound: true,
                 preferred: ["Barbell Overhead Press", "Dumbbell Shoulder Press", "Pike Push Up"]),
            Slot(group: "Back", compound: false,
                 preferred: ["Lat Pulldown", "Pull Up", "Assisted Pull Up"]),
            Slot(group: "Quadriceps", compound: false,
                 preferred: ["Walking Lunge", "Bulgarian Split Squat", "Leg Extension"]),
            Slot(group: "Core", compound: false, preferred: ["Crunch", "Dead Bug", "Plank"]),
        ])
    }
}

struct PlanBuilderView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @Query(sort: \WeightEntry.date, order: .reverse) private var weights: [WeightEntry]
    @Query private var existingTemplates: [WorkoutTemplate]
    @State private var goal: GoalType = .maintain
    @State private var daysPerWeek = 3
    @State private var split: PlanSplit = .recommended
    @State private var confirmDiscard = false
    /// The prefilled target, so Cancel can tell typed from default.
    @State private var prefilledTarget = ""
    @State private var experience: PlanExperience = .someExperience
    @State private var equipment: PlanEquipment = .fullGym
    @State private var didPrefillGoal = false
    /// The target as typed: an amount in the user's own unit, and
    /// the weeks to reach it in. Kept as text so the number can be
    /// typed exactly, and never overwritten once typed.
    @State private var targetAmountText = ""
    @State private var targetWeeks = 4
    /// Amount entry field width; scales with Dynamic Type (A29) so
    /// digits never clip at large text sizes.
    @ScaledMetric(relativeTo: .body) private var amountFieldWidth: CGFloat = 90

    private var plan: [(name: String, exercises: [TemplateExercise])] {
        PlanBuilder.build(goal: goal, daysPerWeek: daysPerWeek, split: split,
                          experience: experience, equipment: equipment)
    }

    private var unit: WeightUnit { profiles.first?.unit ?? .lb }
    private var unitName: String { unit == .lb ? "lb" : "kg" }

    /// The weight the nutrition math runs on: the latest logged
    /// weight, else the Health snapshot, else the same fallback
    /// Today uses.
    private var currentWeightKg: Double {
        weights.first?.weightKg ?? appState.health.snapshot.weightKg ?? 80
    }

    /// The fastest pace this plan may use for the goal at the
    /// user's weight: about 1% of body weight a week to lose, half
    /// a percent to gain (NutritionMath, Docs/GOAL-SCIENCE.md).
    private var maxPace: Double {
        NutritionMath.maxRateKgPerWeek(goal: goal, weightKg: currentWeightKg)
    }

    /// The typed target worked out as a weekly pace. `raw` is the
    /// pace the typed amount and timeframe ask for; `rate` is that
    /// pace clamped to 0.1 kg per week up to `maxPace`, the pace
    /// the plan is actually built at. Nil when no usable target is
    /// typed (or the goal has no target).
    private var target: (amountKg: Double, raw: Double, rate: Double)? {
        guard goal == .lose || goal == .gain,
              let amount = Double(targetAmountText), amount > 0, targetWeeks > 0
        else { return nil }
        let amountKg = WeightUnit.kg(from: amount, unit: unit)
        let raw = amountKg / Double(targetWeeks)
        return (amountKg, raw, min(maxPace, max(0.1, raw)))
    }

    /// The pace the plan is built at, as an unsigned kg per week:
    /// the clamped target pace when a target is typed, else the
    /// pace already on the profile for this goal, else the pace
    /// onboarding starts from. Zero for maintain and recomp, whose
    /// targets do not shift with a pace.
    private var planRate: Double {
        if let target { return target.rate }
        guard goal == .lose || goal == .gain else { return 0 }
        if let p = profiles.first, p.goal == goal, abs(p.rateKgPerWeek) > 0 {
            return min(maxPace, max(0.1, abs(p.rateKgPerWeek)))
        }
        return min(maxPace, goal == .lose ? 0.5 : 0.25)
    }

    /// The date the target lands on at the pace the plan uses.
    private var projectedDate: Date? {
        guard let target, target.rate > 0 else { return nil }
        let weeks = target.amountKg / target.rate
        return Date().addingTimeInterval(weeks * 7 * 24 * 60 * 60)
    }

    /// The pace and target date in plain words, including when
    /// the typed pace had to be clamped to the allowed range.
    private var paceText: String? {
        guard let target, let date = projectedDate else { return nil }
        let amount = "\(amountString(WeightUnit.display(fromKg: target.amountKg, unit: unit))) \(unitName)"
        let weeksWord = targetWeeks == 1 ? "week" : "weeks"
        let dateText = date.formatted(date: .abbreviated, time: .omitted)
        let verb = goal == .lose ? "Losing" : "Gaining"
        if target.raw > maxPace {
            let share = goal == .lose ? "1 percent" : "half a percent"
            return "\(verb) \(amount) in \(targetWeeks) \(weeksWord) is faster than a pace that protects muscle. FuelForm uses about \(rateString(maxPace)) a week, roughly \(share) of your body weight. At that pace you would reach \(amount) around \(dateText)."
        }
        if target.raw < 0.1 {
            return "\(verb) \(amount) in \(targetWeeks) \(weeksWord) is slower than the slowest pace FuelForm uses, about \(rateString(0.1)) a week. At that pace you would reach \(amount) around \(dateText)."
        }
        return "That is about \(rateString(target.rate)) a week. You would reach \(amount) around \(dateText)."
    }

    private var nutrition: DailyPlanNutrition {
        let p = profiles.first
        return PlanBuilder.nutrition(
            sex: p?.sex ?? .male, age: p?.age ?? 30,
            heightCm: p?.heightCm ?? 178, activity: p?.activity ?? .moderate,
            weightKg: currentWeightKg, goal: goal, rateMagnitude: planRate)
    }

    private func rateString(_ kgPerWeek: Double) -> String {
        "\(WeightUnit.display(fromKg: kgPerWeek, unit: unit).ffOneDecimal) \(unitName)"
    }

    /// Whole numbers without a trailing .0, otherwise one decimal.
    private func amountString(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))" : value.ffOneDecimal
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Your goal") {
                    Picker("Goal", selection: $goal) {
                        ForEach(GoalType.allCases, id: \.self) { g in
                            Text(g.displayName).tag(g)
                        }
                    }
                }
                if goal == .lose || goal == .gain {
                    Section("Your target") {
                        HStack {
                            Text("Amount to \(goal == .lose ? "lose" : "gain")")
                            Spacer()
                            TextField("Amount", text: $targetAmountText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: amountFieldWidth)
                                .accessibilityLabel("Amount to \(goal == .lose ? "lose" : "gain"), in \(unit == .lb ? "pounds" : "kilograms")")
                            Text(unitName)
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                        Stepper(value: $targetWeeks, in: 1...52) {
                            Text("In \(targetWeeks) \(targetWeeks == 1 ? "week" : "weeks")")
                        }
                    }
                }
                Section("Schedule") {
                    Stepper(value: $daysPerWeek, in: split.allowedDays) {
                        Text("\(daysPerWeek) days per week")
                    }
                }
                Section {
                    Picker("Split", selection: $split) {
                        ForEach(PlanSplit.allCases, id: \.self) { option in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.displayName)
                                Text(option.detail)
                                    .font(.ff(.footnote))
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                            .tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .onChange(of: split) { _, new in
                        daysPerWeek = min(max(daysPerWeek, new.allowedDays.lowerBound),
                                          new.allowedDays.upperBound)
                    }
                } header: {
                    Text("How to split your week")
                } footer: {
                    Text("Tap a training day below to see its exercises.")
                }
                Section("Experience") {
                    Picker("Experience", selection: $experience) {
                        ForEach(PlanExperience.allCases, id: \.self) { e in
                            Text(e.displayName).tag(e)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Equipment") {
                    Picker("Equipment", selection: $equipment) {
                        ForEach(PlanEquipment.allCases, id: \.self) { e in
                            Text(e.displayName).tag(e)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    if let paceText {
                        Text(paceText)
                            .font(.ff(.subheadline))
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    Text("Training days")
                        .font(.ff(.headline))
                    ForEach(Array(plan.enumerated()), id: \.offset) { _, day in
                        DisclosureGroup {
                            ForEach(Array(day.exercises.enumerated()), id: \.offset) { _, ex in
                                HStack {
                                    Text(ex.name)
                                    Spacer()
                                    Text("\(ex.sets.count) × \(ex.sets.first?.reps ?? 0)")
                                        .foregroundStyle(Color.ffTextSecondary)
                                }
                                .font(.ff(.subheadline))
                            }
                        } label: {
                            HStack {
                                Text(day.name)
                                Spacer()
                                Text("\(day.exercises.count) exercises")
                                    .foregroundStyle(Color.ffTextSecondary)
                            }
                        }
                    }
                    Text("Eating")
                        .font(.ff(.headline))
                    HStack {
                        Text("Daily target")
                        Spacer()
                        Text("\(nutrition.calories.ffRounded) kcal · \(nutrition.protein.ffRounded) g protein")
                            .foregroundStyle(Color.ffTextSecondary)
                    }
                    ForEach(nutrition.meals) { m in
                        HStack {
                            Text(m.meal.displayName)
                            Spacer()
                            Text("about \(m.calories.ffRounded) kcal · \(m.protein.ffRounded) g protein")
                                .foregroundStyle(Color.ffTextSecondary)
                        }
                    }
                    Text(PlanBuilder.progressionNote(goal: goal))
                        .font(.ff(.footnote))
                        .foregroundStyle(Color.ffTextSecondary)
                } header: {
                    Text("Your plan")
                } footer: {
                    Text("Creating the plan adds the training days as templates in your Workouts list, with weights left blank so you can fill in your own starting weights. It also sets your goal and pace, and the daily calorie and protein targets above become the targets Today uses, replacing any custom targets you set before. You can change any of it later in Profile.")
                }
                Section {
                    FFPrimaryButton(title: "Create plan") { create() }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Build a plan for you")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if targetTyped { confirmDiscard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog("Discard this plan?", isPresented: $confirmDiscard) {
                Button("Discard plan", role: .destructive) { dismiss() }
                Button("Keep editing") {}
            } message: {
                Text("The target you typed will be lost.")
            }
            .interactiveDismissDisabled(targetTyped)
            .onAppear {
                if !didPrefillGoal {
                    didPrefillGoal = true
                    if let g = profiles.first?.goal { goal = g }
                }
                // A sensible starting target, filled in only
                // while the field is empty — anything typed is
                // never overwritten.
                if targetAmountText.isEmpty {
                    targetAmountText = unit == .lb ? "10" : "5"
                    prefilledTarget = targetAmountText
                }
            }
        }
        // Cancel and the Goal picker's value take the tint; keep
        // it the primary text color so neither renders as green
        // text on a light backing in light mode (owner's contrast
        // rule, Dec 6, 2026).
        .tint(Color.ffTextPrimary)
    }

    private var targetTyped: Bool {
        !targetAmountText.isEmpty && targetAmountText != prefilledTarget
    }

    private func create() {
        let now = Date()
        for (index, day) in plan.enumerated() where !day.exercises.isEmpty {
            // Creating the same plan twice must not stack duplicate
            // templates: a day that already exists unchanged is kept.
            let name = "Plan: \(day.name)"
            if existingTemplates.contains(where: { $0.name == name && $0.exercises == day.exercises }) {
                continue
            }
            let t = WorkoutTemplate()
            t.name = "Plan: \(day.name)"
            t.exercises = day.exercises
            // Templates sort by creation date; stagger by a second
            // so the plan days stay in order in the list.
            t.createdAt = now.addingTimeInterval(Double(index))
            context.insert(t)
        }
        // The eating half of the plan lives on the profile: the
        // goal and pace are what Today's target math reads, so the
        // daily calorie and protein numbers in the preview become
        // the numbers Today shows, and reopening this builder shows
        // the same plan again. Any custom calorie or protein
        // target set before is cleared, so the plan's targets are
        // the ones in use. The pace is stored the way onboarding
        // stores it: negative for losing, positive for gaining,
        // zero for maintain and recomp.
        if let profile = profiles.first {
            profile.goalRaw = goal.rawValue
            profile.rateKgPerWeek = goal == .lose ? -planRate
                : (goal == .gain ? planRate : 0)
            profile.calorieTargetOverride = nil
            profile.proteinTargetOverride = nil
        }
        try? context.save()
        Haptics.success()
        dismiss()
    }
}

/// What the Workouts add (+) sheet can start.
enum WorkoutAddChoice {
    case empty
    case repeatLast(WorkoutSession)
    case template(WorkoutTemplate)
    case plan
}

/// The Workouts tab's add (+) sheet: only ways to train. It never
/// offers food.
struct WorkoutAddSheet: View {
    let lastSession: WorkoutSession?
    let templates: [WorkoutTemplate]
    let onChoose: (WorkoutAddChoice) -> Void
    @Environment(\.dismiss) private var dismiss

    init(lastSession: WorkoutSession?, templates: [WorkoutTemplate],
         onChoose: @escaping (WorkoutAddChoice) -> Void) {
        self.lastSession = lastSession
        self.templates = templates
        self.onChoose = onChoose
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Start") {
                    Button("Start empty workout") { onChoose(.empty) }
                    if let lastSession {
                        Button("Repeat last workout") { onChoose(.repeatLast(lastSession)) }
                    }
                }
                if !templates.isEmpty {
                    Section("From a template") {
                        ForEach(templates, id: \.id) { t in
                            Button(t.name) { onChoose(.template(t)) }
                        }
                    }
                }
                Section("Plan") {
                    Button("Build a plan for you") { onChoose(.plan) }
                }
            }
            .navigationTitle("Add workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        // Primary text color for the rows and Close, so nothing
        // renders as green text on a light backing in light mode
        // (owner's contrast rule).
        .tint(Color.ffTextPrimary)
    }
}
