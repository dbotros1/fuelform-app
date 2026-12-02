import Foundation

// Shared value types used across FuelForm. All storage is metric
// internally (kg, km, ml); display conversion happens in the views.

public enum MealType: String, CaseIterable, Codable {
    case breakfast, lunch, dinner, snack
    public var displayName: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch: return "Lunch"
        case .dinner: return "Dinner"
        case .snack: return "Snacks"
        }
    }
    public var symbol: String {
        switch self {
        case .breakfast: return "sunrise.fill"
        case .lunch: return "sun.max.fill"
        case .dinner: return "sunset.fill"
        case .snack: return "carrot.fill"
        }
    }
}

public enum GoalType: String, CaseIterable, Codable {
    case lose, maintain, gain, recomp
    public var displayName: String {
        switch self {
        case .lose: return "Lose weight"
        case .maintain: return "Maintain"
        case .gain: return "Gain muscle"
        case .recomp: return "Recomp"
        }
    }
}

public enum SexType: String, CaseIterable, Codable {
    case male, female
}

public enum ActivityLevel: String, CaseIterable, Codable {
    case sedentary, light, moderate, active, athlete
    public var displayName: String {
        switch self {
        case .sedentary: return "Sedentary"
        case .light: return "Lightly active"
        case .moderate: return "Moderately active"
        case .active: return "Very active"
        case .athlete: return "Athlete"
        }
    }
    public var detail: String {
        switch self {
        case .sedentary: return "Desk job, little exercise"
        case .light: return "Exercise 1–3 days a week"
        case .moderate: return "Exercise 3–5 days a week"
        case .active: return "Exercise 6–7 days a week"
        case .athlete: return "Physical job or twice-daily training"
        }
    }
}

public enum WeightUnit: String, CaseIterable, Codable {
    case lb, kg
    public static func kg(from value: Double, unit: WeightUnit) -> Double {
        unit == .lb ? value * 0.45359237 : value
    }
    public static func display(fromKg kg: Double, unit: WeightUnit) -> Double {
        unit == .lb ? kg / 0.45359237 : kg
    }
}

public struct NutrientSet: Equatable, Codable {
    public var calories: Double = 0   // kcal
    public var protein: Double = 0    // g
    public var carbs: Double = 0      // g
    public var fat: Double = 0        // g
    public var fiber: Double = 0      // g
    public var sugar: Double = 0      // g
    public var sodium: Double = 0     // mg
    public var waterML: Double = 0    // ml

    public init(calories: Double = 0, protein: Double = 0, carbs: Double = 0,
                fat: Double = 0, fiber: Double = 0, sugar: Double = 0,
                sodium: Double = 0, waterML: Double = 0) {
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.fiber = fiber
        self.sugar = sugar
        self.sodium = sodium
        self.waterML = waterML
    }

    public static func + (a: NutrientSet, b: NutrientSet) -> NutrientSet {
        NutrientSet(calories: a.calories + b.calories, protein: a.protein + b.protein,
                    carbs: a.carbs + b.carbs, fat: a.fat + b.fat, fiber: a.fiber + b.fiber,
                    sugar: a.sugar + b.sugar, sodium: a.sodium + b.sodium,
                    waterML: a.waterML + b.waterML)
    }

    public static func * (a: NutrientSet, s: Double) -> NutrientSet {
        NutrientSet(calories: a.calories * s, protein: a.protein * s, carbs: a.carbs * s,
                    fat: a.fat * s, fiber: a.fiber * s, sugar: a.sugar * s,
                    sodium: a.sodium * s, waterML: a.waterML * s)
    }

    public static func / (a: NutrientSet, s: Double) -> NutrientSet {
        guard s != 0 else { return a }
        return a * (1.0 / s)
    }
}

public struct ParsedSet: Equatable {
    public var reps: Int? = nil
    public var weightKg: Double? = nil
    public var durationSec: Double? = nil
    public var distanceKm: Double? = nil
    public var rpe: Double? = nil
    public init(reps: Int? = nil, weightKg: Double? = nil, durationSec: Double? = nil,
                distanceKm: Double? = nil, rpe: Double? = nil) {
        self.reps = reps
        self.weightKg = weightKg
        self.durationSec = durationSec
        self.distanceKm = distanceKm
        self.rpe = rpe
    }
}

public struct ParsedExercise: Equatable {
    public var name: String
    public var sets: [ParsedSet]
    public var isCardio: Bool
    public init(name: String, sets: [ParsedSet], isCardio: Bool) {
        self.name = name
        self.sets = sets
        self.isCardio = isCardio
    }
}

public struct ParsedWorkout: Equatable {
    public var exercises: [ParsedExercise]
    public var totalDurationSec: Double? = nil
    public var unparsedRemainder: String = ""
    public init(exercises: [ParsedExercise], totalDurationSec: Double? = nil,
                unparsedRemainder: String = "") {
        self.exercises = exercises
        self.totalDurationSec = totalDurationSec
        self.unparsedRemainder = unparsedRemainder
    }
}

public struct ParsedFoodItem: Equatable {
    public var name: String
    public var quantity: Double
    public var unit: String?
    public var nutrients: NutrientSet
    public var confidence: Double
    public init(name: String, quantity: Double, unit: String?,
                nutrients: NutrientSet, confidence: Double) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.nutrients = nutrients
        self.confidence = confidence
    }
}

public struct ExerciseInfo: Codable, Hashable {
    public let name: String
    public let muscleGroup: String
    public let equipment: String
    public let kind: String
    public init(name: String, muscleGroup: String, equipment: String, kind: String) {
        self.name = name
        self.muscleGroup = muscleGroup
        self.equipment = equipment
        self.kind = kind
    }
}
