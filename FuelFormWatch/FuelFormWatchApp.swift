import SwiftUI

/// FuelForm watchOS companion app.
///
/// Self-contained: it shares no code with the iOS app, only the
/// WatchConnectivity message contract documented in
/// WatchConnectivityManager.
@main
struct FuelFormWatchApp: App {

    @StateObject private var connectivityManager: WatchConnectivityManager
    @StateObject private var liveWorkoutManager: LiveWorkoutManager

    init() {
        let connectivity = WatchConnectivityManager()
        _connectivityManager = StateObject(wrappedValue: connectivity)
        _liveWorkoutManager = StateObject(wrappedValue: LiveWorkoutManager(connectivityManager: connectivity))
    }

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(connectivityManager)
                .environmentObject(liveWorkoutManager)
        }
    }
}
