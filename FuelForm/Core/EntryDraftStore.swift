import Foundation

/// Persists in-progress typed entries (meal and workout text) so a
/// draft survives the app being killed — the same "never lose typed
/// input" rule the back-button work established for in-app
/// navigation, extended across relaunches. Drafts are saved on every
/// edit, restored when the sheet opens, and cleared only when the
/// entry is saved or the user confirms the discard dialog.
enum EntryDraftStore {
    static let mealTextKey = "ff.draft.mealText"
    static let workoutTextKey = "ff.draft.workoutText"

    /// Test seam: unit tests swap in an isolated suite, the same
    /// pattern as WhoopConfig.defaults.
    static var defaults: UserDefaults = .standard

    static func saveMealText(_ text: String) { set(text, forKey: mealTextKey) }
    static func mealText() -> String { defaults.string(forKey: mealTextKey) ?? "" }
    static func clearMealText() { defaults.removeObject(forKey: mealTextKey) }

    static func saveWorkoutText(_ text: String) { set(text, forKey: workoutTextKey) }
    static func workoutText() -> String { defaults.string(forKey: workoutTextKey) ?? "" }
    static func clearWorkoutText() { defaults.removeObject(forKey: workoutTextKey) }

    /// Removes every draft (used by the account wipe).
    static func clearAll() {
        clearMealText()
        clearWorkoutText()
    }

    private static func set(_ text: String, forKey key: String) {
        if text.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(text, forKey: key)
        }
    }
}
