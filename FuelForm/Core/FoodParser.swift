import Foundation

/// Parses free-text food logs ("2 eggs and toast", "1/2 cup rice",
/// "200g chicken breast") into items with nutrient totals.
///
/// Nutrients come from a small built-in table of common foods with
/// USDA-typical values per standard portion. Foods that are not in the
/// table are returned with zero nutrients and confidence 0 — the parser
/// never invents numbers for a food it does not know.
public enum FoodParser {

    // MARK: - Public API

    /// Parses a food log. Items are split on commas, " and ", " with ",
    /// and "&". Empty or garbage input returns an empty array.
    public static func parse(_ text: String) -> [ParsedFoodItem] {
        let lowered = text.lowercased()
        if lowered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }

        var chunks: [String] = []
        for byComma in lowered.components(separatedBy: ",") {
            var parts = [byComma]
            for separator in [" and ", " with ", " & ", " + "] {
                parts = parts.flatMap { $0.components(separatedBy: separator) }
            }
            chunks.append(contentsOf: parts)
        }

        // Dictation can put a comma inside a food name ("egg, whites").
        // A chunk that is only "white" or "whites" joins the chunk before
        // it when that one ends with "egg" or "eggs".
        var merged: [String] = []
        for chunk in chunks {
            let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed == "whites" || trimmed == "white"), let last = merged.last {
                let lastTrimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
                if lastTrimmed.hasSuffix("egg") || lastTrimmed.hasSuffix("eggs") {
                    merged[merged.count - 1] = lastTrimmed + " " + trimmed
                    continue
                }
            }
            merged.append(chunk)
        }

        var items: [ParsedFoodItem] = []
        for chunk in merged {
            if let item = parseChunk(chunk) {
                items.append(item)
            }
        }
        return items
    }

    // MARK: - Common foods table

    /// One row of the built-in foods table. Nutrient values are per one
    /// standard serving, as documented in `portionNote`.
    private struct FoodInfo {
        let key: String
        let displayName: String
        /// How many `servingUnit`s make one serving (e.g. 2 tbsp peanut butter).
        let servingQuantity: Double
        let servingUnit: String
        /// Approximate weight of one serving, used to scale gram quantities.
        let gramsPerServing: Double
        let nutrients: NutrientSet
        let portionNote: String
    }

    // Nutrient order in each literal: calories, protein, carbs, fat,
    // fiber, sugar, sodium (mg), water (ml).
    private static let foods: [FoodInfo] = [
        // 1 large egg (50 g)
        FoodInfo(key: "egg", displayName: "Egg", servingQuantity: 1, servingUnit: "egg",
                 gramsPerServing: 50,
                 nutrients: NutrientSet(calories: 70, protein: 6, carbs: 0, fat: 5, fiber: 0, sugar: 0, sodium: 70, waterML: 0),
                 portionNote: "1 large egg"),
        // 1 slice of toast (25 g)
        FoodInfo(key: "toast", displayName: "Toast", servingQuantity: 1, servingUnit: "slice",
                 gramsPerServing: 25,
                 nutrients: NutrientSet(calories: 80, protein: 3, carbs: 14, fat: 1, fiber: 1, sugar: 1, sodium: 140, waterML: 0),
                 portionNote: "1 slice toasted bread"),
        // 1 tablespoon butter (14 g)
        FoodInfo(key: "butter", displayName: "Butter", servingQuantity: 1, servingUnit: "tbsp",
                 gramsPerServing: 14,
                 nutrients: NutrientSet(calories: 100, protein: 0, carbs: 0, fat: 12, fiber: 0, sugar: 0, sodium: 90, waterML: 0),
                 portionNote: "1 tbsp"),
        // 1 cup black coffee (240 ml)
        FoodInfo(key: "black coffee", displayName: "Black Coffee", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 240,
                 nutrients: NutrientSet(calories: 2, protein: 0, carbs: 0, fat: 0, fiber: 0, sugar: 0, sodium: 5, waterML: 240),
                 portionNote: "1 cup, unsweetened"),
        // 1 cup plain brewed coffee (240 ml)
        FoodInfo(key: "coffee", displayName: "Coffee", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 240,
                 nutrients: NutrientSet(calories: 2, protein: 0, carbs: 0, fat: 0, fiber: 0, sugar: 0, sodium: 5, waterML: 240),
                 portionNote: "1 cup, plain brewed"),
        // 1 cup cooked white rice (186 g)
        FoodInfo(key: "rice", displayName: "Rice", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 186,
                 nutrients: NutrientSet(calories: 205, protein: 4, carbs: 45, fat: 0, fiber: 1, sugar: 0, sodium: 5, waterML: 0),
                 portionNote: "1 cup cooked"),
        // 1 cooked chicken breast (172 g)
        FoodInfo(key: "chicken breast", displayName: "Chicken Breast", servingQuantity: 1, servingUnit: "breast",
                 gramsPerServing: 172,
                 nutrients: NutrientSet(calories: 280, protein: 53, carbs: 0, fat: 6, fiber: 0, sugar: 0, sodium: 200, waterML: 0),
                 portionNote: "1 breast, cooked"),
        // 1 medium banana (118 g)
        FoodInfo(key: "banana", displayName: "Banana", servingQuantity: 1, servingUnit: "banana",
                 gramsPerServing: 118,
                 nutrients: NutrientSet(calories: 105, protein: 1, carbs: 27, fat: 0, fiber: 3, sugar: 14, sodium: 0, waterML: 0),
                 portionNote: "1 medium"),
        // 1 medium apple (182 g)
        FoodInfo(key: "apple", displayName: "Apple", servingQuantity: 1, servingUnit: "apple",
                 gramsPerServing: 182,
                 nutrients: NutrientSet(calories: 95, protein: 0, carbs: 25, fat: 0, fiber: 4, sugar: 19, sodium: 0, waterML: 0),
                 portionNote: "1 medium"),
        // 1 cup whole milk (244 g)
        FoodInfo(key: "milk", displayName: "Milk", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 244,
                 nutrients: NutrientSet(calories: 150, protein: 8, carbs: 12, fat: 8, fiber: 0, sugar: 12, sodium: 105, waterML: 0),
                 portionNote: "1 cup whole milk"),
        // 1 cup cooked oatmeal (234 g)
        FoodInfo(key: "oatmeal", displayName: "Oatmeal", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 234,
                 nutrients: NutrientSet(calories: 150, protein: 5, carbs: 27, fat: 3, fiber: 4, sugar: 1, sodium: 10, waterML: 0),
                 portionNote: "1 cup cooked"),
        // 2 tablespoons peanut butter (32 g)
        FoodInfo(key: "peanut butter", displayName: "Peanut Butter", servingQuantity: 2, servingUnit: "tbsp",
                 gramsPerServing: 32,
                 nutrients: NutrientSet(calories: 190, protein: 7, carbs: 8, fat: 16, fiber: 2, sugar: 3, sodium: 140, waterML: 0),
                 portionNote: "2 tbsp"),
        // 1 oz cheddar cheese (28 g)
        FoodInfo(key: "cheddar cheese", displayName: "Cheddar Cheese", servingQuantity: 1, servingUnit: "oz",
                 gramsPerServing: 28,
                 nutrients: NutrientSet(calories: 110, protein: 7, carbs: 0, fat: 9, fiber: 0, sugar: 0, sodium: 180, waterML: 0),
                 portionNote: "1 oz"),
        // 1 cooked ground beef patty, 80% lean (113 g)
        FoodInfo(key: "ground beef", displayName: "Ground Beef", servingQuantity: 1, servingUnit: "patty",
                 gramsPerServing: 113,
                 nutrients: NutrientSet(calories: 280, protein: 26, carbs: 0, fat: 20, fiber: 0, sugar: 0, sodium: 75, waterML: 0),
                 portionNote: "1 patty, 80% lean, cooked"),
        // 1 cooked salmon fillet (154 g)
        FoodInfo(key: "salmon", displayName: "Salmon", servingQuantity: 1, servingUnit: "fillet",
                 gramsPerServing: 154,
                 nutrients: NutrientSet(calories: 310, protein: 40, carbs: 0, fat: 14, fiber: 0, sugar: 0, sodium: 90, waterML: 0),
                 portionNote: "1 fillet, cooked"),
        // 1 cup broccoli florets (91 g)
        FoodInfo(key: "broccoli", displayName: "Broccoli", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 91,
                 nutrients: NutrientSet(calories: 30, protein: 2, carbs: 6, fat: 0, fiber: 2, sugar: 2, sodium: 30, waterML: 0),
                 portionNote: "1 cup florets"),
        // 1 cup cooked pasta (140 g)
        FoodInfo(key: "pasta", displayName: "Pasta", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 140,
                 nutrients: NutrientSet(calories: 220, protein: 8, carbs: 43, fat: 1, fiber: 3, sugar: 1, sodium: 0, waterML: 0),
                 portionNote: "1 cup cooked"),
        // 1 slice of bread (25 g)
        FoodInfo(key: "bread", displayName: "Bread", servingQuantity: 1, servingUnit: "slice",
                 gramsPerServing: 25,
                 nutrients: NutrientSet(calories: 75, protein: 3, carbs: 14, fat: 1, fiber: 1, sugar: 1, sodium: 140, waterML: 0),
                 portionNote: "1 slice"),
        // 1 container plain nonfat Greek yogurt (170 g)
        FoodInfo(key: "yogurt", displayName: "Yogurt", servingQuantity: 1, servingUnit: "container",
                 gramsPerServing: 170,
                 nutrients: NutrientSet(calories: 100, protein: 17, carbs: 6, fat: 0, fiber: 0, sugar: 6, sodium: 60, waterML: 0),
                 portionNote: "1 container Greek, plain nonfat"),
        // 1 oz almonds (28 g)
        FoodInfo(key: "almond", displayName: "Almonds", servingQuantity: 1, servingUnit: "oz",
                 gramsPerServing: 28,
                 nutrients: NutrientSet(calories: 160, protein: 6, carbs: 6, fat: 14, fiber: 4, sugar: 1, sodium: 0, waterML: 0),
                 portionNote: "1 oz"),
        // 1 cup orange juice (248 g)
        FoodInfo(key: "orange juice", displayName: "Orange Juice", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 248,
                 nutrients: NutrientSet(calories: 110, protein: 2, carbs: 26, fat: 0, fiber: 0, sugar: 21, sodium: 2, waterML: 0),
                 portionNote: "1 cup"),
        // 1 large egg white (33 g)
        FoodInfo(key: "egg white", displayName: "Egg Whites", servingQuantity: 1, servingUnit: "white",
                 gramsPerServing: 33,
                 nutrients: NutrientSet(calories: 17, protein: 3.6, carbs: 0.2, fat: 0.1, fiber: 0, sugar: 0.2, sodium: 55, waterML: 0),
                 portionNote: "1 large egg white"),
        // 1 cup raspberries (123 g)
        FoodInfo(key: "raspberry", displayName: "Raspberries", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 123,
                 nutrients: NutrientSet(calories: 64, protein: 1.5, carbs: 14.7, fat: 0.8, fiber: 8, sugar: 5.4, sodium: 1, waterML: 0),
                 portionNote: "1 cup"),
        // 1 cup blueberries (148 g)
        FoodInfo(key: "blueberry", displayName: "Blueberries", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 148,
                 nutrients: NutrientSet(calories: 84, protein: 1.1, carbs: 21.4, fat: 0.5, fiber: 3.6, sugar: 14.7, sodium: 1, waterML: 0),
                 portionNote: "1 cup"),
        // 1 cup sliced strawberries (152 g)
        FoodInfo(key: "strawberry", displayName: "Strawberries", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 152,
                 nutrients: NutrientSet(calories: 49, protein: 1, carbs: 11.7, fat: 0.5, fiber: 3, sugar: 7.4, sodium: 2, waterML: 0),
                 portionNote: "1 cup sliced"),
        // 1 cup raw spinach (30 g)
        FoodInfo(key: "spinach", displayName: "Spinach", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 30,
                 nutrients: NutrientSet(calories: 7, protein: 0.9, carbs: 1.1, fat: 0.1, fiber: 0.7, sugar: 0.1, sodium: 24, waterML: 0),
                 portionNote: "1 cup raw"),
        // 1 medium tomato (123 g)
        FoodInfo(key: "tomato", displayName: "Tomato", servingQuantity: 1, servingUnit: "tomato",
                 gramsPerServing: 123,
                 nutrients: NutrientSet(calories: 22, protein: 1.1, carbs: 4.8, fat: 0.2, fiber: 1.5, sugar: 3.2, sodium: 6, waterML: 0),
                 portionNote: "1 medium"),
        // 1 oz feta cheese (28 g)
        FoodInfo(key: "feta", displayName: "Feta Cheese", servingQuantity: 1, servingUnit: "oz",
                 gramsPerServing: 28,
                 nutrients: NutrientSet(calories: 75, protein: 4, carbs: 1.2, fat: 6, fiber: 0, sugar: 1.4, sodium: 316, waterML: 0),
                 portionNote: "1 oz"),
        // 1 tsp hot sauce (5 g)
        FoodInfo(key: "hot sauce", displayName: "Hot Sauce", servingQuantity: 1, servingUnit: "tsp",
                 gramsPerServing: 5,
                 nutrients: NutrientSet(calories: 1, protein: 0, carbs: 0, fat: 0, fiber: 0, sugar: 0, sodium: 124, waterML: 0),
                 portionNote: "1 tsp"),
        // 1 cup water (240 ml)
        FoodInfo(key: "water", displayName: "Water", servingQuantity: 1, servingUnit: "cup",
                 gramsPerServing: 240,
                 nutrients: NutrientSet(calories: 0, protein: 0, carbs: 0, fat: 0, fiber: 0, sugar: 0, sodium: 0, waterML: 240),
                 portionNote: "1 cup"),
    ]

    /// Alternate names that map to a table row.
    private static let synonyms: [String: String] = [
        "chicken": "chicken breast",
        "cheese": "cheddar cheese",
        "beef": "ground beef",
        "oj": "orange juice",
        "pb": "peanut butter",
        "oats": "oatmeal",
        "spaghetti": "pasta",
        "noodles": "pasta",
        "white": "egg white",
        "sriracha": "hot sauce",
    ]

    private static func food(forKey key: String) -> FoodInfo? {
        return foods.first { $0.key == key }
    }

    /// Finds a table row for a cleaned food phrase. Longest keys win so
    /// "black coffee" beats "coffee" and "peanut butter" beats "butter".
    private static func matchFood(_ phrase: String) -> FoodInfo? {
        let cleaned = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let singular = cleaned
            .split(separator: " ")
            .map { singularize(String($0)) }
            .joined(separator: " ")
        let candidates = (cleaned == singular) ? [cleaned] : [cleaned, singular]
        let longestFirst = foods.sorted { $0.key.count > $1.key.count }
        // Longest key first across both spellings, so "egg whites"
        // (singular "egg white") finds Egg Whites before plain Egg.
        for food in longestFirst {
            if candidates.contains(where: { containsWords($0, food.key) }) {
                return food
            }
        }
        for candidate in candidates {
            if let key = synonyms[candidate], let food = food(forKey: key) {
                return food
            }
            for (synonym, key) in synonyms {
                if containsWords(candidate, synonym), let food = food(forKey: key) {
                    return food
                }
            }
        }
        return nil
    }

    /// True when `phrase` holds `words` as whole words, so "pb" never
    /// matches inside "raspberries" and "egg" never inside "eggplant".
    private static func containsWords(_ phrase: String, _ words: String) -> Bool {
        let padded = " " + phrase.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ") + " "
        return padded.contains(" " + words + " ")
    }

    private static func singularize(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 {
            return String(word.dropLast(3)) + "y"
        }
        if word.hasSuffix("oes"), word.count > 4 {
            return String(word.dropLast(2))
        }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 1 {
            return String(word.dropLast())
        }
        return word
    }

    // MARK: - Chunk parsing

    private static func parseChunk(_ rawChunk: String) -> ParsedFoodItem? {
        var working = rawChunk.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty { return nil }
        guard working.contains(where: { $0.isLetter }) else { return nil }

        var grams: Double? = nil
        var unit: String? = nil
        var quantity: Double? = nil

        // Weight/volume written as a number plus g/ml: "200g chicken breast".
        if let found = findGrams(in: working) {
            grams = found.value
            unit = found.unit
            quantity = found.value
            working.removeSubrange(found.range)
            working = collapseSpaces(working)
        }

        // Leading quantity: "2", "1.5", "1/2", "1 1/2", "a", "an", "two".
        if quantity == nil, let found = leadingQuantity(in: working) {
            quantity = found.value
            working = String(working[found.range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }

        // A unit word right after the quantity: "cup", "tbsp", "oz", ...
        if grams == nil, let found = leadingUnit(in: working) {
            unit = found.unit
            working = String(working[found.range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }

        if working.hasPrefix("of ") {
            working = String(working.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }

        let phrase = working.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return nil }

        // Clamp absurd quantities ("99999 eggs") to a sane ceiling so
        // a typo cannot create a seven-million-calorie log entry; the
        // confirm screen still shows the clamped amount for editing.
        let quantityValue = min(quantity ?? 1, 999)

        guard let food = matchFood(phrase) else {
            // Unknown food: report it, but never invent nutrient numbers.
            return ParsedFoodItem(
                name: titleCasePhrase(phrase),
                quantity: quantityValue,
                unit: unit,
                nutrients: NutrientSet(),
                confidence: 0
            )
        }

        // Scale the per-serving nutrients to the parsed quantity.
        var factor: Double
        var approximate = false
        if let grams = grams {
            factor = grams / food.gramsPerServing
        } else if let unit = unit, unit == food.servingUnit {
            factor = quantityValue / food.servingQuantity
        } else if let unit = unit, unit == "serving" {
            factor = quantityValue
        } else if let unit = unit, let unitGrams = genericUnitGrams[unit] {
            factor = quantityValue * unitGrams / food.gramsPerServing
            approximate = true
        } else {
            // A plain count: "2 eggs" means two servings.
            factor = quantityValue
        }
        if !factor.isFinite || factor < 0 { factor = 0 }

        var confidence = 0.9
        if quantity == nil { confidence = 0.7 } // quantity was defaulted to 1
        if approximate { confidence = 0.7 }      // unit had to be converted

        return ParsedFoodItem(
            name: food.displayName,
            quantity: quantityValue,
            unit: unit,
            nutrients: scaled(food.nutrients, by: factor),
            confidence: confidence
        )
    }

    /// Approximate gram weights for units that do not match a food's own
    /// serving unit. Used only as a fallback; results are marked approximate.
    private static let genericUnitGrams: [String: Double] = [
        "cup": 240,
        "tbsp": 15,
        "tsp": 5,
        "oz": 28.35,
        "slice": 25,
        "glass": 240,
        "can": 355,
        "bottle": 500,
        "scoop": 30,
        "piece": 100,
    ]

    private static func scaled(_ nutrients: NutrientSet, by factor: Double) -> NutrientSet {
        return NutrientSet(
            calories: nutrients.calories * factor,
            protein: nutrients.protein * factor,
            carbs: nutrients.carbs * factor,
            fat: nutrients.fat * factor,
            fiber: nutrients.fiber * factor,
            sugar: nutrients.sugar * factor,
            sodium: nutrients.sodium * factor,
            waterML: nutrients.waterML * factor
        )
    }

    // MARK: - Quantity and unit scanning

    /// Finds "200g", "200 g", "200 grams", "250ml" anywhere in the text.
    private static func findGrams(in text: String) -> (value: Double, unit: String, range: Range<String.Index>)? {
        guard let regex = try? NSRegularExpression(
            pattern: "(\\d+(?:\\.\\d+)?)\\s*(grams?|g|ml)\\b",
            options: [.caseInsensitive]
        ) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)) else {
            return nil
        }
        guard let value = Double(nsText.substring(with: match.range(at: 1))),
              let range = Range(match.range, in: text) else { return nil }
        let unitText = nsText.substring(with: match.range(at: 2)).lowercased()
        return (value, unitText == "ml" ? "ml" : "g", range)
    }

    /// Parses a quantity at the very start of the text: a mixed fraction
    /// ("1 1/2"), a fraction ("1/2"), a number ("2", "1.5"), or a word
    /// ("a", "an", "half", "two", "dozen").
    private static func leadingQuantity(in text: String) -> (value: Double, range: Range<String.Index>)? {
        let patterns: [(pattern: String, value: (NSTextCheckingResult, NSString) -> Double?)] = [
            ("^(\\d+)\\s+(\\d+)\\s*/\\s*(\\d+)", { match, nsText in
                guard let whole = Double(nsText.substring(with: match.range(at: 1))),
                      let numerator = Double(nsText.substring(with: match.range(at: 2))),
                      let denominator = Double(nsText.substring(with: match.range(at: 3))),
                      denominator != 0 else { return nil }
                return whole + numerator / denominator
            }),
            ("^(\\d+)\\s*/\\s*(\\d+)", { match, nsText in
                guard let numerator = Double(nsText.substring(with: match.range(at: 1))),
                      let denominator = Double(nsText.substring(with: match.range(at: 2))),
                      denominator != 0 else { return nil }
                return numerator / denominator
            }),
            ("^(\\d+(?:\\.\\d+)?)", { match, nsText in
                return Double(nsText.substring(with: match.range(at: 1)))
            }),
        ]
        let nsText = text as NSString
        for entry in patterns {
            guard let regex = try? NSRegularExpression(pattern: entry.pattern) else { continue }
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
               let value = entry.value(match, nsText),
               let range = Range(match.range, in: text) {
                return (value, range)
            }
        }

        // Word quantities.
        let firstToken = text.split(separator: " ").first.map { String($0) } ?? ""
        let wordValues: [String: Double] = [
            "a": 1, "an": 1,
            "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
            "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
            "twelve": 12, "dozen": 12, "half": 0.5,
        ]
        if let value = wordValues[firstToken] {
            var endIndex = text.index(text.startIndex, offsetBy: firstToken.count)
            if firstToken == "half" {
                // "half an apple" / "half a cup": skip the article.
                let rest = String(text[endIndex...]).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix("an ") || rest.hasPrefix("a ") {
                    let skip = rest.hasPrefix("an ") ? 3 : 2
                    let consumed = text.count - rest.count + skip
                    endIndex = text.index(text.startIndex, offsetBy: consumed)
                }
            }
            return (value, text.startIndex..<endIndex)
        }
        return nil
    }

    /// Recognizes a unit word at the start of the text and returns its
    /// normalized (singular, lowercase) form.
    private static func leadingUnit(in text: String) -> (unit: String, range: Range<String.Index>)? {
        let units: [String: String] = [
            "cup": "cup", "cups": "cup",
            "tbsp": "tbsp", "tablespoon": "tbsp", "tablespoons": "tbsp",
            "tsp": "tsp", "teaspoon": "tsp", "teaspoons": "tsp",
            "oz": "oz", "ounce": "oz", "ounces": "oz",
            "slice": "slice", "slices": "slice",
            "piece": "piece", "pieces": "piece",
            "glass": "glass", "glasses": "glass",
            "can": "can", "cans": "can",
            "bottle": "bottle", "bottles": "bottle",
            "scoop": "scoop", "scoops": "scoop",
            "serving": "serving", "servings": "serving",
        ]
        guard let token = text.split(separator: " ").first else { return nil }
        let tokenString = String(token)
        guard let normalized = units[tokenString] else { return nil }
        let endIndex = text.index(text.startIndex, offsetBy: tokenString.count)
        return (normalized, text.startIndex..<endIndex)
    }

    // MARK: - Small helpers

    private static func collapseSpaces(_ text: String) -> String {
        return text
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }

    private static func titleCasePhrase(_ phrase: String) -> String {
        return phrase
            .split(separator: " ")
            .map { word -> String in
                guard let first = word.first else { return "" }
                return String(first).uppercased() + String(word.dropFirst())
            }
            .joined(separator: " ")
    }
}
