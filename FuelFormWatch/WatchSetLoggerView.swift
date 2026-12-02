import SwiftUI
import WatchKit

/// Log strength sets during a live workout: pick an exercise, dial the
/// weight in with the Digital Crown, set reps, and log the set.
struct WatchSetLoggerView: View {

    @EnvironmentObject private var liveWorkoutManager: LiveWorkoutManager

    static let lime = Color(red: 0.639, green: 0.902, blue: 0.212)

    static let exercises: [String] = [
        "Bench Press",
        "Squat",
        "Deadlift",
        "Overhead Press",
        "Barbell Row",
        "Pull-Up",
        "Bicep Curl",
        "Tricep Extension",
        "Leg Press",
        "Custom"
    ]

    @State private var selectedExercise: String = "Bench Press"
    @State private var customExercise: String = ""
    @State private var weightKg: Double = 60
    @State private var reps: Int = 8
    @FocusState private var isCrownFocused: Bool

    private var effectiveExercise: String {
        if selectedExercise == "Custom" {
            let trimmed = customExercise.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Custom" : trimmed
        }
        return selectedExercise
    }

    var body: some View {
        List {
            exerciseSection
            weightSection
            repsSection
            logSection
            loggedSetsSection
        }
        .navigationTitle("Log Set")
    }

    // MARK: - Sections

    private var exerciseSection: some View {
        Section("Exercise") {
            Picker("Exercise", selection: $selectedExercise) {
                ForEach(Self.exercises, id: \.self) { exercise in
                    Text(exercise).tag(exercise)
                }
            }
            if selectedExercise == "Custom" {
                TextField("Exercise name", text: $customExercise)
            }
        }
    }

    private var weightSection: some View {
        Section("Weight") {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(weightText)
                        .font(.title3)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    Text("kg")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("Turn the crown to adjust")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .focusable(true)
            .focused($isCrownFocused)
            .digitalCrownRotation($weightKg,
                                  from: 0,
                                  through: 300,
                                  by: 0.5,
                                  sensitivity: .medium,
                                  isContinuous: false,
                                  isHapticFeedbackEnabled: true)
            .onAppear {
                isCrownFocused = true
            }
        }
    }

    private var repsSection: some View {
        Section("Reps") {
            Stepper(value: $reps, in: 1...100) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(reps)")
                        .font(.title3)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    Text("reps")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var logSection: some View {
        Section {
            Button {
                liveWorkoutManager.logSet(exercise: effectiveExercise,
                                          reps: reps,
                                          weightKg: weightKg)
                WKInterfaceDevice.current().play(.success)
            } label: {
                Text("Log Set")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(Self.lime)
            .foregroundStyle(.black)
        }
    }

    private var loggedSetsSection: some View {
        Section("This session") {
            if liveWorkoutManager.loggedSets.isEmpty {
                Text("No sets yet")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(liveWorkoutManager.loggedSets.enumerated()), id: \.element.id) { index, set in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Set \(index + 1) · \(set.exercise)")
                            .font(.footnote)
                            .fontWeight(.semibold)
                        Text("\(set.reps) reps · \(weightText(for: set.weightKg)) kg")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .onDelete { offsets in
                    // Swipe a logged set to remove it (calls the
                    // manager's removeSet, which had no UI before).
                    let sets = liveWorkoutManager.loggedSets
                    for offset in offsets where sets.indices.contains(offset) {
                        liveWorkoutManager.removeSet(id: sets[offset].id)
                    }
                }
            }
        }
    }

    // MARK: - Formatting

    private var weightText: String {
        weightText(for: weightKg)
    }

    private func weightText(for value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(value))"
        }
        return String(format: "%.1f", value)
    }
}
