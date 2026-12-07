import Foundation
import SwiftData
import Combine

/// App-wide state: daily targets, HealthKit import, and the bridge
/// between the phone, Apple Health, and the Watch.
@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    public var modelContext: ModelContext?
    public let health = HealthKitManager.shared
    public let phoneLink = PhoneConnectivityManager()

    private init() {
        phoneLink.onWatchWorkout = { [weak self] payload in
            Task { @MainActor in self?.ingestWatchWorkout(payload) }
        }
    }

    // MARK: - Targets

    public struct Targets: Equatable {
        public var calories: Double
        public var protein: Double
        public var carbs: Double
        public var fat: Double
    }

    public func targets(profile: UserProfile, currentWeightKg: Double) -> Targets {
        let bmr = NutritionMath.bmr(sex: profile.sex, weightKg: currentWeightKg,
                                    heightCm: profile.heightCm, age: profile.age)
        let tdee = NutritionMath.tdee(bmr: bmr, level: profile.activity)
        let base = NutritionMath.dailyTargets(tdee: tdee, goal: profile.goal,
                                              rateKgPerWeek: abs(profile.rateKgPerWeek),
                                              weightKg: currentWeightKg,
                                              sex: profile.sex,
                                              heightCm: profile.heightCm)
        // A typed custom target is honored, but never below the
        // same safety floor as the calculated one.
        let calories = max(NutritionMath.calorieFloor(sex: profile.sex),
                           profile.calorieTargetOverride ?? base.calories)
        let protein = profile.proteinTargetOverride ?? base.protein
        // Carbs and fat are split from the final calories and
        // protein (the same 25 percent fat rule as dailyTargets), so
        // the macros always add up to the calorie target shown, even
        // with a custom target.
        let fat = (0.25 * calories) / 9
        let carbs = max(0, (calories - protein * 4 - fat * 9) / 4)
        return Targets(calories: calories, protein: protein, carbs: carbs, fat: fat)
    }

    // MARK: - Watch ingest

    private func ingestWatchWorkout(_ payload: [String: Any]) {
        guard let context = modelContext,
              let startTs = payload["start"] as? Double,
              let endTs = payload["end"] as? Double else { return }
        let start = Date(timeIntervalSince1970: startTs)
        let end = Date(timeIntervalSince1970: endTs)
        let kind = payload["kind"] as? String ?? "other"
        let name = payload["activityName"] as? String ?? "Workout"

        // Dedupe against anything already stored (Health import or manual).
        let existing = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let candidate = WorkoutFingerprint(start: start,
                                           durationSec: end.timeIntervalSince(start),
                                           kind: kind, source: "watch")
        for s in existing {
            let other = WorkoutFingerprint(start: s.startDate, durationSec: s.durationSec,
                                           kind: AppState.kind(forTitle: s.title),
                                           source: s.source)
            if WorkoutDedupe.isDuplicate(candidate, other) { return }
        }

        let session = WorkoutSession()
        session.startDate = start
        session.endDate = end
        session.title = name
        session.source = "watch"
        session.activeCalories = payload["activeCalories"] as? Double
        var idx = 0
        if let sets = payload["sets"] as? [[String: Any]] {
            for raw in sets {
                let entry = ExerciseSetEntry()
                entry.exerciseName = raw["exercise"] as? String ?? name
                entry.muscleGroup = ExerciseDatabase.shared.muscleGroup(forExercise: entry.exerciseName)
                entry.reps = raw["reps"] as? Int
                entry.weightKg = raw["weightKg"] as? Double
                entry.orderIndex = idx
                entry.session = session
                idx += 1
                context.insert(entry)
                session.sets?.append(entry)
            }
        }
        context.insert(session)
        try? context.save()

        // Mirror to HealthKit so Apple Health stays the source of truth.
        Task {
            if let uuid = await health.saveWorkout(activityName: name, start: start,
                                                   end: end,
                                                   activeCalories: session.activeCalories) {
                session.externalID = uuid
                try? context.save()
            }
        }
    }

    public static func kind(forTitle title: String) -> String {
        let t = title.lowercased()
        if t.contains("run") { return "running" }
        if t.contains("cycl") || t.contains("bike") { return "cycling" }
        if t.contains("swim") { return "swimming" }
        if t.contains("strength") || t.contains("lift") || t.contains("weight") { return "strength" }
        return "other"
    }

    // MARK: - HealthKit import

    /// Imports recent workouts from Apple Health that are not already in
    /// the local store (matched by HealthKit UUID first, then by the
    /// time/type fingerprint so Watch and manual logs never duplicate).
    public func importHealthWorkouts() async {
        guard let context = modelContext else { return }
        let imported = await health.recentWorkouts(limit: 50)
        guard !imported.isEmpty else { return }
        let existing = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let knownIDs = Set(existing.compactMap(\.externalID))
        for w in imported {
            if knownIDs.contains(w.externalID) { continue }
            let candidate = WorkoutFingerprint(start: w.start,
                                               durationSec: w.end.timeIntervalSince(w.start),
                                               kind: w.kind, source: "health")
            let dup = existing.contains { s in
                WorkoutDedupe.isDuplicate(candidate,
                    WorkoutFingerprint(start: s.startDate, durationSec: s.durationSec,
                                       kind: AppState.kind(forTitle: s.title),
                                       source: s.source))
            }
            if dup { continue }
            let session = WorkoutSession()
            session.startDate = w.start
            session.endDate = w.end
            session.title = w.activityName
            session.source = "health"
            session.externalID = w.externalID
            session.activeCalories = w.activeCalories
            context.insert(session)
        }
        try? context.save()
    }

    // MARK: - Watch context (complications + watch home)

    public func pushWatchContext(caloriesLeft: Double, proteinLeft: Double,
                                 caloriesGoal: Double, proteinGoal: Double) {
        phoneLink.sendTodayContext(caloriesLeft: caloriesLeft, proteinLeft: proteinLeft,
                                   caloriesGoal: caloriesGoal, proteinGoal: proteinGoal)
    }
}
