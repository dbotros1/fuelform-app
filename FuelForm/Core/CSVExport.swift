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
            lines.append([iso.string(from: e.date), e.meal.displayName, esc(e.name),
                          String(e.servings), String(Int(e.calories.rounded())),
                          String(e.protein), String(e.carbs), String(e.fat),
                          String(e.fiber), String(e.sugar), String(e.sodium),
                          String(e.waterML), e.source].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public static func workoutsCSV(sessions: [WorkoutSession]) -> String {
        var lines = ["start,end,title,source,exercise,set,reps,weight_kg,duration_sec,distance_km,rpe"]
        for s in sessions.sorted(by: { $0.startDate < $1.startDate }) {
            if s.sortedSets.isEmpty {
                lines.append([iso.string(from: s.startDate), iso.string(from: s.endDate),
                              esc(s.title), s.source, "", "", "", "", "", "", ""]
                    .joined(separator: ","))
            }
            for (i, set) in s.sortedSets.enumerated() {
                lines.append([iso.string(from: s.startDate), iso.string(from: s.endDate),
                              esc(s.title), s.source, esc(set.exerciseName), String(i + 1),
                              set.reps.map(String.init) ?? "",
                              set.weightKg.map(String.init) ?? "",
                              set.durationSec.map(String.init) ?? "",
                              set.distanceKm.map(String.init) ?? "",
                              set.rpe.map(String.init) ?? ""].joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func weightsCSV(entries: [WeightEntry]) -> String {
        var lines = ["date,weight_kg,body_fat_pct"]
        for e in entries.sorted(by: { $0.date < $1.date }) {
            lines.append([iso.string(from: e.date), String(e.weightKg),
                          e.bodyFatPct.map(String.init) ?? ""].joined(separator: ","))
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
