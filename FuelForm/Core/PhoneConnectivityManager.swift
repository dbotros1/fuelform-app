import Foundation
import WatchConnectivity

@MainActor
public final class PhoneConnectivityManager: NSObject, ObservableObject {
    public var onWatchWorkout: (([String: Any]) -> Void)?

    private var session: WCSession? {
        WCSession.isSupported() ? WCSession.default : nil
    }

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
        guard let s = session, s.activationState == .activated else { return }
        let ctx: [String: Any] = [
            "caloriesLeft": caloriesLeft, "proteinLeft": proteinLeft,
            "caloriesGoal": caloriesGoal, "proteinGoal": proteinGoal,
        ]
        try? s.updateApplicationContext(ctx)
        if s.isReachable {
            s.sendMessage(ctx, replyHandler: nil, errorHandler: nil)
        }
    }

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
                                    error: Error?) {}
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
        Task { @MainActor in self.onWatchWorkout?(payload) }
    }
}
