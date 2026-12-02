import SwiftUI

/// Live workout screen: elapsed time, live heart rate and active
/// calories, with an End button. Strength workouts get a second page
/// (swipe / Digital Crown page) for logging sets.
struct WatchWorkoutView: View {

    @EnvironmentObject private var liveWorkoutManager: LiveWorkoutManager
    @Environment(\.dismiss) private var dismiss

    static let lime = Color(red: 0.639, green: 0.902, blue: 0.212)
    // Matches ffWarning in the iOS DesignSystem (watch target is self-contained).
    static let warning = Color(red: 0.949, green: 0.435, blue: 0.302)

    private var isStrength: Bool {
        liveWorkoutManager.kind == "strength"
    }

    var body: some View {
        TabView {
            liveMetricsPage
            if isStrength {
                WatchSetLoggerView()
                    .environmentObject(liveWorkoutManager)
            }
        }
        .tabViewStyle(.page)
    }

    // MARK: - Live metrics page

    private var liveMetricsPage: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(liveWorkoutManager.activityName.isEmpty ? "Workout" : liveWorkoutManager.activityName)
                    .font(.headline)
                    .foregroundStyle(Self.lime)

                Text(elapsedText(liveWorkoutManager.elapsedSeconds))
                    .font(.system(.title, design: .rounded))
                    .fontWeight(.bold)
                    .monospacedDigit()

                HStack(spacing: 12) {
                    metric(value: heartRateText, label: "bpm")
                    metric(value: "\(Int(liveWorkoutManager.activeCalories.rounded()))", label: "kcal")
                }

                if let lastError = liveWorkoutManager.lastError {
                    Text(lastError)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Button(role: .destructive) {
                    liveWorkoutManager.end()
                    dismiss()
                } label: {
                    Text("End")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .background(Self.warning)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.top, 4)

                Button {
                    // Close only leaves this screen. The workout
                    // keeps running in LiveWorkoutManager (it owns
                    // the HKWorkoutSession, not this view), and the
                    // home screen's "Workout in progress" button
                    // brings this screen back.
                    dismiss()
                } label: {
                    Text("Close")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .accessibilityLabel("Close workout view, workout keeps running")
            }
            .padding(.horizontal, 4)
        }
    }

    private func metric(value: String, label: String) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .font(.title3)
                .fontWeight(.semibold)
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Formatting

    private var heartRateText: String {
        guard liveWorkoutManager.heartRate > 0 else { return "--" }
        return "\(Int(liveWorkoutManager.heartRate.rounded()))"
    }

    private func elapsedText(_ totalSeconds: Int) -> String {
        let seconds = max(0, totalSeconds)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
