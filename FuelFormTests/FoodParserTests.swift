import XCTest
@testable import FuelForm

final class FoodParserTests: XCTestCase {

    // MARK: - Quantities

    func testTwoEggs() {
        let items = FoodParser.parse("2 eggs")
        XCTAssertEqual(items.count, 1)
        let egg = items[0]
        XCTAssertEqual(egg.name, "Egg")
        XCTAssertEqual(egg.quantity, 2, accuracy: 0.001)
        XCTAssertNil(egg.unit)
        // Per egg: 70 kcal, 6 g protein -> x2
        XCTAssertEqual(egg.nutrients.calories, 140, accuracy: 0.001)
        XCTAssertEqual(egg.nutrients.protein, 12, accuracy: 0.001)
        XCTAssertEqual(egg.nutrients.fat, 10, accuracy: 0.001)
        XCTAssertEqual(egg.confidence, 0.9, accuracy: 0.001)
    }

    func testHalfCupRice() {
        let items = FoodParser.parse("1/2 cup rice")
        XCTAssertEqual(items.count, 1)
        let rice = items[0]
        XCTAssertEqual(rice.name, "Rice")
        XCTAssertEqual(rice.quantity, 0.5, accuracy: 0.001)
        XCTAssertEqual(rice.unit, "cup")
        // Per cup cooked rice: 205 kcal, 45 g carbs -> x0.5
        XCTAssertEqual(rice.nutrients.calories, 102.5, accuracy: 0.001)
        XCTAssertEqual(rice.nutrients.carbs, 22.5, accuracy: 0.001)
        XCTAssertEqual(rice.confidence, 0.9, accuracy: 0.001)
    }

    func testMixedFractionQuantity() {
        let items = FoodParser.parse("1 1/2 cups rice")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].quantity, 1.5, accuracy: 0.001)
        // 205 kcal per cup x 1.5
        XCTAssertEqual(items[0].nutrients.calories, 307.5, accuracy: 0.001)
    }

    func testDecimalQuantity() {
        let items = FoodParser.parse("1.5 cups rice")
        XCTAssertEqual(items.first?.quantity ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(items.first?.nutrients.calories ?? -1, 307.5, accuracy: 0.001)
    }

    func testGramsChickenBreast() {
        let items = FoodParser.parse("200g chicken breast")
        XCTAssertEqual(items.count, 1)
        let chicken = items[0]
        XCTAssertEqual(chicken.name, "Chicken Breast")
        XCTAssertEqual(chicken.quantity, 200, accuracy: 0.001)
        XCTAssertEqual(chicken.unit, "g")
        // One breast (172 g) has 280 kcal, 53 g protein; 200 g scales by 200/172.
        XCTAssertEqual(chicken.nutrients.calories, 325.58, accuracy: 0.01)
        XCTAssertEqual(chicken.nutrients.protein, 61.63, accuracy: 0.01)
        XCTAssertEqual(chicken.confidence, 0.9, accuracy: 0.001)
    }

    func testAnAppleMeansOne() {
        let items = FoodParser.parse("an apple")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].quantity, 1, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.calories, 95, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.fiber, 4, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.sugar, 19, accuracy: 0.001)
    }

    func testTablespoonButter() {
        let items = FoodParser.parse("1 tbsp butter")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].unit, "tbsp")
        XCTAssertEqual(items[0].nutrients.calories, 100, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.fat, 12, accuracy: 0.001)
        XCTAssertEqual(items[0].confidence, 0.9, accuracy: 0.001)
    }

    func testTwoTablespoonsPeanutButterIsOneServing() {
        let items = FoodParser.parse("2 tbsp peanut butter")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].name, "Peanut Butter")
        // A serving of peanut butter is 2 tbsp: 190 kcal.
        XCTAssertEqual(items[0].nutrients.calories, 190, accuracy: 0.001)
    }

    // MARK: - Splitting

    func testToastWithButterSplitsIntoTwoItems() {
        let items = FoodParser.parse("toast with butter")
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].name, "Toast")
        XCTAssertEqual(items[0].nutrients.calories, 80, accuracy: 0.001)
        XCTAssertEqual(items[1].name, "Butter")
        XCTAssertEqual(items[1].nutrients.calories, 100, accuracy: 0.001)
    }

    func testAndSplitsItems() {
        let items = FoodParser.parse("2 eggs and toast")
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].name, "Egg")
        XCTAssertEqual(items[1].name, "Toast")
    }

    func testCommaSplitsItems() {
        let items = FoodParser.parse("rice, chicken breast, broccoli")
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].name, "Rice")
        XCTAssertEqual(items[1].name, "Chicken Breast")
        XCTAssertEqual(items[1].nutrients.calories, 280, accuracy: 0.001)
        XCTAssertEqual(items[2].name, "Broccoli")
    }

    // MARK: - Known foods

    func testBlackCoffee() {
        let items = FoodParser.parse("black coffee")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].name, "Black Coffee")
        XCTAssertEqual(items[0].nutrients.calories, 2, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.waterML, 240, accuracy: 0.001)
    }

    func testPlainCoffeeIsNotBlackCoffee() {
        let items = FoodParser.parse("coffee")
        XCTAssertEqual(items.first?.name, "Coffee")
    }

    func testBananaDefaultQuantityIsApproximate() {
        let items = FoodParser.parse("banana")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].quantity, 1, accuracy: 0.001)
        XCTAssertEqual(items[0].nutrients.calories, 105, accuracy: 0.001)
        // No quantity was written, so confidence drops to 0.7.
        XCTAssertEqual(items[0].confidence, 0.7, accuracy: 0.001)
    }

    func testExplicitQuantityGivesFullConfidence() {
        let items = FoodParser.parse("1 banana")
        XCTAssertEqual(items.first?.confidence ?? -1, 0.9, accuracy: 0.001)
    }

    func testCupOfMilk() {
        let items = FoodParser.parse("1 cup milk")
        XCTAssertEqual(items.first?.nutrients.calories ?? -1, 150, accuracy: 0.001)
        XCTAssertEqual(items.first?.nutrients.protein ?? -1, 8, accuracy: 0.001)
    }

    func testSalmonAndOrangeJuiceAndWater() {
        XCTAssertEqual(FoodParser.parse("salmon").first?.nutrients.calories ?? -1, 310, accuracy: 0.001)
        XCTAssertEqual(FoodParser.parse("orange juice").first?.nutrients.sugar ?? -1, 21, accuracy: 0.001)
        let water = FoodParser.parse("water")
        XCTAssertEqual(water.first?.nutrients.calories ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(water.first?.nutrients.waterML ?? -1, 240, accuracy: 0.001)
    }

    func testOatmeal() {
        let items = FoodParser.parse("oatmeal")
        XCTAssertEqual(items.first?.nutrients.calories ?? -1, 150, accuracy: 0.001)
        XCTAssertEqual(items.first?.nutrients.fiber ?? -1, 4, accuracy: 0.001)
    }

    // MARK: - Unknown foods and garbage

    func testUnknownFoodHasZeroNutrientsAndZeroConfidence() {
        let items = FoodParser.parse("2 unicorn steaks")
        XCTAssertEqual(items.count, 1)
        let item = items[0]
        XCTAssertEqual(item.quantity, 2, accuracy: 0.001)
        XCTAssertEqual(item.confidence, 0, accuracy: 0.001)
        XCTAssertEqual(item.nutrients, NutrientSet())
    }

    func testEmptyStringReturnsNoItems() {
        XCTAssertTrue(FoodParser.parse("").isEmpty)
        XCTAssertTrue(FoodParser.parse("   ").isEmpty)
    }

    func testEmojiOnlyReturnsNoItems() {
        XCTAssertTrue(FoodParser.parse("🔥🔥").isEmpty)
        XCTAssertTrue(FoodParser.parse("🍕🍔").isEmpty)
    }

    func testGarbageReturnsNoCrashAndNoKnownItems() {
        let items = FoodParser.parse("asdf qwer !!!")
        for item in items {
            XCTAssertEqual(item.confidence, 0, accuracy: 0.001)
            XCTAssertEqual(item.nutrients, NutrientSet())
        }
    }

    /// Danny's breakfast as dictated: "pb" inside "raspberries" must not
    /// become peanut butter, and "egg, whites" is one food.
    func testDictatedBreakfastFindsEggWhitesEggsAndRaspberries() {
        let items = FoodParser.parse("One cup of egg, whites, two eggs, raspberries berries")
        XCTAssertEqual(items.map(\.name), ["Egg Whites", "Egg", "Raspberries"])
        XCTAssertFalse(items.contains { $0.name == "Peanut Butter" })
        XCTAssertEqual(items[0].nutrients.calories, 240.0 / 33.0 * 17.0, accuracy: 0.5)
        XCTAssertEqual(items[1].nutrients.calories, 140, accuracy: 0.001)
        XCTAssertEqual(items[2].nutrients.calories, 64, accuracy: 0.001)
    }

    func testFoodNamesMatchWholeWordsOnly() {
        XCTAssertEqual(FoodParser.parse("raspberries").first?.name, "Raspberries")
        XCTAssertEqual(FoodParser.parse("eggplant").first?.confidence, 0)
        XCTAssertEqual(FoodParser.parse("pb").first?.name, "Peanut Butter")
    }

    func testBarcodeVariantsCoverUPCAndEAN() {
        XCTAssertEqual(FoodAPI.barcodeVariants("049000028911"), ["049000028911", "0049000028911"])
        XCTAssertEqual(FoodAPI.barcodeVariants("0049000028911"), ["0049000028911", "049000028911"])
        XCTAssertEqual(FoodAPI.barcodeVariants("5000112548167"), ["5000112548167"])
        XCTAssertEqual(FoodAPI.barcodeVariants("04252614"), ["04252614", "042100005264", "0042100005264"])
    }

    func testUPCEExpandsToUPCA() {
        XCTAssertEqual(FoodAPI.expandUPCE("04252614"), "042100005264")
        XCTAssertEqual(FoodAPI.expandUPCE("01234505"), "012000003455")
        XCTAssertEqual(FoodAPI.expandUPCE("01234531"), "012300000451")
        XCTAssertEqual(FoodAPI.expandUPCE("01234548"), "012340000058")
        XCTAssertEqual(FoodAPI.expandUPCE("01234565"), "012345000065")
        XCTAssertNil(FoodAPI.expandUPCE("96385074"))
    }

    func testSameBarcodeIgnoresLeadingZerosOnly() {
        XCTAssertTrue(FoodAPI.sameBarcode("00049000028911", "049000028911"))
        XCTAssertFalse(FoodAPI.sameBarcode("049000028911", "049000028912"))
        XCTAssertFalse(FoodAPI.sameBarcode(nil, "049000028911"))
        XCTAssertFalse(FoodAPI.sameBarcode("000", "0"))
    }

    private func result(_ name: String) -> FoodSearchResult {
        FoodSearchResult(id: name, name: name, brand: nil, barcode: nil,
                         per100g: NutrientSet(), servingDescription: nil, servingGrams: nil)
    }

    func testSearchResultSaysCookedOrRaw() {
        XCTAssertEqual(result("Chicken, broilers or fryers, breast, meat only, cooked, roasted").preparation, "Cooked")
        XCTAssertEqual(result("Chicken, broiler or fryers, breast, skinless, boneless, meat only, raw").preparation, "Raw")
        XCTAssertNil(result("CHICKEN BREAST").preparation)
    }

    func testSameFoodNameCollapsesAcrossBrandsAndCase() {
        XCTAssertEqual(FoodAPI.nameKey("CHICKEN BREAST"), FoodAPI.nameKey("Chicken  breast."))
        XCTAssertNotEqual(FoodAPI.nameKey("Chicken breast"), FoodAPI.nameKey("Chicken thigh"))
    }
}
