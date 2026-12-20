import Foundation
import SwiftData

/// The account-deletion wipe, extracted from DeleteAccountView so
/// the full sequence is unit-testable: every SwiftData entity,
/// the WHOOP connection (tokens plus server-side revoke), the
/// preference keys, scheduled reminders,
/// the widget snapshot, and shared caches/exports. The view keeps
/// only its own concerns (confirmation gating, notifying the
/// Watch, inserting the fresh profile) and calls this.
enum AccountWipe {
    static func wipeAll(context: ModelContext, whoopAPI: WhoopAPI = WhoopAPI()) async {
        try? context.delete(model: FoodEntry.self)
        try? context.delete(model: WorkoutSession.self)
        try? context.delete(model: ExerciseSetEntry.self)
        try? context.delete(model: WeightEntry.self)
        try? context.delete(model: MeasurementEntry.self)
        try? context.delete(model: CustomFood.self)
        try? context.delete(model: SavedMeal.self)
        try? context.delete(model: Recipe.self)
        try? context.delete(model: WorkoutTemplate.self)
        try? context.delete(model: ProgressPhoto.self)
        try? context.delete(model: WhoopDay.self)
        try? context.delete(model: UserProfile.self)
        try? context.save()
        // Awaited, not fire-and-forget: the WHOOP tokens must
        // actually be gone (and access revoked server-side) before
        // the account is reported as deleted.
        await whoopAPI.disconnect()
        // Preference keys the app wrote outside SwiftData.
        let standard = UserDefaults.standard
        standard.removeObject(forKey: "ff.health.requested")
        standard.removeObject(forKey: "ff.whoop.dataSource")
        standard.removeObject(forKey: "ff.paywall.postOnboardingShown")
        FunnelCounter.shared.reset()
        standard.removeObject(forKey: ExerciseDatabase.customKey)
        ExerciseDatabase.shared.reloadCustom()
        // Scheduled reminders and the widget snapshot are user data
        // too: both go with the account.
        await MainActor.run { ReminderManager.removeAll() }
        TodaySnapshot.clear()
        // Shared caches and exported files hold health data too.
        URLCache.shared.removeAllCachedResponses()
        let temp = FileManager.default.temporaryDirectory
        for name in ["fuelform-food.csv", "fuelform-workouts.csv", "fuelform-weights.csv"] {
            try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
        }
    }
}
