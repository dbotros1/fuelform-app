import Foundation
import WatchConnectivity
import WidgetKit

/// Receives today's nutrition totals from the iPhone and forwards finished
/// workouts back to it.
///
/// Message contract (shared with the iOS app, nothing else is shared):
/// - Phone -> Watch (application context / message):
///   "caloriesLeft", "proteinLeft", "caloriesGoal", "proteinGoal" as Double.
/// - Watch -> Phone (message / user info):
///   "type": "workout", "start" / "end" as timeIntervalSince1970 Double,
///   "activeCalories" Double, "activityName" String, "kind" String,
///   "sets": [[String: Any]] with "exercise" / "reps" / "weightKg".
///
/// Received nutrition values are mirrored into the app group
/// "group.com.fuelform.app" so the complications can read them.
@MainActor
final class WatchConnectivityManager: NSObject, ObservableObject, WCSessionDelegate {

    // MARK: - Shared storage

    static let appGroupSuiteName = "group.com.fuelform.app"
    static let caloriesLeftKey = "ff.caloriesLeft"
    static let proteinLeftKey = "ff.proteinLeft"
    static let caloriesGoalKey = "ff.caloriesGoal"
    static let proteinGoalKey = "ff.proteinGoal"

    // MARK: - Received application context

    /// The most recent application context received from the phone.
    /// WCSession has no readable "latest context" property: on watchOS
    /// the newest context only ever arrives through
    /// `session(_:didReceiveApplicationContext:)`, so that callback
    /// stores it here and the activation handler reads it back.
    /// WCSession delivers its delegate callbacks serially, so the
    /// writer and reader never run at the same time.
    nonisolated(unsafe) private var lastReceivedApplicationContext: [String: Any] = [:]

    // MARK: - Published nutrition

    @Published var caloriesLeft: Double?
    @Published var proteinLeft: Double?
    @Published var caloriesGoal: Double?
    @Published var proteinGoal: Double?

    // MARK: - Init

    override init() {
        super.init()
        // Screenshot mode (App Store listing captures only): fixed,
        // typical numbers with no phone paired. Nothing is stored
        // and the session is never activated.
        if ProcessInfo.processInfo.arguments.contains("-ffScreenshotMode") {
            caloriesLeft = 640
            proteinLeft = 38
            caloriesGoal = 2250
            proteinGoal = 175
            return
        }
        loadStoredNutrition()
        activateSession()
    }

    // MARK: - Session activation

    private func activateSession() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    // MARK: - Stored nutrition (app group, for complications)

    private func loadStoredNutrition() {
        guard let defaults = UserDefaults(suiteName: Self.appGroupSuiteName) else { return }
        if defaults.object(forKey: Self.caloriesLeftKey) != nil {
            caloriesLeft = defaults.double(forKey: Self.caloriesLeftKey)
        }
        if defaults.object(forKey: Self.proteinLeftKey) != nil {
            proteinLeft = defaults.double(forKey: Self.proteinLeftKey)
        }
        if defaults.object(forKey: Self.caloriesGoalKey) != nil {
            caloriesGoal = defaults.double(forKey: Self.caloriesGoalKey)
        }
        if defaults.object(forKey: Self.proteinGoalKey) != nil {
            proteinGoal = defaults.double(forKey: Self.proteinGoalKey)
        }
    }

    private func storeNutrition() {
        guard let defaults = UserDefaults(suiteName: Self.appGroupSuiteName) else { return }
        if let caloriesLeft {
            defaults.set(caloriesLeft, forKey: Self.caloriesLeftKey)
        }
        if let proteinLeft {
            defaults.set(proteinLeft, forKey: Self.proteinLeftKey)
        }
        if let caloriesGoal {
            defaults.set(caloriesGoal, forKey: Self.caloriesGoalKey)
        }
        if let proteinGoal {
            defaults.set(proteinGoal, forKey: Self.proteinGoalKey)
        }
    }

    // MARK: - Applying nutrition from the phone

    /// Extracts the nutrition values from a phone payload. Pure and
    /// non-isolated so the WCSession delegate callbacks can use it directly.
    nonisolated static func nutritionValues(from payload: [String: Any]) -> [String: Double] {
        // Ignore workout payloads echoing back; only nutrition is applied.
        if let type = payload["type"] as? String, type == "workout" {
            return [:]
        }
        var values: [String: Double] = [:]
        for key in ["caloriesLeft", "proteinLeft", "caloriesGoal", "proteinGoal"] {
            if let double = payload[key] as? Double {
                values[key] = double
            } else if let number = payload[key] as? NSNumber {
                values[key] = number.doubleValue
            } else if let int = payload[key] as? Int {
                values[key] = Double(int)
            }
        }
        return values
    }

    /// True when a phone payload is the account-deletion notice.
    nonisolated static func isDeletionNotice(_ payload: [String: Any]) -> Bool {
        (payload["type"] as? String) == "accountDeleted"
    }

    /// Account deletion on the phone: drop the mirrored nutrition
    /// values (published + app group) and cancel queued workout
    /// transfers so a deleted account's workout cannot be delivered
    /// afterwards and re-created on the phone.
    func clearAfterAccountDeletion() {
        caloriesLeft = nil
        proteinLeft = nil
        caloriesGoal = nil
        proteinGoal = nil
        if let defaults = UserDefaults(suiteName: Self.appGroupSuiteName) {
            for key in [Self.caloriesLeftKey, Self.proteinLeftKey, Self.caloriesGoalKey, Self.proteinGoalKey] {
                defaults.removeObject(forKey: key)
            }
        }
        if WCSession.isSupported() {
            for transfer in WCSession.default.outstandingUserInfoTransfers {
                transfer.cancel()
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func applyNutrition(_ values: [String: Double]) {
        guard !values.isEmpty else { return }
        if let value = values["caloriesLeft"] { caloriesLeft = value }
        if let value = values["proteinLeft"] { proteinLeft = value }
        if let value = values["caloriesGoal"] { caloriesGoal = value }
        if let value = values["proteinGoal"] { proteinGoal = value }
        storeNutrition()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Sending a finished workout to the phone

    func sendWorkout(start: Date,
                     end: Date,
                     activeCalories: Double,
                     activityName: String,
                     kind: String,
                     sets: [[String: Any]]) {
        let payload: [String: Any] = [
            "type": "workout",
            "start": start.timeIntervalSince1970,
            "end": end.timeIntervalSince1970,
            "activeCalories": activeCalories,
            "activityName": activityName,
            "kind": kind,
            "sets": sets
        ]
        sendToPhone(payload)
    }

    /// Workouts finished before WCSession activated used to vanish.
    /// They now wait in the app group and send as soon as the
    /// session is ready, including after a watch relaunch.
    private static let pendingWorkoutsKey = "ff.pendingWatchWorkouts"

    private func sendToPhone(_ payload: [String: Any]) {
        guard WCSession.isSupported() else {
            enqueuePendingWorkout(payload)
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated else {
            enqueuePendingWorkout(payload)
            return
        }
        // transferUserInfo is queued and delivered even if the phone app is
        // not reachable right now, so the workout is not lost.
        session.transferUserInfo(payload)
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil) { _ in
                // The queued transferUserInfo above is the fallback, so a
                // failed live message needs no further handling here.
            }
        }
    }

    private func enqueuePendingWorkout(_ payload: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let defaults = UserDefaults(suiteName: Self.appGroupSuiteName) else { return }
        var stored = defaults.array(forKey: Self.pendingWorkoutsKey) as? [Data] ?? []
        stored.append(data)
        defaults.set(stored, forKey: Self.pendingWorkoutsKey)
    }

    private func flushPendingWorkouts() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated,
              let defaults = UserDefaults(suiteName: Self.appGroupSuiteName),
              let stored = defaults.array(forKey: Self.pendingWorkoutsKey) as? [Data],
              !stored.isEmpty else { return }
        defaults.removeObject(forKey: Self.pendingWorkoutsKey)
        for data in stored {
            guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            session.transferUserInfo(payload)
            if session.isReachable {
                session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
            }
        }
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor [weak self] in self?.flushPendingWorkouts() }
        if Self.isDeletionNotice(lastReceivedApplicationContext) {
            Task { @MainActor [weak self] in self?.clearAfterAccountDeletion() }
            return
        }
        let values = Self.nutritionValues(from: lastReceivedApplicationContext)
        guard !values.isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.applyNutrition(values)
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext applicationContext: [String: Any]) {
        lastReceivedApplicationContext = applicationContext
        if Self.isDeletionNotice(applicationContext) {
            Task { @MainActor [weak self] in self?.clearAfterAccountDeletion() }
            return
        }
        let values = Self.nutritionValues(from: applicationContext)
        guard !values.isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.applyNutrition(values)
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveMessage message: [String: Any]) {
        if Self.isDeletionNotice(message) {
            Task { @MainActor [weak self] in self?.clearAfterAccountDeletion() }
            return
        }
        let values = Self.nutritionValues(from: message)
        guard !values.isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.applyNutrition(values)
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveUserInfo userInfo: [String: Any]) {
        if Self.isDeletionNotice(userInfo) {
            Task { @MainActor [weak self] in self?.clearAfterAccountDeletion() }
            return
        }
        let values = Self.nutritionValues(from: userInfo)
        guard !values.isEmpty else { return }
        Task { @MainActor [weak self] in
            self?.applyNutrition(values)
        }
    }
}
