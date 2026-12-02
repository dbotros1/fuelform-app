import SwiftUI
import HealthKit

/// One tappable workout type on the home screen.
struct WatchWorkoutTypeOption: Identifiable {
    let id = UUID()
    let name: String
    let kind: String
    let activity: HKWorkoutActivityType
    let systemImage: String
}

/// Home screen: today's calories and protein left, a big start button,
/// and the list of workout types.
struct WatchHomeView: View {

    @EnvironmentObject private var connectivityManager: WatchConnectivityManager
    @EnvironmentObject private var liveWorkoutManager: LiveWorkoutManager

    @State private var isShowingWorkout = false
    @State private var isShowingTypes = true

    static let lime = Color(red: 0.639, green: 0.902, blue: 0.212)

    private let workoutTypes: [WatchWorkoutTypeOption] = [
        WatchWorkoutTypeOption(name: "Strength", kind: "strength", activity: .traditionalStrengthTraining, systemImage: "dumbbell.fill"),
        WatchWorkoutTypeOption(name: "Running", kind: "running", activity: .running, systemImage: "figure.run"),
        WatchWorkoutTypeOption(name: "Cycling", kind: "cycling", activity: .cycling, systemImage: "figure.outdoor.cycle"),
        WatchWorkoutTypeOption(name: "Walking", kind: "walking", activity: .walking, systemImage: "figure.walk"),
        WatchWorkoutTypeOption(name: "Swimming", kind: "swimming", activity: .swimming, systemImage: "figure.pool.swim"),
        WatchWorkoutTypeOption(name: "Other", kind: "other", activity: .other, systemImage: "figure.mixed.cardio")
    ]

    var body: some View {
        NavigationStack {
            List {
                summarySection
                startSection
                if isShowingTypes {
                    typesSection
                }
            }
            .navigationTitle("FuelForm")
            .fullScreenCover(isPresented: $isShowingWorkout) {
                WatchWorkoutView()
                    .environmentObject(liveWorkoutManager)
                    .environmentObject(connectivityManager)
            }
        }
    }

    // MARK: - Sections

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(formatted(connectivityManager.caloriesLeft))
                        .font(.title2)
                        .fontWeight(.bold)
                        .foregroundStyle(Self.lime)
                    Text("kcal left")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(formatted(connectivityManager.proteinLeft))
                        .font(.headline)
                        .fontWeight(.semibold)
                    Text("g protein left")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let caloriesGoal = connectivityManager.caloriesGoal,
                   let proteinGoal = connectivityManager.proteinGoal {
                    Text("Goals: \(Int(caloriesGoal.rounded())) kcal · \(Int(proteinGoal.rounded())) g")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var startSection: some View {
        Section {
            if liveWorkoutManager.isRunning {
                Button {
                    isShowingWorkout = true
                } label: {
                    Text("Workout in progress")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Self.lime)
                .foregroundStyle(.black)
            } else {
                Button {
                    isShowingTypes.toggle()
                } label: {
                    Text("Start Workout")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Self.lime)
                .foregroundStyle(.black)
            }
        }
    }

    private var typesSection: some View {
        Section("Workout type") {
            ForEach(workoutTypes) { option in
                Button {
                    start(option)
                } label: {
                    Label(option.name, systemImage: option.systemImage)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - Helpers

    private func start(_ option: WatchWorkoutTypeOption) {
        liveWorkoutManager.start(activity: option.activity,
                                 activityName: option.name,
                                 kind: option.kind)
        isShowingWorkout = true
    }

    private func formatted(_ value: Double?) -> String {
        guard let value else { return "--" }
        return "\(Int(value.rounded()))"
    }
}
