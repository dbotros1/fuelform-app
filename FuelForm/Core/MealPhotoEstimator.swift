import Foundation
import Vision

/// One estimated food item produced from a meal photo.
///
/// Grams is the single stored truth: calories and macros are always
/// derived from `per100g * (grams / 100.0)` so adjusting the amount
/// before saving never introduces rounding drift.
public struct PhotoMealEstimateItem: Identifiable, Equatable {
    public let id: UUID
    public var name: String
    /// Canonical portion weight in grams.
    public var grams: Double
    /// Nutrient density per 100 grams.
    public let per100g: NutrientSet
    /// Classifier confidence in 0...1.
    public let confidence: Double

    public init(id: UUID = UUID(),
                name: String,
                grams: Double,
                per100g: NutrientSet,
                confidence: Double) {
        self.id = id
        self.name = name
        self.grams = max(0, grams)
        self.per100g = per100g
        self.confidence = confidence
    }

    /// Nutrients derived cleanly from canonical grams.
    public var nutrients: NutrientSet {
        per100g * (max(0, grams) / 100.0)
    }

    /// Creates a SwiftData FoodEntry storing canonical grams via
    /// `servings = grams / 100.0` (matching EditFoodEntryView and
    /// RecentFood's grams-recovery contract).
    public func makeFoodEntry(meal: MealType,
                              date: Date,
                              calendar: Calendar = .current) -> FoodEntry {
        let e = FoodEntry()
        e.date = date
        e.dayStart = calendar.startOfDay(for: date)
        e.mealRaw = meal.rawValue
        e.name = name
        e.servings = grams / 100.0
        e.setNutrients(nutrients)
        e.source = "photo"
        return e
    }
}

/// On-device meal photo estimator powered by Apple Vision.
///
/// Runs completely on device with zero external API keys or paid
/// services. Vision classifies visible food items, maps recognized
/// foods to USDA-typical per-100g nutrition profiles with a sensible
/// default gram portion, and lets the user adjust grams before saving.
public enum MealPhotoEstimator {

    private struct FoodProfile {
        let key: String
        let displayName: String
        let aliases: [String]
        let defaultGrams: Double
        let per100g: NutrientSet
    }

    /// USDA-typical per-100g nutrition profiles for common meal foods.
    private static let catalog: [FoodProfile] = [
        FoodProfile(
            key: "chicken",
            displayName: "Grilled Chicken",
            aliases: ["chicken", "grilled_chicken", "poultry", "chicken_breast", "roast_chicken"],
            defaultGrams: 150,
            per100g: NutrientSet(calories: 165, protein: 31, carbs: 0, fat: 3.6, fiber: 0, sugar: 0, sodium: 74, waterML: 65)
        ),
        FoodProfile(
            key: "salmon",
            displayName: "Salmon",
            aliases: ["salmon", "fish", "seafood", "tuna", "grilled_salmon"],
            defaultGrams: 140,
            per100g: NutrientSet(calories: 208, protein: 20, carbs: 0, fat: 13, fiber: 0, sugar: 0, sodium: 59, waterML: 65)
        ),
        FoodProfile(
            key: "steak",
            displayName: "Beef Steak",
            aliases: ["steak", "beef", "meat", "roast_beef", "ribeye"],
            defaultGrams: 170,
            per100g: NutrientSet(calories: 250, protein: 26, carbs: 0, fat: 15, fiber: 0, sugar: 0, sodium: 72, waterML: 58)
        ),
        FoodProfile(
            key: "rice",
            displayName: "Cooked Rice",
            aliases: ["rice", "white_rice", "brown_rice", "fried_rice", "grain"],
            defaultGrams: 160,
            per100g: NutrientSet(calories: 130, protein: 2.7, carbs: 28, fat: 0.3, fiber: 0.4, sugar: 0.1, sodium: 1, waterML: 68)
        ),
        FoodProfile(
            key: "broccoli",
            displayName: "Broccoli",
            aliases: ["broccoli", "vegetable", "green_vegetable", "greens", "asparagus", "spinach"],
            defaultGrams: 100,
            per100g: NutrientSet(calories: 35, protein: 2.4, carbs: 7.2, fat: 0.4, fiber: 3.3, sugar: 1.4, sodium: 41, waterML: 89)
        ),
        FoodProfile(
            key: "salad",
            displayName: "Mixed Salad",
            aliases: ["salad", "lettuce", "caesar_salad", "greek_salad", "garden_salad"],
            defaultGrams: 150,
            per100g: NutrientSet(calories: 45, protein: 2.0, carbs: 6.0, fat: 1.5, fiber: 2.5, sugar: 2.5, sodium: 90, waterML: 88)
        ),
        FoodProfile(
            key: "egg",
            displayName: "Eggs",
            aliases: ["egg", "eggs", "fried_egg", "scrambled_eggs", "omelette", "omelet"],
            defaultGrams: 100,
            per100g: NutrientSet(calories: 143, protein: 12.6, carbs: 0.7, fat: 9.5, fiber: 0, sugar: 0.4, sodium: 142, waterML: 76)
        ),
        FoodProfile(
            key: "pasta",
            displayName: "Pasta",
            aliases: ["pasta", "spaghetti", "noodle", "noodles", "macaroni", "penne"],
            defaultGrams: 180,
            per100g: NutrientSet(calories: 158, protein: 5.8, carbs: 31, fat: 0.9, fiber: 1.8, sugar: 0.6, sodium: 1, waterML: 62)
        ),
        FoodProfile(
            key: "bread",
            displayName: "Bread",
            aliases: ["bread", "toast", "bagel", "roll", "bun", "croissant"],
            defaultGrams: 60,
            per100g: NutrientSet(calories: 265, protein: 9.0, carbs: 49, fat: 3.2, fiber: 2.7, sugar: 5.0, sodium: 491, waterML: 36)
        ),
        FoodProfile(
            key: "sandwich",
            displayName: "Sandwich",
            aliases: ["sandwich", "sub", "wrap", "panini", "club_sandwich"],
            defaultGrams: 200,
            per100g: NutrientSet(calories: 230, protein: 13, carbs: 26, fat: 8.5, fiber: 2.2, sugar: 3.5, sodium: 520, waterML: 50)
        ),
        FoodProfile(
            key: "burger",
            displayName: "Burger",
            aliases: ["burger", "hamburger", "cheeseburger"],
            defaultGrams: 215,
            per100g: NutrientSet(calories: 260, protein: 15, carbs: 22, fat: 12.5, fiber: 1.3, sugar: 4.5, sodium: 480, waterML: 48)
        ),
        FoodProfile(
            key: "pizza",
            displayName: "Pizza",
            aliases: ["pizza", "cheese_pizza", "pepperoni_pizza"],
            defaultGrams: 200,
            per100g: NutrientSet(calories: 266, protein: 11, carbs: 33, fat: 10, fiber: 2.3, sugar: 3.6, sodium: 598, waterML: 43)
        ),
        FoodProfile(
            key: "fries",
            displayName: "French Fries",
            aliases: ["fries", "french_fries", "potato", "potatoes", "baked_potato", "sweet_potato"],
            defaultGrams: 130,
            per100g: NutrientSet(calories: 274, protein: 3.4, carbs: 36, fat: 13.1, fiber: 3.8, sugar: 0.3, sodium: 210, waterML: 45)
        ),
        FoodProfile(
            key: "avocado",
            displayName: "Avocado",
            aliases: ["avocado", "guacamole"],
            defaultGrams: 75,
            per100g: NutrientSet(calories: 160, protein: 2.0, carbs: 8.5, fat: 14.7, fiber: 6.7, sugar: 0.7, sodium: 7, waterML: 73)
        ),
        FoodProfile(
            key: "oatmeal",
            displayName: "Oatmeal",
            aliases: ["oatmeal", "oats", "porridge", "cereal", "granola"],
            defaultGrams: 230,
            per100g: NutrientSet(calories: 71, protein: 2.5, carbs: 12, fat: 1.5, fiber: 1.7, sugar: 0.3, sodium: 49, waterML: 84)
        ),
        FoodProfile(
            key: "yogurt",
            displayName: "Greek Yogurt",
            aliases: ["yogurt", "greek_yogurt", "parfait"],
            defaultGrams: 170,
            per100g: NutrientSet(calories: 73, protein: 10, carbs: 3.6, fat: 1.9, fiber: 0, sugar: 3.2, sodium: 36, waterML: 81)
        ),
        FoodProfile(
            key: "fruit",
            displayName: "Fresh Fruit",
            aliases: ["banana", "apple", "orange", "strawberry", "berries", "berry", "fruit", "grapes", "mango"],
            defaultGrams: 140,
            per100g: NutrientSet(calories: 65, protein: 0.8, carbs: 16, fat: 0.3, fiber: 2.5, sugar: 11, sodium: 1, waterML: 82)
        ),
        FoodProfile(
            key: "soup",
            displayName: "Soup",
            aliases: ["soup", "stew", "chili", "broth", "ramen"],
            defaultGrams: 250,
            per100g: NutrientSet(calories: 75, protein: 4.5, carbs: 9.0, fat: 2.2, fiber: 1.4, sugar: 1.8, sodium: 340, waterML: 82)
        ),
        FoodProfile(
            key: "taco",
            displayName: "Tacos",
            aliases: ["taco", "tacos", "burrito", "quesadilla"],
            defaultGrams: 180,
            per100g: NutrientSet(calories: 226, protein: 11, carbs: 21, fat: 11, fiber: 3.0, sugar: 1.8, sodium: 420, waterML: 55)
        ),
        FoodProfile(
            key: "sushi",
            displayName: "Sushi",
            aliases: ["sushi", "sashimi", "maki"],
            defaultGrams: 180,
            per100g: NutrientSet(calories: 150, protein: 6.5, carbs: 26, fat: 2.0, fiber: 0.8, sugar: 3.2, sodium: 380, waterML: 64)
        ),
        FoodProfile(
            key: "coffee",
            displayName: "Coffee",
            aliases: ["coffee", "espresso", "latte", "cappuccino"],
            defaultGrams: 240,
            per100g: NutrientSet(calories: 2, protein: 0.1, carbs: 0, fat: 0, fiber: 0, sugar: 0, sodium: 2, waterML: 99)
        ),
    ]

    /// Deterministic mapping from Vision classification labels to
    /// editable gram-based meal items. Non-food labels are ignored so
    /// unknown images never invent fake foods.
    public static func estimate(
        fromLabels labels: [(identifier: String, confidence: Float)],
        minConfidence: Float = 0.15,
        maxItems: Int = 5
    ) -> [PhotoMealEstimateItem] {
        var matched: [String: PhotoMealEstimateItem] = [:]
        var orderedKeys: [String] = []

        let sorted = labels
            .filter { $0.confidence >= minConfidence }
            .sorted { $0.confidence > $1.confidence }

        for entry in sorted {
            let normalized = entry.identifier
                .lowercased()
                .replacingOccurrences(of: " ", with: "_")
            let tokens = Set(normalized.split(separator: "_").map(String.init))

            guard let profile = catalog.first(where: { profile in
                profile.aliases.contains(normalized)
                    || profile.aliases.contains(where: { alias in
                        !alias.contains("_") && tokens.contains(alias)
                    })
            }) else {
                continue
            }

            if matched[profile.key] == nil {
                matched[profile.key] = PhotoMealEstimateItem(
                    name: profile.displayName,
                    grams: profile.defaultGrams,
                    per100g: profile.per100g,
                    confidence: Double(entry.confidence)
                )
                orderedKeys.append(profile.key)
                if orderedKeys.count >= maxItems { break }
            }
        }

        return orderedKeys.compactMap { matched[$0] }
    }

    /// Runs on-device Vision image classification on meal photo bytes
    /// and returns editable gram-based food items.
    public static func estimate(from imageData: Data) async -> [PhotoMealEstimateItem] {
        guard !imageData.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let request = VNClassifyImageRequest()
            let handler = VNImageRequestHandler(data: imageData, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return []
            }
            let observations = (request.results ?? []).map {
                (identifier: $0.identifier, confidence: $0.confidence)
            }
            return estimate(fromLabels: observations)
        }.value
    }
}
