import Foundation
import WidgetKit

/// The Today snapshot the iPhone widgets read. Written by the app
/// after every Today refresh into the shared app group
/// (group.com.fuelform.app), under ff.deficit* keys — distinct from
/// the ff.caloriesLeft keys the Watch complications use.
///
/// The widget shows the number only when the snapshot's day is
/// today; a stale snapshot renders the "open FuelForm" state, never
/// yesterday's deficit dressed as today's.
public enum TodaySnapshot {
    public static let suiteName = "group.com.fuelform.app"
    public static let deficitKey = "ff.deficitKcal"
    public static let eatenKey = "ff.eatenKcal"
    public static let burnedKey = "ff.burnedKcal"
    public static let targetKey = "ff.targetKcal"
    public static let dayStartKey = "ff.snapshotDayStart"
    /// True while the WHOOP source is the mock server: the burned /
    /// deficit numbers in the snapshot can be demo data, and the
    /// widget must label them "Sample data" instead of presenting
    /// them as the user's own.
    public static let sampleKey = "ff.whoopSampleData"

    public static func write(deficitKcal: Double, eatenKcal: Double,
                             burnedKcal: Double, targetKcal: Double,
                             dayStart: Date, whoopSampleData: Bool = false) {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        defaults.set(deficitKcal, forKey: deficitKey)
        defaults.set(eatenKcal, forKey: eatenKey)
        defaults.set(burnedKcal, forKey: burnedKey)
        defaults.set(targetKcal, forKey: targetKey)
        defaults.set(dayStart.timeIntervalSince1970, forKey: dayStartKey)
        defaults.set(whoopSampleData, forKey: sampleKey)
        WidgetCenter.shared.reloadAllTimelines()
    }

    public static func clear() {
        guard let defaults = UserDefaults(suiteName: suiteName) else { return }
        for key in [deficitKey, eatenKey, burnedKey, targetKey, dayStartKey, sampleKey] {
            defaults.removeObject(forKey: key)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
