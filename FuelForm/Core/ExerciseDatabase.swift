import Foundation

/// Loads the bundled 500+ exercise dataset and answers search queries.
public final class ExerciseDatabase {
    public static let shared = ExerciseDatabase()
    public private(set) var all: [ExerciseInfo] = []
    public private(set) var muscleGroups: [String] = []

    private init() { load() }

    private func load() {
        guard let url = Bundle.main.url(forResource: "Exercises", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ExerciseInfo].self, from: data) else {
            all = ExerciseDatabase.fallback
            muscleGroups = Array(Set(all.map(\.muscleGroup))).sorted()
            return
        }
        all = decoded.sorted { $0.name < $1.name }
        muscleGroups = Array(Set(all.map(\.muscleGroup))).sorted()
    }

    public func search(_ query: String, muscleGroup: String? = nil) -> [ExerciseInfo] {
        var results = all
        if let g = muscleGroup {
            results = results.filter { $0.muscleGroup == g }
        }
        // Word-by-word matching: every word the user typed must
        // appear somewhere in the exercise name, in any order.
        // A single substring match missed obvious hits — "incline
        // bench" found only the Smith Machine entry, never
        // "Incline Barbell Bench Press", because the words are
        // not consecutive in that name.
        let tokens = query.lowercased().split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return results }
        // Shortest name first, so the plainest match ("Calf Raise")
        // tops the list and longer variations follow; equal lengths
        // stay alphabetical.
        return results.filter { info in
            let name = info.name.lowercased()
            return tokens.allSatisfy { name.contains($0) }
        }
        .sorted { a, b in
            a.name.count != b.name.count ? a.name.count < b.name.count : a.name < b.name
        }
    }

    public func muscleGroup(forExercise name: String) -> String {
        all.first { $0.name.lowercased() == name.lowercased() }?.muscleGroup ?? ""
    }

    public func info(forExercise name: String) -> ExerciseInfo? {
        all.first { $0.name.lowercased() == name.lowercased() }
    }

    /// Tiny safety net if the bundled JSON ever fails to load; the real
    /// dataset ships in Resources/Exercises.json.
    static let fallback: [ExerciseInfo] = [
        ExerciseInfo(name: "Barbell Bench Press", muscleGroup: "Chest", equipment: "Barbell", kind: "strength"),
        ExerciseInfo(name: "Squat", muscleGroup: "Quadriceps", equipment: "Barbell", kind: "strength"),
        ExerciseInfo(name: "Deadlift", muscleGroup: "Back", equipment: "Barbell", kind: "strength"),
        ExerciseInfo(name: "Overhead Press", muscleGroup: "Shoulders", equipment: "Barbell", kind: "strength"),
        ExerciseInfo(name: "Barbell Row", muscleGroup: "Back", equipment: "Barbell", kind: "strength"),
        ExerciseInfo(name: "Pull-Up", muscleGroup: "Back", equipment: "Bodyweight", kind: "strength"),
        ExerciseInfo(name: "Running", muscleGroup: "Cardio", equipment: "Other", kind: "cardio"),
        ExerciseInfo(name: "Cycling", muscleGroup: "Cardio", equipment: "Other", kind: "cardio"),
        ExerciseInfo(name: "Swimming", muscleGroup: "Cardio", equipment: "Other", kind: "cardio"),
        ExerciseInfo(name: "Rowing Machine", muscleGroup: "Cardio", equipment: "Machine", kind: "cardio"),
    ]
}
