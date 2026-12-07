import Foundation
import SwiftData

// SwiftData models. Designed for CloudKit private-database sync:
// every property has a default value, relationships are optional,
// and nothing uses a unique constraint.

@Model
public final class UserProfile {
    public var createdAt: Date = Date()
    public var age: Int = 30
    public var sexRaw: String = SexType.male.rawValue
    public var heightCm: Double = 178
    public var activityRaw: String = ActivityLevel.moderate.rawValue
    public var goalRaw: String = GoalType.maintain.rawValue
    /// Signed target rate of weight change, kg per week (negative = lose).
    public var rateKgPerWeek: Double = 0
    public var calorieTargetOverride: Double? = nil
    public var proteinTargetOverride: Double? = nil
    public var unitRaw: String = WeightUnit.lb.rawValue
    public var onboardingComplete: Bool = false
    public var healthPromptShown: Bool = false
    public var adaptiveEnabled: Bool = true
    /// Reminders are off unless the user turns them on in Profile.
    public var dailyReminderEnabled: Bool = false
    public var dailyReminderHour: Int = 8
    public var dailyReminderMinute: Int = 0
    public var weeklyReportReminderEnabled: Bool = false
    /// Primary burn source: whoop | watch | smartBlend (BurnSourceMode raw).
    public var burnSourceModeRaw: String = "smartBlend"
    /// Conservative mode: count only conservativePercent of exercise calories.
    public var conservativeEnabled: Bool = false
    public var conservativePercent: Double = 75
    /// "apple" when signed in with Apple, "email" for a local email profile,
    /// nil before any sign-in choice.
    public var accountKind: String? = nil
    public var accountEmail: String? = nil

    public init() {}

    public var sex: SexType { SexType(rawValue: sexRaw) ?? .male }
    public var activity: ActivityLevel { ActivityLevel(rawValue: activityRaw) ?? .moderate }
    public var goal: GoalType { GoalType(rawValue: goalRaw) ?? .maintain }
    public var unit: WeightUnit { WeightUnit(rawValue: unitRaw) ?? .lb }
}

@Model
public final class FoodEntry {
    public var id: String = UUID().uuidString
    public var date: Date = Date()
    /// Start-of-day bucket for fast day queries.
    public var dayStart: Date = Date()
    public var mealRaw: String = MealType.breakfast.rawValue
    public var name: String = ""
    public var servings: Double = 1
    public var calories: Double = 0
    public var protein: Double = 0
    public var carbs: Double = 0
    public var fat: Double = 0
    public var fiber: Double = 0
    public var sugar: Double = 0
    public var sodium: Double = 0
    public var waterML: Double = 0
    /// manual | search | barcode | typed | photo | custom | recipe | meal
    public var source: String = "manual"
    public var barcode: String? = nil

    public init() {}

    public var meal: MealType { MealType(rawValue: mealRaw) ?? .snack }
    public var nutrients: NutrientSet {
        NutrientSet(calories: calories, protein: protein, carbs: carbs, fat: fat,
                    fiber: fiber, sugar: sugar, sodium: sodium, waterML: waterML)
    }
    public func setNutrients(_ n: NutrientSet) {
        calories = n.calories; protein = n.protein; carbs = n.carbs; fat = n.fat
        fiber = n.fiber; sugar = n.sugar; sodium = n.sodium; waterML = n.waterML
    }
    /// A hydration log carries water and nothing else. Foods and
    /// drinks that also contain water (black coffee carries 240 ml;
    /// searched foods carry a water nutrient) are NOT water-only:
    /// they belong in the meal lists even though they add to the
    /// day's water total.
    public var isWaterOnly: Bool {
        waterML > 0 && calories == 0 && protein == 0 && carbs == 0 && fat == 0
    }
}

@Model
public final class WorkoutSession {
    public var id: String = UUID().uuidString
    public var startDate: Date = Date()
    public var endDate: Date = Date()
    public var title: String = "Workout"
    public var notes: String = ""
    /// manual | typed | watch | health
    public var source: String = "manual"
    /// HealthKit workout UUID when imported or written, for dedupe.
    public var externalID: String? = nil
    /// Other sources merged into this entry during dedupe, e.g. "watch,whoop".
    public var mergedFrom: String? = nil
    public var activeCalories: Double? = nil
    @Relationship(deleteRule: .cascade, inverse: \ExerciseSetEntry.session)
    public var sets: [ExerciseSetEntry]? = []

    public init() {}

    public var durationSec: Double { endDate.timeIntervalSince(startDate) }
    public var sortedSets: [ExerciseSetEntry] {
        (sets ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }
}

@Model
public final class ExerciseSetEntry {
    public var id: String = UUID().uuidString
    public var exerciseName: String = ""
    public var muscleGroup: String = ""
    public var orderIndex: Int = 0
    public var reps: Int? = nil
    public var weightKg: Double? = nil
    public var durationSec: Double? = nil
    public var distanceKm: Double? = nil
    public var rpe: Double? = nil
    public var session: WorkoutSession? = nil

    public init() {}

    public var volumeKg: Double {
        guard let r = reps, let w = weightKg else { return 0 }
        return Double(r) * w
    }
}

@Model
public final class WeightEntry {
    public var id: String = UUID().uuidString
    public var date: Date = Date()
    public var weightKg: Double = 0
    public var bodyFatPct: Double? = nil   // 0...1

    public init() {}
}

@Model
public final class MeasurementEntry {
    public var id: String = UUID().uuidString
    public var date: Date = Date()
    /// waist | chest | arm | thigh | hip | neck
    public var kind: String = "waist"
    public var valueCm: Double = 0

    public init() {}
}

@Model
public final class CustomFood {
    public var id: String = UUID().uuidString
    public var name: String = ""
    public var brand: String? = nil
    public var barcode: String? = nil
    public var servingDescription: String = "1 serving"
    public var servingGrams: Double? = nil
    // Nutrients per 100 g.
    public var cal100: Double = 0
    public var protein100: Double = 0
    public var carbs100: Double = 0
    public var fat100: Double = 0
    public var fiber100: Double = 0
    public var sugar100: Double = 0
    public var sodium100: Double = 0
    public var isFavorite: Bool = false
    public var lastUsedAt: Date? = nil

    public init() {}

    public var per100g: NutrientSet {
        NutrientSet(calories: cal100, protein: protein100, carbs: carbs100,
                    fat: fat100, fiber: fiber100, sugar: sugar100, sodium: sodium100)
    }
    public func setPer100g(_ n: NutrientSet) {
        cal100 = n.calories; protein100 = n.protein; carbs100 = n.carbs
        fat100 = n.fat; fiber100 = n.fiber; sugar100 = n.sugar; sodium100 = n.sodium
    }
}

public struct SavedMealItem: Codable, Equatable {
    public var name: String
    public var servings: Double
    public var nutrients: NutrientSet
    public init(name: String, servings: Double, nutrients: NutrientSet) {
        self.name = name; self.servings = servings; self.nutrients = nutrients
    }
}

@Model
public final class SavedMeal {
    public var id: String = UUID().uuidString
    public var name: String = ""
    public var itemsJSON: String = "[]"
    public var createdAt: Date = Date()
    /// The meal these items were captured from, so re-logging a
    /// saved meal files it under that same meal instead of always
    /// lunch. Defaults to lunch — the historical re-log behavior —
    /// for meals saved before this was recorded.
    public var mealRaw: String = MealType.lunch.rawValue
    /// The day this meal was named on in the Food tab. While set,
    /// the saved meal follows that day's meal: adding, editing or
    /// removing a food there updates it automatically.
    public var sourceDayStart: Date? = nil

    public init() {}

    public var meal: MealType { MealType(rawValue: mealRaw) ?? .lunch }

    public var items: [SavedMealItem] {
        get { (try? JSONDecoder().decode([SavedMealItem].self, from: Data(itemsJSON.utf8))) ?? [] }
        set { itemsJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
    public var totalNutrients: NutrientSet {
        items.reduce(NutrientSet()) { $0 + $1.nutrients * $1.servings }
    }
}

public struct RecipeIngredient: Codable, Equatable {
    public var name: String
    /// Total nutrients for the amount of this ingredient in the whole recipe.
    public var nutrients: NutrientSet
    public init(name: String, nutrients: NutrientSet) {
        self.name = name; self.nutrients = nutrients
    }
}

@Model
public final class Recipe {
    public var id: String = UUID().uuidString
    public var name: String = ""
    public var servings: Double = 1
    public var ingredientsJSON: String = "[]"
    public var createdAt: Date = Date()

    public init() {}

    public var ingredients: [RecipeIngredient] {
        get { (try? JSONDecoder().decode([RecipeIngredient].self, from: Data(ingredientsJSON.utf8))) ?? [] }
        set { ingredientsJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
    public var perServing: NutrientSet {
        let total = ingredients.reduce(NutrientSet()) { $0 + $1.nutrients }
        return NutritionMath.recipePerServing(ingredients: [total], servings: servings)
    }
}

public struct TemplateSet: Codable, Equatable {
    public var reps: Int? = nil
    public var weightKg: Double? = nil
    public var durationSec: Double? = nil
    public var distanceKm: Double? = nil
    public var rpe: Double? = nil
    public init(reps: Int? = nil, weightKg: Double? = nil, durationSec: Double? = nil,
                distanceKm: Double? = nil, rpe: Double? = nil) {
        self.reps = reps; self.weightKg = weightKg; self.durationSec = durationSec
        self.distanceKm = distanceKm; self.rpe = rpe
    }
}

public struct TemplateExercise: Codable, Equatable {
    public var name: String
    public var muscleGroup: String
    public var sets: [TemplateSet]
    public init(name: String, muscleGroup: String, sets: [TemplateSet]) {
        self.name = name; self.muscleGroup = muscleGroup; self.sets = sets
    }
}

@Model
public final class WorkoutTemplate {
    public var id: String = UUID().uuidString
    public var name: String = ""
    public var exercisesJSON: String = "[]"
    public var createdAt: Date = Date()
    public var lastUsedAt: Date? = nil

    public init() {}

    public var exercises: [TemplateExercise] {
        get { (try? JSONDecoder().decode([TemplateExercise].self, from: Data(exercisesJSON.utf8))) ?? [] }
        set { exercisesJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "[]" }
    }
}

/// One day of WHOOP data (cycle + recovery + sleep joined), synced from
/// the official WHOOP API. All fields optional: unscored or partial days
/// store what exists and nothing invented.
@Model
public final class WhoopDay {
    public var dayStart: Date = Date()
    public var strain: Double? = nil
    public var kilojoules: Double? = nil
    /// Estimated fraction of the day WHOOP was worn (0...1), from the
    /// cycle's scored span. Used by Smart Blend gap filling.
    public var coverageFraction: Double = 0
    public var recoveryScore: Double? = nil
    public var hrvMs: Double? = nil
    public var restingHR: Double? = nil
    public var spo2: Double? = nil
    public var skinTempC: Double? = nil
    public var sleepPerformance: Double? = nil
    public var sleepHours: Double? = nil
    public var updatedAt: Date = Date()

    public init() {}

    /// Total day burn in kcal, converted from WHOOP kilojoules.
    /// Corrupt values (zero, negative, or absurd — the mock's bad-data
    /// day ships kilojoules = -450) are treated as missing so they can
    /// never poison the deficit math; the raw value stays visible in
    /// the developer debug view.
    public var kcal: Double? {
        kilojoules.flatMap { kj in (kj > 0 && kj <= 40000) ? kj / 4.184 : nil }
    }
}

@Model
public final class ProgressPhoto {
    public var id: String = UUID().uuidString
    public var date: Date = Date()
    /// JPEG data, stored externally by SwiftData. On-device only in
    /// practice: the file stays private to the account.
    @Attribute(.externalStorage) public var imageData: Data? = nil
    public var weightKgAtPhoto: Double? = nil

    public init() {}
}
