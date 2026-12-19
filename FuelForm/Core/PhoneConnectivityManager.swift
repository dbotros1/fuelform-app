import Foundation
import WatchConnectivity

/// Phone side of WatchConnectivity. Receives finished workouts from the
/// Watch and publishes today's remaining calories/protein (which the
/// Watch caches into the shared App Group for its complications).
@MainActor
public final class PhoneConnectivityManager: NSObject, ObservableObject {
    public var onWatchWorkout: (([String: Any]) -> Void)? {
        didSet { flushBufferedWorkouts() }
    }
    /// Fired after WCSession activates so the phone can push the
    /// latest calorie context the Watch missed while inactive.
    public var onActivated: (() -> Void)?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }
    /// Workouts that arrived before AppState installed its handler.
    private var bufferedWorkouts: [[String: Any]] = []
    private var pendingContext: [String: Any]?

    public override init() {
        super.init()
        if let s = session {
            s.delegate = self
            s.activate()
        }
    }

    public func sendTodayContext(caloriesLeft: Double, proteinLeft: Double,
                                 caloriesGoal: Double, proteinGoal: Double) {
        let defaults = UserDefaults(suiteName: "group.com.fuelform.app")
        defaults?.set(caloriesLeft, forKey: "ff.caloriesLeft")
        defaults?.set(proteinLeft, forKey: "ff.proteinLeft")
        defaults?.set(caloriesGoal, forKey: "ff.caloriesGoal")
        defaults?.set(proteinGoal, forKey: "ff.proteinGoal")
        let ctx: [String: Any] = [
            "caloriesLeft": caloriesLeft, "proteinLeft": proteinLeft,
            "caloriesGoal": caloriesGoal, "proteinGoal": proteinGoal,
        ]
        pendingContext = ctx
        flushPendingContext()
    }

    private func flushPendingContext() {
        guard let ctx = pendingContext,
              let s = session, s.activationState == .activated else { return }
        do {
            try s.updateApplicationContext(ctx)
            pendingContext = nil
        } catch {
            // Keep pendingContext so the next activation or send retries.
        }
        if s.isReachable {
            s.sendMessage(ctx, replyHandler: nil, errorHandler: nil)
        }
    }

    private func flushBufferedWorkouts() {
        guard let handler = onWatchWorkout, !bufferedWorkouts.isEmpty else { return }
        let queued = bufferedWorkouts
        bufferedWorkouts = []
        for payload in queued { handler(payload) }
    }

    /// Account deletion: removes the shared App Group nutrition values
    /// on this phone and tells the Watch to clear its mirrored copies
    /// and cancel any queued workout transfers, so nothing from the
    /// deleted account survives on either device.
    public func sendAccountDeletedContext() {
        let defaults = UserDefaults(suiteName: "group.com.fuelform.app")
        for key in ["ff.caloriesLeft", "ff.proteinLeft", "ff.caloriesGoal", "ff.proteinGoal"] {
            defaults?.removeObject(forKey: key)
        }
        guard let s = session, s.activationState == .activated else { return }
        let notice: [String: Any] = ["type": "accountDeleted"]
        try? s.updateApplicationContext(notice)
        if s.isReachable {
            s.sendMessage(notice, replyHandler: nil, errorHandler: nil)
        }
    }
}

extension PhoneConnectivityManager: WCSessionDelegate {
    nonisolated public func session(_ session: WCSession,
                                    activationDidCompleteWith activationState: WCSessionActivationState,
                                    error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in
            self.flushPendingContext()
            self.onActivated?()
        }
    }
    nonisolated public func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated public func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
    nonisolated public func session(_ session: WCSession,
                                    didReceiveMessage message: [String: Any]) {
        handle(message)
    }
    nonisolated public func session(_ session: WCSession,
                                    didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handle(userInfo)
    }
    private nonisolated func handle(_ payload: [String: Any]) {
        guard (payload["type"] as? String) == "workout" else { return }
        Task { @MainActor in
            if let handler = self.onWatchWorkout {
                handler(payload)
            } else {
                self.bufferedWorkouts.append(payload)
            }
        }
    }
}
