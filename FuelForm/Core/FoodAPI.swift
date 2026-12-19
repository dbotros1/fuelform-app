import Foundation

// MARK: - Public models

public struct FoodSearchResult: Identifiable, Equatable {
    public let id: String            // "usda:<fdcId>" or "off:<barcode>"
    public let name: String
    public let brand: String?
    public let barcode: String?
    public let per100g: NutrientSet  // nutrients per 100 g (or 100 ml)
    public let servingDescription: String?  // e.g. "1 sandwich (250 g)" when known
    public let servingGrams: Double?

    public init(
        id: String,
        name: String,
        brand: String?,
        barcode: String?,
        per100g: NutrientSet,
        servingDescription: String?,
        servingGrams: Double?
    ) {
        self.id = id
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.per100g = per100g
        self.servingDescription = servingDescription
        self.servingGrams = servingGrams
    }
}

extension FoodSearchResult {
    /// "Cooked" or "Raw" when the food's name says so (USDA generic
    /// foods do: "Chicken, breast, meat only, cooked, roasted"),
    /// otherwise nil. Shown in search so the right one gets picked.
    public var preparation: String? {
        let words = Set(name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        let cooked: Set<String> = ["cooked", "roasted", "grilled", "braised", "boiled", "baked",
                                   "fried", "broiled", "stewed", "steamed", "poached", "sauteed",
                                   "rotisserie", "smoked"]
        if !words.isDisjoint(with: cooked) { return "Cooked" }
        if words.contains("raw") || words.contains("uncooked") || words.contains("dry") { return "Raw" }
        return nil
    }
}

public enum FoodAPIError: Error {
    case network
    case decoding
    case notFound
    case rateLimited
}

// MARK: - FoodAPI

public enum FoodAPI {

    /// USDA FoodData Central API key. The real key is a build-time
    /// secret: the Codemagic variable USDA_API_KEY expands into the
    /// FDCAPIKey Info.plist entry at build time and never lives in
    /// the repo. With no key set (local and CI test builds), the
    /// shared, rate-limited "DEMO_KEY" is used.
    public static let usdaAPIKey: String = {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "FDCAPIKey") as? String) ?? ""
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return (key.isEmpty || key.hasPrefix("$(")) ? "DEMO_KEY" : key
    }()

    private static let usdaSearchEndpoint = "https://api.nal.usda.gov/fdc/v1/foods/search"
    private static let offSearchEndpoint = "https://world.openfoodfacts.org/cgi/search.pl"
    private static let offProductEndpoint = "https://world.openfoodfacts.org/api/v2/product"

    private static let offFields = "code,product_name,brands,nutriments,serving_size,serving_quantity"

    // MARK: Search

    /// Searches USDA FoodData Central and Open Food Facts concurrently.
    /// USDA results come first; duplicates (same lowercase name + brand) are dropped.
    /// If one source fails, results from the other are still returned.
    /// Throws only when both sources fail.
    ///
    /// Round 11 (build 46 evidence): a both-sources-failed round is
    /// retried up to 3 attempts total (2 s, then 4 s between rounds)
    /// before throwing. Build 46's FoodSearchUITests both ended on
    /// the "Search failed" error text — both providers had thrown on
    /// the single attempt: Open Food Facts now intermittently answers
    /// search with an HTTP 503 account-wall page instead of JSON
    /// (proven live: roughly half of identical requests), and USDA's
    /// shared DEMO_KEY is per-IP rate-limited, so a shared CI egress
    /// IP can be throttled at the same moment. One unlucky round made
    /// search look dead; a successful round — including a genuinely
    /// empty one — still returns immediately, one source down still
    /// returns the other's results, and persistently-down sources
    /// still throw after the last attempt.
    public static func search(query: String) async throws -> [FoodSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var lastError: Error = FoodAPIError.network
        for attempt in 0..<3 {
            do {
                return try await searchOnce(query: trimmed)
            } catch {
                lastError = error
                if attempt < 2 {
                    let delay: UInt64 = attempt == 0 ? 2_000_000_000 : 4_000_000_000
                    try? await Task.sleep(nanoseconds: delay)
                }
            }
        }
        throw lastError
    }

    /// One concurrent round against both sources.
    ///
    /// Generic USDA foods (Foundation and SR Legacy) come first: they
    /// are the ones that say "cooked" or "raw", which changes calories
    /// a lot for meat, rice and pasta. Then one result per food name:
    /// twenty brands of "CHICKEN BREAST" collapse to the first one.
    private static func searchOnce(query trimmed: String) async throws -> [FoodSearchResult] {
        async let genericResults = fetchUSDASearch(query: trimmed, dataTypes: ["Foundation", "SR Legacy"], pageSize: 8)
        async let usdaResults = fetchUSDASearch(query: trimmed)
        async let offResults = fetchOFFSearch(query: trimmed)

        var generic: [FoodSearchResult] = []
        var usda: [FoodSearchResult] = []
        var off: [FoodSearchResult] = []
        var usdaError: Error?
        var offError: Error?

        generic = (try? await genericResults) ?? []
        do { usda = try await usdaResults } catch { usdaError = error }
        do { off = try await offResults } catch { offError = error }

        if usdaError != nil && offError != nil && generic.isEmpty {
            throw usdaError ?? FoodAPIError.network
        }

        var seen = Set<String>()
        var merged: [FoodSearchResult] = []
        for result in generic + usda + off {
            if seen.insert(nameKey(result.name)).inserted {
                merged.append(result)
            }
        }
        return merged
    }

    // MARK: Barcode lookup

    /// Looks up a barcode on Open Food Facts first.
    /// Falls back to a USDA search by GTIN/UPC when OFF has no usable product.
    /// Throws `.notFound` when neither source knows the code.
    public static func lookupBarcode(_ code: String) async throws -> FoodSearchResult {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FoodAPIError.notFound }

        // The camera can read one package as UPC-A (12 digits) or
        // EAN-13 (the same code with a leading 0); try both forms.
        let variants = barcodeVariants(trimmed)
        // A lookup that never got an answer is a connection
        // problem, not a missing product; it is reported as such.
        var answered = false
        for variant in variants {
            do {
                return try await fetchOFFProduct(code: variant)
            } catch FoodAPIError.network {
                continue
            } catch {
                answered = true
            }
        }

        // Fallback: USDA search using the barcode as the GTIN/UPC query.
        // Only a result whose own barcode is this code counts; the
        // search is a text search, so its first hit can be an
        // unrelated food and must never be shown as a match.
        // One USDA query, in the 12 digit UPC-A form when there is
        // one: USDA files branded foods under their GTIN/UPC.
        for query in [variants.first(where: { $0.count == 12 }) ?? trimmed] {
            do {
                let candidates = try await fetchUSDASearch(query: query)
                answered = true
                if let match = candidates.first(where: { c in variants.contains { sameBarcode(c.barcode, $0) } }) {
                    return match
                }
            } catch FoodAPIError.network {
                continue
            } catch {
                answered = true
            }
        }
        throw answered ? FoodAPIError.notFound : FoodAPIError.network
    }

    /// The code as scanned, plus its UPC-A or EAN-13 twin. A
    /// UPC-E code (8 digits, small packages) is also expanded to
    /// the UPC-A form the databases file products under.
    public static func barcodeVariants(_ code: String) -> [String] {
        guard code.allSatisfy(\.isNumber) else { return [code] }
        if code.count == 12 { return [code, "0" + code] }
        if code.count == 13, code.hasPrefix("0") { return [code, String(code.dropFirst())] }
        if code.count == 8, let upcA = expandUPCE(code) { return [code, upcA, "0" + upcA] }
        return [code]
    }

    /// Expands an 8 digit UPC-E code to its 12 digit UPC-A form,
    /// or nil when the code is not UPC-E (number system 0 or 1).
    public static func expandUPCE(_ code: String) -> String? {
        let d = Array(code)
        guard d.count == 8, d.allSatisfy(\.isNumber), d[0] == "0" || d[0] == "1" else { return nil }
        let m = String(d[1...6])
        let x = Array(m)
        let body: String
        switch x[5] {
        case "0", "1", "2": body = "\(x[0])\(x[1])\(x[5])0000\(x[2])\(x[3])\(x[4])"
        case "3": body = "\(x[0])\(x[1])\(x[2])00000\(x[3])\(x[4])"
        case "4": body = "\(x[0])\(x[1])\(x[2])\(x[3])00000\(x[4])"
        default: body = "\(x[0])\(x[1])\(x[2])\(x[3])\(x[4])0000\(x[5])"
        }
        return "\(d[0])\(body)\(d[7])"
    }

    /// True when two barcodes name the same product, ignoring the
    /// leading zeros that separate UPC-A, EAN-13 and GTIN-14.
    public static func sameBarcode(_ a: String?, _ b: String?) -> Bool {
        func core(_ s: String?) -> String {
            let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let stripped = String(t.drop(while: { $0 == "0" }))
            return stripped
        }
        let ca = core(a), cb = core(b)
        return !ca.isEmpty && ca == cb
    }

    // MARK: Pure nutrient helpers (used by tests)

    /// Scales a per-100 g nutrient set to an arbitrary gram amount.
    public static func nutrients(per100g: NutrientSet, grams: Double) -> NutrientSet {
        let factor = clamp(grams) / 100.0
        return NutrientSet(
            calories: per100g.calories * factor,
            protein: per100g.protein * factor,
            carbs: per100g.carbs * factor,
            fat: per100g.fat * factor,
            fiber: per100g.fiber * factor,
            sugar: per100g.sugar * factor,
            sodium: per100g.sodium * factor,
            waterML: per100g.waterML * factor
        )
    }

    /// Nutrients for `servings` servings of a search result.
    /// Falls back to a 100 g serving when the result has no serving weight.
    public static func nutrients(forServing result: FoodSearchResult, servings: Double) -> NutrientSet {
        let gramsPerServing = result.servingGrams ?? 100
        return nutrients(per100g: result.per100g, grams: gramsPerServing * clamp(servings))
    }

    /// One Recent row rebuilt from a logged entry: the add-food
    /// result (true per-100 g nutrients, last logged grams as the
    /// serving) plus the exact calories that entry stored.
    public struct RecentLoggedFood: Equatable {
        public let result: FoodSearchResult
        public let loggedGrams: Double
        public let loggedCalories: Double

        public init(result: FoodSearchResult, loggedGrams: Double, loggedCalories: Double) {
            self.result = result
            self.loggedGrams = loggedGrams
            self.loggedCalories = loggedCalories
        }
    }

    /// Gram weight of a logged portion.
    ///
    /// Add food now stores `servings` as grams/100, so 150 g is
    /// 1.5 servings. Older custom-food logs stored servings as
    /// multiples of that food's own serving weight; when a custom
    /// serving is supplied, the interpretation whose calories
    /// match the logged total is used.
    public static func loggedGrams(
        servings: Double,
        nutrients: NutrientSet,
        customServingGrams: Double? = nil,
        customPer100g: NutrientSet? = nil
    ) -> Double {
        let count = servings > 0 && servings.isFinite ? servings : 1
        let asHundred = count * 100
        guard let customServing = customServingGrams, customServing > 0,
              abs(customServing - 100) > 0.01,
              let customPer100g else {
            return asHundred
        }
        let asCustom = count * customServing
        let kcalHundred = Self.nutrients(per100g: customPer100g, grams: asHundred).calories
        let kcalCustom = Self.nutrients(per100g: customPer100g, grams: asCustom).calories
        let logged = nutrients.calories
        if abs(kcalCustom - logged) <= abs(kcalHundred - logged) {
            return asCustom
        }
        return asHundred
    }

    /// Rebuilds a Recent result so the row shows the last logged
    /// calories and re-logging opens on that same gram amount.
    /// Per-100 g values are scaled back from the logged totals, so
    /// changing grams afterwards uses true density math (150 g of
    /// an 82 kcal/100 g food stays 123 kcal; 200 g is 164 kcal).
    public static func recentSearchResult(
        entryID: String,
        name: String,
        barcode: String?,
        servings: Double,
        nutrients: NutrientSet,
        customServingGrams: Double? = nil,
        customPer100g: NutrientSet? = nil
    ) -> RecentLoggedFood {
        let grams = loggedGrams(
            servings: servings,
            nutrients: nutrients,
            customServingGrams: customServingGrams,
            customPer100g: customPer100g
        )
        let safeGrams = grams > 0 ? grams : 100
        let per100g = nutrients * (100.0 / safeGrams)
        let gramsLabel = safeGrams == safeGrams.rounded()
            ? "\(Int(safeGrams.rounded())) g"
            : String(format: "%.1f g", safeGrams)
        let result = FoodSearchResult(
            id: "recent:\(entryID)",
            name: name,
            brand: nil,
            barcode: barcode,
            per100g: per100g,
            servingDescription: "As you last logged it · \(gramsLabel)",
            servingGrams: safeGrams
        )
        return RecentLoggedFood(
            result: result,
            loggedGrams: safeGrams,
            loggedCalories: nutrients.calories
        )
    }

    // MARK: - USDA

    /// Lowercased letters and digits only, so "CHICKEN BREAST",
    /// "Chicken breast" and "Chicken  Breast." are one food.
    static func nameKey(_ name: String) -> String {
        name.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    private static func fetchUSDASearch(
        query: String,
        dataTypes: [String] = ["Branded", "Foundation", "SR Legacy"],
        pageSize: Int = 15
    ) async throws -> [FoodSearchResult] {
        guard var components = URLComponents(string: usdaSearchEndpoint) else {
            throw FoodAPIError.network
        }
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "api_key", value: usdaAPIKey),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
        ] + dataTypes.map { URLQueryItem(name: "dataType", value: $0) }
        guard let url = components.url else { throw FoodAPIError.network }

        let response: USDASearchResponse = try await fetchJSON(url: url)
        return (response.foods ?? []).compactMap(mapUSDAFood)
    }

    private static func mapUSDAFood(_ food: USDAFood) -> FoodSearchResult? {
        let name = (food.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let brand = firstNonEmpty(food.brandName, food.brandOwner)
        let servingGrams = usdaServingGrams(food)
        let servingDescription = usdaServingDescription(food)

        let per100g: NutrientSet
        if let label = food.labelNutrients, label.hasAnyValue, let grams = servingGrams, grams > 0 {
            // Branded foods: labelNutrients are per serving — scale to per 100 g.
            per100g = scale(label.asNutrientSet, fromGrams: grams)
        } else if let nutrients = food.foodNutrients, !nutrients.isEmpty {
            // Foundation / SR Legacy (and Branded foodNutrients) are per 100 g.
            per100g = nutrientSet(fromUSDANutrients: nutrients)
        } else if let label = food.labelNutrients, label.hasAnyValue {
            // No usable serving weight: store the per-serving values as-is and
            // keep the serving weight so serving math still works.
            per100g = label.asNutrientSet
        } else {
            return nil
        }

        guard per100g.calories > 0 || per100g.protein > 0 else { return nil }

        return FoodSearchResult(
            id: "usda:\(food.fdcId)",
            name: name,
            brand: brand,
            barcode: firstNonEmpty(food.gtinUpc),
            per100g: per100g,
            servingDescription: servingDescription,
            servingGrams: servingGrams
        )
    }

    /// Serving weight in grams. "g" and "ml" are used directly (ml treated as
    /// grams); "oz" is converted; any other unit falls back to the raw numeric
    /// serving size so per-serving label values can still be scaled.
    private static func usdaServingGrams(_ food: USDAFood) -> Double? {
        guard let size = food.servingSize, size > 0 else { return nil }
        switch (food.servingSizeUnit ?? "").lowercased() {
        case "g", "gram", "grams", "ml", "milliliter", "milliliters", "":
            return size
        case "oz", "ounce", "ounces":
            return size * 28.3495
        default:
            return size
        }
    }

    private static func usdaServingDescription(_ food: USDAFood) -> String? {
        if let household = firstNonEmpty(food.householdServingFullText) {
            return household
        }
        if let size = food.servingSize, let unit = firstNonEmpty(food.servingSizeUnit) {
            let sizeText = size == size.rounded()
                ? String(Int(size))
                : String(size)
            return "\(sizeText) \(unit)"
        }
        return nil
    }

    private static func nutrientSet(fromUSDANutrients nutrients: [USDANutrient]) -> NutrientSet {
        func value(number: String, nameFragments: [String]) -> USDANutrient? {
            if let byNumber = nutrients.first(where: { $0.nutrientNumber == number }) {
                return byNumber
            }
            return nutrients.first { nutrient in
                let name = (nutrient.nutrientName ?? "").lowercased()
                return nameFragments.contains { name.contains($0) }
            }
        }

        func grams(_ nutrient: USDANutrient?) -> Double {
            guard let raw = nutrient?.value else { return 0 }
            // All macro values are expected in grams; convert mg just in case.
            if (nutrient?.unitName ?? "").uppercased() == "MG" {
                return clamp(raw / 1000.0)
            }
            return clamp(raw)
        }

        var calories = 0.0
        if let energy = value(number: "1008", nameFragments: ["energy"]) {
            let raw = energy.value ?? 0
            if (energy.unitName ?? "").uppercased() == "KJ" {
                calories = clamp(raw / 4.184)
            } else {
                calories = clamp(raw)
            }
        }

        var sodiumMG = 0.0
        if let sodium = value(number: "1093", nameFragments: ["sodium"]) {
            let raw = sodium.value ?? 0
            if (sodium.unitName ?? "").uppercased() == "G" {
                sodiumMG = clamp(raw * 1000.0)
            } else {
                sodiumMG = clamp(raw) // expected unit: mg
            }
        }

        return NutrientSet(
            calories: calories,
            protein: grams(value(number: "1003", nameFragments: ["protein"])),
            carbs: grams(value(number: "1005", nameFragments: ["carbohydrate, by difference", "carbohydrate"])),
            fat: grams(value(number: "1004", nameFragments: ["total lipid"])),
            fiber: grams(value(number: "1079", nameFragments: ["fiber, total dietary", "fiber"])),
            sugar: grams(value(number: "1063", nameFragments: ["total sugars", "sugars, total", "sugars"])),
            sodium: sodiumMG,
            waterML: 0
        )
    }

    // MARK: - Open Food Facts

    private static func fetchOFFSearch(query: String) async throws -> [FoodSearchResult] {
        guard var components = URLComponents(string: offSearchEndpoint) else {
            throw FoodAPIError.network
        }
        components.queryItems = [
            URLQueryItem(name: "action", value: "process"),
            URLQueryItem(name: "search_terms", value: query),
            URLQueryItem(name: "json", value: "1"),
            URLQueryItem(name: "page_size", value: "15"),
            URLQueryItem(name: "fields", value: offFields),
        ]
        guard let url = components.url else { throw FoodAPIError.network }

        let response: OFFSearchResponse = try await fetchJSON(url: url)
        return (response.products ?? []).compactMap { mapOFFProduct($0) }
    }

    private static func fetchOFFProduct(code: String) async throws -> FoodSearchResult {
        guard var components = URLComponents(string: "\(offProductEndpoint)/\(code).json") else {
            throw FoodAPIError.network
        }
        components.queryItems = [
            URLQueryItem(name: "fields", value: offFields),
        ]
        guard let url = components.url else { throw FoodAPIError.network }

        let response: OFFProductResponse = try await fetchJSON(url: url)
        guard response.status == 1, let product = response.product else {
            throw FoodAPIError.notFound
        }
        guard let result = mapOFFProduct(product, fallbackBarcode: code) else {
            throw FoodAPIError.notFound
        }
        return result
    }

    private static func mapOFFProduct(_ product: OFFProduct, fallbackBarcode: String? = nil) -> FoodSearchResult? {
        let name = (product.productName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let barcode = firstNonEmpty(product.code, fallbackBarcode)
        guard let nutriments = product.nutriments else { return nil }

        var calories = nutriments.value("energy-kcal_100g") ?? 0
        if calories == 0, let kilojoules = nutriments.value("energy_100g") {
            calories = kilojoules / 4.184 // energy_100g is in kJ
        }

        var sodiumMG = 0.0
        if let sodiumGrams = nutriments.value("sodium_100g") {
            sodiumMG = sodiumGrams * 1000.0 // OFF sodium_100g is in grams
        } else if let saltGrams = nutriments.value("salt_100g") {
            sodiumMG = (saltGrams / 2.5) * 1000.0 // salt ≈ sodium × 2.5
        }

        let per100g = NutrientSet(
            calories: clamp(calories),
            protein: clamp(nutriments.value("proteins_100g") ?? 0),
            carbs: clamp(nutriments.value("carbohydrates_100g") ?? 0),
            fat: clamp(nutriments.value("fat_100g") ?? 0),
            fiber: clamp(nutriments.value("fiber_100g") ?? 0),
            sugar: clamp(nutriments.value("sugars_100g") ?? 0),
            sodium: clamp(sodiumMG),
            waterML: 0
        )
        guard per100g.calories > 0 || per100g.protein > 0 else { return nil }

        let brand = firstNonEmpty(product.brands)?
            .split(separator: ",")
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

        return FoodSearchResult(
            id: "off:\(barcode ?? name.lowercased())",
            name: name,
            brand: (brand?.isEmpty == false) ? brand : nil,
            barcode: barcode,
            per100g: per100g,
            servingDescription: firstNonEmpty(product.servingSize),
            servingGrams: product.servingQuantity?.value.flatMap { $0 > 0 ? $0 : nil }
        )
    }

    // MARK: - Networking

    /// Test seam: unit tests substitute a session backed by a mock
    /// protocol to prove lookup-failure behavior (both providers
    /// down throws; one down still returns the other's results).
    /// Production always uses .shared.
    public static var session: URLSession = .shared

    private static func fetchJSON<T: Decodable>(url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("FuelForm/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        do {
            let (fetched, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                switch http.statusCode {
                case 200...299:
                    break
                case 404:
                    throw FoodAPIError.notFound
                case 429:
                    throw FoodAPIError.rateLimited
                default:
                    throw FoodAPIError.network
                }
            }
            data = fetched
        } catch let error as FoodAPIError {
            throw error
        } catch {
            throw FoodAPIError.network
        }

        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw FoodAPIError.decoding
        }
    }

    // MARK: - Small utilities

    /// Clamps NaN / infinity / negative values to 0.
    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }

    private static func scale(_ set: NutrientSet, fromGrams grams: Double) -> NutrientSet {
        guard grams > 0 else { return set }
        let factor = 100.0 / grams
        return NutrientSet(
            calories: clamp(set.calories * factor),
            protein: clamp(set.protein * factor),
            carbs: clamp(set.carbs * factor),
            fat: clamp(set.fat * factor),
            fiber: clamp(set.fiber * factor),
            sugar: clamp(set.sugar * factor),
            sodium: clamp(set.sodium * factor),
            waterML: clamp(set.waterML * factor)
        )
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
}

// MARK: - USDA decoding (private)

private struct USDASearchResponse: Decodable {
    let foods: [USDAFood]?
}

private struct USDAFood: Decodable {
    let fdcId: Int
    let description: String?
    let brandOwner: String?
    let brandName: String?
    let gtinUpc: String?
    let servingSize: Double?
    let servingSizeUnit: String?
    let householdServingFullText: String?
    let foodNutrients: [USDANutrient]?
    let labelNutrients: USDALabelNutrients?
}

private struct USDANutrient: Decodable {
    let nutrientName: String?
    let nutrientNumber: String?
    let value: Double?
    let unitName: String?
}

/// USDA labelNutrients are per serving; sodium is in mg, everything else in g / kcal.
private struct USDALabelNutrients: Decodable {
    struct Entry: Decodable {
        let value: Double?
    }

    let calories: Entry?
    let protein: Entry?
    let carbohydrates: Entry?
    let fat: Entry?
    let fiber: Entry?
    let sugars: Entry?
    let sodium: Entry?

    var hasAnyValue: Bool {
        asNutrientSet.calories > 0 || asNutrientSet.protein > 0
            || asNutrientSet.carbs > 0 || asNutrientSet.fat > 0
    }

    var asNutrientSet: NutrientSet {
        func clamped(_ entry: Entry?) -> Double {
            guard let value = entry?.value, value.isFinite else { return 0 }
            return max(0, value)
        }
        return NutrientSet(
            calories: clamped(calories),
            protein: clamped(protein),
            carbs: clamped(carbohydrates),
            fat: clamped(fat),
            fiber: clamped(fiber),
            sugar: clamped(sugars),
            sodium: clamped(sodium),
            waterML: 0
        )
    }
}

// MARK: - Open Food Facts decoding (private)

private struct OFFSearchResponse: Decodable {
    let products: [OFFProduct]?
}

private struct OFFProductResponse: Decodable {
    let status: Int?
    let product: OFFProduct?
}

private struct OFFProduct: Decodable {
    let code: String?
    let productName: String?
    let brands: String?
    let nutriments: OFFNutriments?
    let servingSize: String?
    let servingQuantity: FlexibleDouble?

    enum CodingKeys: String, CodingKey {
        case code
        case productName = "product_name"
        case brands
        case nutriments
        case servingSize = "serving_size"
        case servingQuantity = "serving_quantity"
    }
}

/// OFF nutriments are a loosely typed dictionary; only the keys we use are read,
/// each tolerating number-or-string values.
private struct OFFNutriments: Decodable {
    private let values: [String: FlexibleDouble]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        values = (try? container.decode([String: FlexibleDouble].self)) ?? [:]
    }

    func value(_ key: String) -> Double? {
        values[key]?.value
    }
}

/// Decodes a JSON number or a numeric string into a Double; anything else is nil.
private struct FlexibleDouble: Decodable {
    let value: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            value = number
        } else if let string = try? container.decode(String.self) {
            value = Double(string)
        } else {
            value = nil
        }
    }
}
