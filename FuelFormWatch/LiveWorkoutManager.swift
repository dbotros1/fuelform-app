import Foundation
import HealthKit

/// One strength set logged during a live workout.
struct WatchLoggedSet: Identifiable {
    let id = UUID()
    let exercise: String
    let reps: Int
    let weightKg: Double

    var asDictionary: [String: Any] {
        [
            "exercise": exercise,
            "reps": reps,
            "weightKg": weightKg
        ]
    }
}

/// Summary of a finished workout, returned by `LiveWorkoutManager.end()`
/// and forwarded to the phone through WatchConnectivity.
struct WatchWorkoutSummary {
    let start: Date
    let end: Date
    let activeCalories: Double
    let activityName: String
    let kind: String
}

/// Runs a live workout on the watch with HKWorkoutSession +
/// HKLiveWorkoutBuilder, publishing heart rate, active calories and
/// elapsed time for the live workout screen.
@MainActor
final class LiveWorkoutManager: NSObject, ObservableObject {

    // MARK: - Published live state

    @Published var heartRate: Double = 0
    @Published var activeCalories: Double = 0
    @Published var elapsedSeconds: Int = 0
    @Published var isRunning: Bool = false
    @Published var activityName: String = ""
    @Published var kind: String = ""
    @Published var loggedSets: [WatchLoggedSet] = []
    @Published var lastError: String?

    // MARK: - Dependencies and HealthKit state

    private let connectivityManager: WatchConnectivityManager
    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var startDate: Date?
    private var currentActivity: HKWorkoutActivityType = .other
    private var elapsedTimer: Timer?

    init(connectivityManager: WatchConnectivityManager) {
        self.connectivityManager = connectivityManager
        super.init()
    }

    // MARK: - Health authorization

    /// Requests permission to save workouts and read heart rate and active
    /// energy on the watch. Always calls `completion`, even when HealthKit
    /// is unavailable or permission is denied, so the workout timer can
    /// still run.
    func requestHealthAuthorization(completion: @escaping () -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion()
            return
        }
        var typesToShare: Set<HKSampleType> = []
        typesToShare.insert(HKObjectType.workoutType())

        var typesToRead: Set<HKObjectType> = []
        if let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
            typesToRead.insert(heartRateType)
        }
        if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            typesToRead.insert(energyType)
        }

        healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead) { _, _ in
            Task { @MainActor in
                completion()
            }
        }
    }

    // MARK: - Start

    func start(activity: HKWorkoutActivityType, activityName: String, kind: String) {
        guard !isRunning else { return }
        self.currentActivity = activity
        self.activityName = activityName
        self.kind = kind
        self.lastError = nil
        requestHealthAuthorization { [weak self] in
            self?.beginWorkout(activity: activity)
        }
    }

    private func beginWorkout(activity: HKWorkoutActivityType) {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity
        configuration.locationType = Self.locationType(for: activity)

        do {
            let newSession = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let newBuilder = newSession.associatedWorkoutBuilder()
            newBuilder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore,
                                                            workoutConfiguration: configuration)
            newSession.delegate = self
            newBuilder.delegate = self
            session = newSession
            builder = newBuilder

            let start = Date()
            startDate = start
            heartRate = 0
            activeCalories = 0
            elapsedSeconds = 0
            loggedSets = []

            newSession.startActivity(with: start)
            newBuilder.beginCollection(withStart: start) { [weak self] success, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if success {
                        self.isRunning = true
                        self.startElapsedTimer()
                    }
                }
            }
        } catch {
            lastError = error.localizedDescription
            session = nil
            builder = nil
        }
    }

    private static func locationType(for activity: HKWorkoutActivityType) -> HKWorkoutSessionLocationType {
        switch activity {
        case .running, .cycling, .walking, .hiking:
            return .outdoor
        case .swimming:
            return .unknown
        default:
            return .indoor
        }
    }

    // MARK: - Elapsed timer

    private func startElapsedTimer() {
        stopElapsedTimer()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func tick() {
        guard let startDate else { return }
        elapsedSeconds = max(0, Int(Date().timeIntervalSince(startDate)))
    }

    // MARK: - Set logging (strength)

    func logSet(exercise: String, reps: Int, weightKg: Double) {
        let trimmed = exercise.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, reps > 0 else { return }
        loggedSets.append(WatchLoggedSet(exercise: trimmed,
                                         reps: reps,
                                         weightKg: max(0, weightKg)))
    }

    func removeSet(id: UUID) {
        loggedSets.removeAll { $0.id == id }
    }

    // MARK: - End

    /// Ends the workout, sends the summary plus any logged sets to the
    /// phone, and returns the summary.
    @discardableResult
    func end() -> WatchWorkoutSummary {
        let endDate = Date()
        if let startDate {
            elapsedSeconds = max(0, Int(endDate.timeIntervalSince(startDate)))
        }
        let summary = WatchWorkoutSummary(start: startDate ?? endDate,
                                          end: endDate,
                                          activeCalories: activeCalories,
                                          activityName: activityName,
                                          kind: kind)
        let setsSnapshot = loggedSets

        stopElapsedTimer()
        isRunning = false

        // Send first, so the phone gets the workout even if finishing the
        // HealthKit workout below fails.
        connectivityManager.sendWorkout(start: summary.start,
                                        end: summary.end,
                                        activeCalories: summary.activeCalories,
                                        activityName: summary.activityName,
                                        kind: summary.kind,
                                        sets: setsSnapshot.map { $0.asDictionary })

        if let currentSession = session, let currentBuilder = builder {
            currentSession.end()
            currentBuilder.endCollection(withEnd: endDate) { _, _ in
                currentBuilder.finishWorkout { _, _ in
                    // The summary has already been sent to the phone; a
                    // failed HealthKit save needs no further handling here.
                }
            }
        }
        session = nil
        builder = nil
        startDate = nil
        loggedSets = []
        return summary
    }
}

// MARK: - HKWorkoutSessionDelegate

extension LiveWorkoutManager: HKWorkoutSessionDelegate {

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState,
                                    date: Date) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if toState == .ended {
                self.isRunning = false
                self.stopElapsedTimer()
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.lastError = message
        }
    }
}

// MARK: - HKLiveWorkoutBuilderDelegate

extension LiveWorkoutManager: HKLiveWorkoutBuilderDelegate {

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        var newHeartRate: Double?
        var newCalories: Double?

        for sampleType in collectedTypes {
            guard let quantityType = sampleType as? HKQuantityType else { continue }
            guard let statistics = workoutBuilder.statistics(for: quantityType) else { continue }

            if quantityType.identifier == HKQuantityTypeIdentifier.heartRate.rawValue {
                let unit = HKUnit.count().unitDivided(by: HKUnit.minute())
                if let quantity = statistics.mostRecentQuantity() {
                    newHeartRate = quantity.doubleValue(for: unit)
                }
            } else if quantityType.identifier == HKQuantityTypeIdentifier.activeEnergyBurned.rawValue {
                if let quantity = statistics.sumQuantity() {
                    newCalories = quantity.doubleValue(for: HKUnit.kilocalorie())
                }
            }
        }

        guard newHeartRate != nil || newCalories != nil else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let newHeartRate { self.heartRate = newHeartRate }
            if let newCalories { self.activeCalories = newCalories }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        // No workout events (pause/resume markers, segments) are surfaced
        // in the watch UI, so there is nothing to handle here.
    }
}
