import Foundation
import SwiftData

/// Builds CSV exports of the user's own data and writes them to a
/// temporary file for sharing. Data never leaves the device except
/// through the user's own share action.
public enum CSVExport {

    private static func esc(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private static let iso = ISO8601DateFormatter()

    public static func foodCSV(entries: [FoodEntry]) -> String {
        var lines = ["date,meal,name,servings,calories,protein_g,carbs_g,fat_g,fiber_g,sugar_g,sodium_mg,water_ml,source"]
        for e in entries.sorted(by: { $0.date < $1.date }) {
            let dateText: String = iso.string(from: e.date)
            let mealText: String = e.meal.displayName
            let nameText: String = esc(e.name)
            let servingsText: String = String(e.servings)
            let caloriesText: String = String(Int(e.calories.rounded()))
            let proteinText: String = String(e.protein)
            let carbsText: String = String(e.carbs)
            let fatText: String = String(e.fat)
            let fiberText: String = String(e.fiber)
            let sugarText: String = String(e.sugar)
            let sodiumText: String = String(e.sodium)
            let waterText: String = String(e.waterML)
            let row: [String] = [dateText, mealText, nameText, servingsText, caloriesText,
                                 proteinText, carbsText, fatText, fiberText, sugarText,
                                 sodiumText, waterText, e.source]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public static func workoutsCSV(sessions: [WorkoutSession]) -> String {
        var lines = ["start,end,title,source,exercise,set,reps,weight_kg,duration_sec,distance_km,rpe"]
        for s in sessions.sorted(by: { $0.startDate < $1.startDate }) {
            let startText: String = iso.string(from: s.startDate)
            let endText: String = iso.string(from: s.endDate)
            let titleText: String = esc(s.title)
            if s.sortedSets.isEmpty {
                let emptyRow: [String] = [startText, endText, titleText, s.source,
                                          "", "", "", "", "", "", ""]
                lines.append(emptyRow.joined(separator: ","))
            }
            for (i, set) in s.sortedSets.enumerated() {
                let exerciseText: String = esc(set.exerciseName)
                let setText: String = String(i + 1)
                let repsText: String = set.reps.map { String($0) } ?? ""
                let weightText: String = set.weightKg.map { String($0) } ?? ""
                let durationText: String = set.durationSec.map { String($0) } ?? ""
                let distanceText: String = set.distanceKm.map { String($0) } ?? ""
                let rpeText: String = set.rpe.map { String($0) } ?? ""
                let row: [String] = [startText, endText, titleText, s.source, exerciseText,
                                     setText, repsText, weightText, durationText, distanceText,
                                     rpeText]
                lines.append(row.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func weightsCSV(entries: [WeightEntry]) -> String {
        var lines = ["date,weight_kg,body_fat_pct"]
        for e in entries.sorted(by: { $0.date < $1.date }) {
            let dateText: String = iso.string(from: e.date)
            let weightText: String = String(e.weightKg)
            let bodyFatText: String = e.bodyFatPct.map { String($0) } ?? ""
            let row: [String] = [dateText, weightText, bodyFatText]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public static func writeTempFile(name: String, contents: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try contents.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

/// Subscription architecture placeholder. Premium is OFF: every feature
/// is available, no paywall exists in the app, and nothing is charged.
/// When Danny decides to monetize, wire StoreKit 2 entitlement checks
/// into `hasPremium` and gate only the premium insights features.
public final class SubscriptionManager: ObservableObject {
    public static let shared = SubscriptionManager()
    @Published public private(set) var hasPremium: Bool = false
    private init() {}
    public func refreshEntitlements() async {
        // Intentionally a no-op while subscriptions are off.
    }
}
