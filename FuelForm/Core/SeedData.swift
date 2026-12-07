import Foundation
import SwiftData

/// Test fixtures and first-run content.
/// - First run: seeds Push / Pull / Legs workout templates.
/// - Launch argument "-seedHistory": generates 90 days of deterministic
///   history (persona: existing user). Used by UI tests and previews.
/// - Launch argument "-seedNewUser": no-op marker (persona: brand-new
///   user is simply an empty store with onboarding incomplete).
public enum SeedData {

    public static func seedTemplatesIfNeeded(context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<WorkoutTemplate>())) ?? []
        guard existing.isEmpty else { return }
        let push = WorkoutTemplate()
        push.name = "Push"
        push.exercises = [
            TemplateExercise(name: "Barbell Bench Press", muscleGroup: "Chest",
                             sets: Array(repeating: TemplateSet(reps: 8, weightKg: 60), count: 4)),
            TemplateExercise(name: "Overhead Press", muscleGroup: "Shoulders",
                             sets: Array(repeating: TemplateSet(reps: 10, weightKg: 30), count: 3)),
            TemplateExercise(name: "Incline Dumbbell Press", muscleGroup: "Chest",
                             sets: Array(repeating: TemplateSet(reps: 10, weightKg: 22.5), count: 3)),
            TemplateExercise(name: "Tricep Pushdown", muscleGroup: "Triceps",
                             sets: Array(repeating: TemplateSet(reps: 12, weightKg: 25), count: 3)),
        ]
        let pull = WorkoutTemplate()
        pull.name = "Pull"
        pull.exercises = [
            TemplateExercise(name: "Deadlift", muscleGroup: "Back",
                             sets: Array(repeating: TemplateSet(reps: 5, weightKg: 100), count: 4)),
            TemplateExercise(name: "Pull-Up", muscleGroup: "Back",
                             sets: Array(repeating: TemplateSet(reps: 8), count: 3)),
            TemplateExercise(name: "Barbell Row", muscleGroup: "Back",
                             sets: Array(repeating: TemplateSet(reps: 10, weightKg: 50), count: 3)),
            TemplateExercise(name: "Dumbbell Bicep Curl", muscleGroup: "Biceps",
                             sets: Array(repeating: TemplateSet(reps: 12, weightKg: 12.5), count: 3)),
        ]
        let legs = WorkoutTemplate()
        legs.name = "Legs"
        legs.exercises = [
            TemplateExercise(name: "Squat", muscleGroup: "Quadriceps",
                             sets: Array(repeating: TemplateSet(reps: 6, weightKg: 80), count: 4)),
            TemplateExercise(name: "Romanian Deadlift", muscleGroup: "Hamstrings",
                             sets: Array(repeating: TemplateSet(reps: 10, weightKg: 60), count: 3)),
            TemplateExercise(name: "Leg Press", muscleGroup: "Quadriceps",
                             sets: Array(repeating: TemplateSet(reps: 12, weightKg: 120), count: 3)),
            TemplateExercise(name: "Standing Calf Raise", muscleGroup: "Calves",
                             sets: Array(repeating: TemplateSet(reps: 15, weightKg: 40), count: 3)),
        ]
        context.insert(push); context.insert(pull); context.insert(legs)
        try? context.save()
    }

    // MARK: - 90-day persona (deterministic)

    private struct LCG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 11
        }
    }

    public static func seedHistory(context: ModelContext, days: Int = 90) {
        let already = (try? context.fetch(FetchDescriptor<FoodEntry>())) ?? []
        guard already.isEmpty else { return }
        var rng = LCG(state: 42)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var weight = 86.0

        let breakfasts: [(String, NutrientSet)] = [
            ("2 eggs, toast with butter", NutrientSet(calories: 420, protein: 18, carbs: 30, fat: 24, fiber: 2, sugar: 3, sodium: 380)),
            ("Oatmeal with banana", NutrientSet(calories: 380, protein: 11, carbs: 62, fat: 9, fiber: 8, sugar: 18, sodium: 120)),
            ("Greek yogurt and berries", NutrientSet(calories: 310, protein: 22, carbs: 34, fat: 9, fiber: 4, sugar: 22, sodium: 90)),
        ]
        let mains: [(String, NutrientSet)] = [
            ("Chicken breast with rice", NutrientSet(calories: 640, protein: 52, carbs: 58, fat: 20, fiber: 3, sugar: 2, sodium: 640)),
            ("Salmon with broccoli", NutrientSet(calories: 580, protein: 44, carbs: 18, fat: 36, fiber: 6, sugar: 4, sodium: 520)),
            ("Ground beef pasta", NutrientSet(calories: 720, protein: 42, carbs: 74, fat: 27, fiber: 5, sugar: 8, sodium: 810)),
            ("Turkey sandwich", NutrientSet(calories: 510, protein: 34, carbs: 48, fat: 19, fiber: 4, sugar: 6, sodium: 980)),
        ]
        let workoutNames = ["Push", "Pull", "Legs", "Upper Body", "Full Body"]
        let mainExercises: [(String, String)] = [
            ("Barbell Bench Press", "Chest"), ("Squat", "Quadriceps"),
            ("Deadlift", "Back"), ("Overhead Press", "Shoulders"),
            ("Barbell Row", "Back"),
        ]

        for offset in stride(from: days, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            // Weight drifts down slowly with noise.
            weight += -0.03 + Double(rng.next() % 100) / 500.0 - 0.1
            let w = WeightEntry()
            w.date = day.addingTimeInterval(7 * 3600)
            w.weightKg = (weight * 10).rounded() / 10
            context.insert(w)

            func addFood(_ item: (String, NutrientSet), meal: MealType, hour: Int) {
                let e = FoodEntry()
                e.date = day.addingTimeInterval(Double(hour) * 3600)
                e.dayStart = day
                e.mealRaw = meal.rawValue
                e.name = item.0
                e.setNutrients(item.1)
                e.source = "manual"
                context.insert(e)
            }
            addFood(breakfasts[Int(rng.next() % UInt64(breakfasts.count))], meal: .breakfast, hour: 8)
            addFood(mains[Int(rng.next() % UInt64(mains.count))], meal: .lunch, hour: 13)
            addFood(mains[Int(rng.next() % UInt64(mains.count))], meal: .dinner, hour: 19)
            if rng.next() % 2 == 0 {
                addFood(("Protein shake", NutrientSet(calories: 160, protein: 30, carbs: 6, fat: 2, sugar: 3, sodium: 180)), meal: .snack, hour: 16)
            }
            let water = FoodEntry()
            water.date = day.addingTimeInterval(12 * 3600)
            water.dayStart = day
            water.mealRaw = MealType.snack.rawValue
            water.name = "Water"
            water.setNutrients(NutrientSet(waterML: 1800 + Double(rng.next() % 800)))
            water.source = "manual"
            context.insert(water)

            // WHOOP days mirroring the mock service's persona ranges, so
            // the Today deficit hero, morning card, and Sources view run
            // on WHOOP data in simulator tests. Every 17th day is a
            // not-worn gap (no row), like the mock's gap days. Today
            // is never a gap: offset 0 is divisible by 17, which made
            // the persona's today a not-worn day with blank recovery,
            // sleep, and strain on the Today screen.
            if offset == 0 || offset % 17 != 0 {
                let wd = WhoopDay()
                wd.dayStart = day
                wd.strain = 8 + Double(rng.next() % 100) / 10.0
                wd.kilojoules = 8000 + Double(rng.next() % 5500)
                wd.coverageFraction = 1.0
                wd.recoveryScore = 35 + Double(rng.next() % 60)
                wd.hrvMs = 55 + Double(rng.next() % 60)
                wd.restingHR = 52 + Double(rng.next() % 12)
                wd.spo2 = 96 + Double(rng.next() % 35) / 10.0
                wd.skinTempC = 36.2 + Double(rng.next() % 9) / 10.0
                wd.sleepPerformance = 62 + Double(rng.next() % 36)
                wd.sleepHours = 6.2 + Double(rng.next() % 28) / 10.0
                context.insert(wd)
            }

            // Workouts roughly every other day.
            if offset % 2 == 0 {
                let s = WorkoutSession()
                s.startDate = day.addingTimeInterval(17.5 * 3600)
                s.endDate = s.startDate.addingTimeInterval(65 * 60)
                s.title = workoutNames[Int(rng.next() % UInt64(workoutNames.count))]
                s.source = "manual"
                s.activeCalories = 320
                context.insert(s)
                for (i, ex) in mainExercises.enumerated() {
                    for j in 0..<3 {
                        let set = ExerciseSetEntry()
                        set.exerciseName = ex.0
                        set.muscleGroup = ex.1
                        set.reps = 8
                        set.weightKg = 40 + Double((days - offset) / 7) * 2.5
                        set.orderIndex = i * 3 + j
                        set.session = s
                        context.insert(set)
                        s.sets?.append(set)
                    }
                }
            }
        }
        try? context.save()
    }
}
