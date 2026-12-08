import Foundation

// Shared value types used across FuelForm. All storage is metric
// internally (kg, km, ml); display conversion happens in the views.

public enum MealType: String, CaseIterable, Codable {
    case breakfast, lunch, dinner, snack

    /// The meal a log made at this time most likely belongs to:
    /// breakfast before 10:30, lunch until 3, a snack until 5,
    /// dinner until 9, and a snack late at night.
    public static func forTime(_ date: Date = Date(), calendar: Calendar = .current) -> MealType {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (c.hour ?? 12) * 60 + (c.minute ?? 0)
        switch minutes {
        case 0..<(4 * 60): return .snack
        case ..<(10 * 60 + 30): return .breakfast
        case ..<(15 * 60): return .lunch
        case ..<(17 * 60): return .snack
        case ..<(21 * 60): return .dinner
        default: return .snack
        }
    }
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

extension MealType: Identifiable {
    public var id: String { rawValue }
}
