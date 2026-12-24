import XCTest
@testable import FuelForm

final class ReadinessInputTests: XCTestCase {

    /// Empty text is an explicit parser guard: no items, no crash.
    func testEmptyFoodTextParsesToNothing() {
        XCTAssertEqual(FoodParser.parse("").count, 0)
    }

    /// Whitespace and newlines only: same guard, same result.
    func testWhitespaceOnlyFoodTextParsesToNothing() {
        XCTAssertEqual(FoodParser.parse("   ").count, 0)
        XCTAssertEqual(FoodParser.parse("\n\t \n").count, 0)
        XCTAssertEqual(FoodParser.parse(" , , ").count, 0,
                       "bare separators are not food")
    }

    /// Emoji with no food words at all: anything the parser returns
    /// must be a zero-calorie unknown, never invented nutrition.
    func testEmojiOnlyFoodTextInventsNoCalories() {
        let items = FoodParser.parse("🍕🍔🍟")
        for item in items {
            XCTAssertEqual(item.nutrients.calories, 0,
                           "emoji-only input must not invent calories")
            XCTAssertTrue(item.nutrients.calories.isFinite)
        }
    }

    /// A trailing comma leaves an empty final chunk, which must be
    /// dropped — the real food still parses exactly once.
    func testTrailingCommaStillFindsTheFoodOnce() {
        let items = FoodParser.parse("2 eggs,")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.name, "Egg")
    }

    func testFiveHundredItemListParsesFully() {
        let text = Array(repeating: "egg", count: 500).joined(separator: ", ")
        let items = FoodParser.parse(text)
        XCTAssertEqual(items.count, 500)
    }

}
